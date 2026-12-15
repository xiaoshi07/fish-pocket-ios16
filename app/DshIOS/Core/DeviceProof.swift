import CryptoKit
import DeviceCheck
import Foundation
import os

/// Proof that a request for a text code comes from this app on a real device (App Attest), so the
/// Fish Pocket service can count codes per device, sign-in and binding apart.
///
/// Before the request the app takes a one-time challenge (`POST v1/device/challenge`), then signs
/// the challenge, the scope and the number with its App Attest key: an attestation the first time
/// the service sees the key, an assertion after that. The proof goes in the `x-device-proof` header
/// of that one request.
///
/// It is best effort. Where there is none (simulators, devices without App Attest, Apple or the
/// service not answering in time), the request goes without it and the service takes it as one
/// without a proof.
enum DeviceProof {
    static let header = "x-device-proof"

    enum Scope: String {
        case login, bind
    }

    /// The App Attest key's id, kept in this device's Keychain. A reinstall loses the key itself
    /// (the Keychain entry may stay): App Attest then answers that it is invalid, and a new one is made.
    private static let keyAccount = "app-attest-key"

    /// The header's value for a code sent to `phone` (as the request body carries it), or nil.
    static func value(http: FishPocketHTTP, scope: Scope, phone: String) async -> String? {
        guard DCAppAttestService.shared.isSupported else { return nil }
        return await within(seconds: 10) { await make(http: http, scope: scope, phone: phone) }
    }

    private static func make(http: FishPocketHTTP, scope: Scope, phone: String) async -> String? {
        let service = DCAppAttestService.shared
        var key = FishPocketKeychain.read(keyAccount)
        var body: [String: JSON] = [:]
        if let key { body["key"] = .string(key) }
        guard let reply = try? await http.send("POST", "v1/device/challenge", body: .object(body), timeout: 5),
              let challenge = reply["challenge"].string else { return nil }
        let clientData = Data("fish-pocket device proof\n\(challenge)\n\(scope.rawValue)\n\(phone)".utf8)
        let hash = Data(SHA256.hash(data: clientData))

        if let current = key, reply["known"].bool == true,
           let assertion = try? await service.generateAssertion(current, clientDataHash: hash) {
            return encode(["key": current, "challenge": challenge, "assertion": assertion.base64EncodedString()])
        }
        // Not known to the service, or the key is gone: attest it, or a new one.
        for attempt in 0..<2 {
            if key == nil || attempt > 0 {
                guard let made = try? await service.generateKey() else { return nil }
                key = made
                FishPocketKeychain.write(keyAccount, made)
            }
            if let current = key, let attestation = try? await service.attestKey(current, clientDataHash: hash) {
                return encode(["key": current, "challenge": challenge, "attestation": attestation.base64EncodedString()])
            }
        }
        return nil
    }

    private static func encode(_ proof: [String: String]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: proof, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// `work`'s answer, or nil once `seconds` pass first (App Attest asks Apple, which may be slow;
    /// the code is not held up for it).
    private static func within(seconds: Double, _ work: @escaping @Sendable () async -> String?) async -> String? {
        await withCheckedContinuation { continuation in
            let done = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (String?) -> Void = { value in
                let first = done.withLock { finished in
                    defer { finished = true }
                    return !finished
                }
                if first { continuation.resume(returning: value) }
            }
            Task { finish(await work()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                finish(nil)
            }
        }
    }
}
