import Foundation
import Combine

/// Who a voice can be picked for, over the defaults in 模型设置 → 朗读和语音消息 and 语音通话.
enum VoiceOwner: Hashable {
    case bot(String)
    case session(String)

    var key: String {
        switch self {
        case .bot(let id): "bot:\(id)"
        case .session(let id): "session:\(id)"
        }
    }
}

/// The voices picked for single Bots and conversations, for calls and for reading aloud. Kept by
/// the app on this device only: DS Bot and DSH know nothing of them.
@MainActor
final class VoiceChoices: ObservableObject  {
    static let shared = VoiceChoices()

    private static let callKey = "callVoiceOverrides"
    private static let readingKey = "readingVoiceOverrides"
    @Published private var calls = UserDefaults.standard.dictionary(forKey: callKey) as? [String: String] ?? [:]
    @Published private var readings = UserDefaults.standard.dictionary(forKey: readingKey) as? [String: String] ?? [:]

    private init() {}

    // MARK: Calls

    /// The call voice picked for `owner`; nil when it goes with the default.
    func callVoice(of owner: VoiceOwner) -> CallVoice? {
        calls[owner.key].flatMap { id in CallVoice.all.first { $0.id == id } }
    }

    func setCallVoice(_ voice: CallVoice?, for owner: VoiceOwner) {
        guard calls[owner.key] != voice?.id else { return }
        calls[owner.key] = voice?.id
        UserDefaults.standard.set(calls, forKey: Self.callKey)
    }

    /// The voice a call speaks in: a Bot's chat in the Bot's, any other in the conversation's;
    /// without one picked, the default.
    func callVoice(sessionId: String, botId: String?) -> CallVoice {
        callVoice(of: botId.map(VoiceOwner.bot) ?? .session(sessionId)) ?? CallVoice.chosen
    }

    /// The call voice for `owner`, else the default.
    func callVoice(for owner: VoiceOwner?) -> CallVoice {
        owner.flatMap(callVoice(of:)) ?? CallVoice.chosen
    }

    // MARK: Reading aloud

    /// The reading voice picked for `owner`; nil when it goes with the default.
    func readingVoice(of owner: VoiceOwner) -> DeepSeekSpeech.Voice? {
        readings[owner.key].flatMap(DeepSeekSpeech.Voice.init(rawValue:))
    }

    func setReadingVoice(_ voice: DeepSeekSpeech.Voice?, for owner: VoiceOwner) {
        guard readings[owner.key] != voice?.rawValue else { return }
        readings[owner.key] = voice?.rawValue
        UserDefaults.standard.set(readings, forKey: Self.readingKey)
    }

    /// The DeepSeek voice `owner` is read in (a Bot in its chat and its posts in a group, else
    /// the conversation), else the default. Reading with Volcengine uses the call voice instead.
    func readingVoice(for owner: VoiceOwner?) -> DeepSeekSpeech.Voice {
        owner.flatMap(readingVoice(of:)) ?? VoicePreferences.shared.readingVoice
    }

    /// What 声音 shows for `owner`: the voices picked, or 跟随默认.
    func summary(of owner: VoiceOwner) -> String {
        // Reading with Volcengine goes with the call voice: the DeepSeek one picked is not heard.
        let reading = VoicePreferences.shared.readingSource == .deepseek ? readingVoice(of: owner)?.title : nil
        let picked = [reading, callVoice(of: owner)?.name].compactMap(\.self)
        return picked.isEmpty ? String(localized: "跟随默认") : picked.joined(separator: " · ")
    }
}

/// The voices the user added under 声音 → 自定义音色, after the presets, on this device only: a
/// voice cloned with Volcengine's 声音复刻, or a synthesis voice the list leaves out, by its id.
/// The default and the voices picked for Bots and conversations name them by id like any other;
/// one removed is no longer found, and those go back to the default.
@MainActor
final class CustomVoices: ObservableObject  {
    static let shared = CustomVoices()

    private static let key = "customCallVoices"
    @Published private(set) var voices: [CallVoice]

    private struct Stored: Codable {
        var id: String
        var name: String
        var resource: String
    }

    private init() {
        let stored = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Stored].self, from: $0) } ?? []
        voices = stored.map { CallVoice(id: $0.id, name: $0.name, resource: $0.resource, custom: true) }
    }

    func add(_ voice: CallVoice) {
        voices.removeAll { $0.id == voice.id }
        voices.append(voice)
        save()
    }

    func rename(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = voices.firstIndex(where: { $0.id == id }) else { return }
        voices[index].name = name
        save()
    }

    func remove(_ id: String) {
        voices.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let stored = voices.map { Stored(id: $0.id, name: $0.name, resource: $0.resource) }
        UserDefaults.standard.set(try? JSONEncoder().encode(stored), forKey: Self.key)
    }
}

/// The resource an added voice is on, as 添加音色 offers it: the two versions of 声音复刻, synthesis
/// 2.0 (for its voices the list leaves out), or another the user types, such as a concurrency
/// plan's. It has to be the one the voice belongs to.
enum CustomVoiceResource: String, CaseIterable, Identifiable {
    case clone2 = "seed-icl-2.0"
    case clone1 = "seed-icl-1.0"
    case synthesis2 = "seed-tts-2.0"
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clone2: String(localized: "声音复刻 2.0")
        case .clone1: String(localized: "声音复刻 1.0")
        case .synthesis2: String(localized: "语音合成 2.0")
        case .other: String(localized: "其他")
        }
    }

    /// How a voice's resource reads under its name: the offered ones by name, others as typed.
    static func title(of resource: String) -> String {
        guard let known = Self(rawValue: resource), known != .other else { return resource }
        return known.title
    }
}
