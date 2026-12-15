import Foundation

/// Hanging up when she says goodbye: the model says it as ordinary text, then runs `end-call`
/// (`engine/runtime/end-call.mjs` → `call.end`). The call ends once that goodbye has been heard;
/// the user talking over it keeps the call going.
struct CallFarewell {
    /// Asked to hang up: nothing the model writes from now on is spoken, and the call ends when
    /// what she is saying has been heard.
    private(set) var asked = false

    /// The model asked to hang up. True when nothing is left to hear, so the call ends now.
    mutating func ask(speaking: Bool) -> Bool {
        asked = true
        return !speaking
    }

    /// The user talked over the goodbye.
    mutating func cancel() { asked = false }
}
