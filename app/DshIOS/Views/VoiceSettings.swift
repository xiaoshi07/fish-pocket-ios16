import AVFoundation
import SwiftUI

/// 模型设置 → 语音输入: which service recognizes hold-to-talk. DeepSeek uses the key or account the
/// models already use; Volcengine (豆包语音) takes the user's own API Key: how to get one, where
/// it goes, and a check that it works. Also the sheet the microphone button opens when
/// Volcengine is chosen without a key; `onReady` then runs once a working service is set up.
struct VoiceInputSettingsPage: View {
    var onReady: (() -> Void)?
    @StateObject private var preferences = VoicePreferences.shared
    @State private var checking = false
    @State private var status: Status?

    private enum Status: Equatable {
        case passed
        case failed(String)
    }

    var body: some View { statsBody.statsPage("voice-input") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                Text("按住输入栏说话，松手把识别出的文字发出去。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))

            Section {
                CheckRows(items: VoiceService.offered, selected: VoiceService.current(preferences.source),
                          title: \.title, detail: \.detail) { $0.pick { preferences.source = $0 } }
            } header: {
                Text("识别服务")
            } footer: {
                switch preferences.source {
                case .deepseek:
                    Text("用你在「模型设置」里填写的 DeepSeek API Key，没有 Key 时用登录的 DeepSeek 账号（DeepSeek 目前还不支持账号登录使用语音），费用由 DeepSeek 按录音时长收取。松手后整段识别，说话时不显示文字。录音直接发给 DeepSeek 识别，App 不保存录音。")
                case .volcengine:
                    if FishPocketAPI.available {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("说话时文字就会出现。")
                            VolcKeySection.routeNote(VolcSpeech.shared.route)
                        }
                    } else {
                        Text("说话时文字就会出现。需要你自己开通火山引擎的豆包语音并填写 API Key，费用由火山引擎按你的用量收取。API Key 只保存在这台设备本地，只用来连接火山引擎，不会上传到其他任何地方。")
                    }
                }
            }
            .groupedRow()
            .dshOnChangeValue(of: preferences.source) { _ in status = nil }

            if preferences.source == .deepseek {
                Section {
                    Button { checkDeepSeek() } label: {
                        HStack(spacing: 8) {
                            if checking { ProgressView().tint(Palette.onInk) }
                            Text("测试连接")
                        }
                    }
                    .buttonStyle(.capsule(height: 50))
                    .disabled(checking)
                } footer: {
                    switch status {
                    case .passed:
                        Label("连接成功，可以按住说话了", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity)
                    case .failed(let message):
                        Text(message).foregroundStyle(.red).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    case nil:
                        EmptyView()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } else {
                VolcKeySection(purpose: .input, choosesRoute: false, onReady: onReady)
            }
            if onOwnKey { OwnServiceFooter() }
        }
        .groupedList()
        .scrollDismissesKeyboard(.immediately)
        .ownServiceGate(onOwnKey)
        .navigationTitle("语音输入")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var onOwnKey: Bool { preferences.source == .volcengine && VolcKeySection.onOwnKey }

    /// Half a second of silence through DeepSeek: an empty answer means the key works.
    private func checkDeepSeek() {
        Haptics.tap()
        checking = true
        status = nil
        Task {
            do {
                _ = try await DeepSeekSpeech.transcribe(wav: DeepSeekSpeech.wave(pcm: Data(count: 16_000), sampleRate: 16_000))
                status = .passed
                Haptics.success()
                if let onReady {
                    try? await Task.sleep(for: .milliseconds(600))
                    onReady()
                }
            } catch {
                status = .failed(error.localizedDescription)
                Haptics.error()
            }
            checking = false
        }
    }
}

/// What the 识别服务 and 朗读服务 pickers offer. With the Fish Pocket service its account comes
/// first: Volcengine through Fish Pocket's relay, paid in credits. Then DeepSeek, then Volcengine
/// with the user's own key. Picking one of the two Volcengine ways also picks the way in, which
/// calls share (`VolcSpeech.route`), as the 接入方式 picker on these pages used to.
enum VoiceService: Hashable, Identifiable {
    case fishPocket, deepseek, volcengine

    var id: Self { self }

    static var offered: [VoiceService] { FishPocketAPI.available ? [.fishPocket, .deepseek, .volcengine] : [.deepseek, .volcengine] }

    var title: String {
        switch self {
        case .fishPocket: VolcSpeech.Route.fishPocket.title
        case .deepseek: VoicePreferences.Source.deepseek.title
        case .volcengine: FishPocketAPI.available ? String(localized: "火山引擎 API Key") : VoicePreferences.Source.volcengine.title
        }
    }

    /// Under the name: what the Fish Pocket way spares the user.
    var detail: LocalizedStringKey? { self == .fishPocket ? "用积分 · 不用 API Key" : nil }

    @MainActor static func current(_ source: VoicePreferences.Source) -> VoiceService {
        switch source {
        case .deepseek: .deepseek
        case .volcengine: VolcSpeech.shared.route == .fishPocket ? .fishPocket : .volcengine
        }
    }

    /// `apply`, once the user has read what their own key means (`OwnServiceNotice`) when it is that.
    @MainActor func pick(_ set: @escaping (VoicePreferences.Source) -> Void) {
        guard self == .volcengine, OwnServiceNotice.pending else { return apply(set) }
        Task { if await OwnServiceNotice.confirm() { apply(set) } }
    }

    /// Set the service through `set`, and for Volcengine the way in.
    @MainActor func apply(_ set: (VoicePreferences.Source) -> Void) {
        switch self {
        case .deepseek: set(.deepseek)
        case .fishPocket: VolcSpeech.shared.route = .fishPocket; set(.volcengine)
        case .volcengine: VolcSpeech.shared.route = .ownKey; set(.volcengine)
        }
    }
}

/// Choices listed in place, each a row with a check, rather than a menu that hides them until
/// tapped: the way in and the service are the first thing these pages ask.
struct CheckRows<Item: Hashable & Identifiable>: View {
    let items: [Item]
    let selected: Item
    let title: (Item) -> String
    var detail: (Item) -> LocalizedStringKey? = { _ in nil }
    let pick: (Item) -> Void

    var body: some View {
        ForEach(items) { item in
            Button {
                guard item != selected else { return }
                Haptics.select()
                pick(item)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(item)).foregroundStyle(Palette.ink)
                        if let detail = detail(item) {
                            Text(detail).font(.footnote).foregroundStyle(Palette.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if item == selected {
                        Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(item == selected ? .isSelected : [])
        }
    }
}

/// How Volcengine (豆包语音) is reached, picked by the user: their Fish Pocket account, paid in
/// credits through its relay, or their own API Key (where it goes, the billing it was opened with,
/// how to get one). Either way a check that it works for what it is for: hold-to-talk needs
/// streaming recognition; reading aloud needs synthesis 2.0; a call needs both, and the check
/// tries both. The two ways never stand in for each other.
struct VolcKeySection: View {
    enum Purpose { case input, call, reading }

    let purpose: Purpose
    /// Whether the way in is picked here. The 语音输入 and 朗读 pages pick it with the service
    /// above (`VoiceService`), so it is not asked twice.
    var choosesRoute = true
    var onReady: (() -> Void)?
    @EnvironmentObject private var app: AppModel
    @StateObject private var speech = VolcSpeech.shared
    @State private var draft = ""
    @State private var checking = false
    @State private var status: Status?

    private enum Status: Equatable {
        case passed
        case failed(String)
    }

    /// What the way in costs and where the voice goes.
    static func routeNote(_ route: VolcSpeech.Route) -> Text {
        switch route {
        case .fishPocket:
            Text("不用自己开通火山引擎：费用从 Fish Pocket 账号的积分里扣，按用量计费。声音经 Fish Pocket 的服务器转给火山引擎，服务器不保存录音。")
        case .ownKey:
            Text("用你自己在火山引擎开通的服务和 API Key，费用由火山引擎按你的用量收取。声音直接发给火山引擎。")
        }
    }

    var body: some View {
        if FishPocketAPI.available, choosesRoute {
            Section {
                CheckRows(items: VolcSpeech.Route.allCases, selected: speech.route, title: \.title,
                          detail: { $0 == .fishPocket ? VoiceService.fishPocket.detail : nil }) { pick($0) }
            } header: {
                Text("接入方式")
            } footer: {
                Self.routeNote(speech.route)
            }
            .groupedRow()
        }

        Group {
            switch speech.route {
            case .fishPocket: fishPocket
            case .ownKey: ownKey
            }
        }
        .dshOnChangeValue(of: speech.route) { _ in status = nil }

        Section {
            Button {
                if speech.route == .ownKey, !speech.configured { use(draft) } else { check() }
            } label: {
                HStack(spacing: 8) {
                    if checking { ProgressView().tint(Palette.onInk) }
                    Text(speech.route == .ownKey && !speech.configured ? "保存并测试" : "测试连接")
                }
            }
            .buttonStyle(.capsule(height: 50))
            .disabled(checking || !canCheck)
        } footer: {
            statusFooter
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())

        if speech.route == .ownKey, !speech.configured {
            Section {
                step(1, "登录火山引擎的豆包语音控制台，没有账号先注册并完成实名认证。")
                switch purpose {
                case .input: step(2, "开通「豆包流式语音识别模型 2.0」。")
                case .call: step(2, "开通「豆包流式语音识别模型 2.0」和「豆包语音合成模型 2.0」。", note: Self.synthesis3Note)
                case .reading: step(2, "开通「豆包语音合成模型 2.0」。", note: Self.synthesis3Note)
                }
                step(3, "在「API Key 管理」里创建一个 Key 并复制，回到这里粘贴到上面。")
                Link(destination: VolcSpeech.keysURL) {
                    Label("打开豆包语音控制台", systemImage: "arrow.up.right.square")
                }
            } header: {
                Text("还没有 API Key？")
            }
            .groupedRow()
        }
    }

    /// The pages with this section on the user's own key: the notice each time they open on it
    /// (`ownServiceGate`), and the line at their foot.
    static var onOwnKey: Bool { VolcSpeech.shared.route == .ownKey }

    /// The way in; the user's own key once they have read what it means (`OwnServiceNotice`).
    private func pick(_ route: VolcSpeech.Route) {
        guard route == .ownKey, OwnServiceNotice.pending else { speech.route = route; return }
        Task { if await OwnServiceNotice.confirm() { speech.route = route } }
    }

    private var canCheck: Bool {
        switch speech.route {
        case .fishPocket: speech.configured
        case .ownKey: speech.configured || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The account the credits come from, or the way to sign in.
    private var fishPocket: some View {
        Section {
            let account = app.fishPocket
            if account.signedIn {
                NavigationLink { FishPocketPage() } label: {
                    LabeledContent {
                        if let balance = account.balance {
                            Text("\(balance) 积分").monospacedDigit()
                        }
                    } label: {
                        Text(account.user?.label ?? String(localized: "已登录"))
                    }
                }
            } else {
                NavigationLink { FishPocketPage() } label: {
                    Text("登录 Fish Pocket 账号")
                }
            }
        } header: {
            Text("Fish Pocket 账号")
        } footer: {
            switch purpose {
            case .input:
                Text("识别用的是豆包流式语音识别模型 2.0，按录音时长计费。")
            case .call:
                Text("听你说话用豆包流式语音识别模型 2.0，按通话时长计费；回答的声音按所选音色合成，按字符计费。余额用完时通话会挂断。")
            case .reading:
                Text("朗读按所选音色合成，按字符计费。")
            }
        }
        .groupedRow()
        .task { await app.fishPocket.refresh() }
    }

    /// The user's own key: the key comes first, in the top half of the page, where the keyboard
    /// never covers it.
    @ViewBuilder
    private var ownKey: some View {
        Section {
            if let key = speech.key, !key.isEmpty {
                LabeledContent("API Key") {
                    Text(verbatim: Self.masked(key)).monospaced().foregroundStyle(.secondary)
                }
                Button("删除 Key", role: .destructive) {
                    speech.removeKey()
                    status = nil
                }
            } else {
                HStack(spacing: 10) {
                    SecureField("粘贴或输入 API Key", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { use(draft) }
                    // The system's paste button: one tap fills the key in and checks it, without a paste prompt.
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in use(text) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .inkTint()
                }
            }
            // How recognition is paid for: reading aloud does not recognize anything.
            if purpose != .reading {
                Picker("计费方式", selection: $speech.resource) {
                    ForEach(VolcSpeech.Resource.allCases) { Text($0.title).tag($0) }
                }
                .pickerValueTint()
            }
        } header: {
            Text(FishPocketAPI.available ? "API Key" : "火山引擎")
        } footer: {
            switch purpose {
            case .input:
                Text("识别用的是豆包流式语音识别模型 2.0。计费方式要和你在控制台开通的一致，没特别选过就用「小时版」。录音直接发给火山引擎识别，App 不保存录音。")
            case .call:
                Text("请在火山引擎控制台开通豆包流式语音识别模型 2.0，以及所选音色对应的语音合成服务。识别的计费方式要和控制台开通的一致，没特别选过就用「小时版」。火山引擎按用量收费。通话的声音直接发给火山引擎，App 不保存录音。API Key 和按住说话共用，只保存在这台设备本地。")
            case .reading:
                Text("请在火山引擎控制台开通所选音色对应的语音合成服务。火山引擎按字符收费。API Key 和按住说话、语音通话共用，只保存在这台设备本地。")
            }
        }
        .groupedRow()
        .dshOnChangeValue(of: speech.resource) { _ in status = nil }
    }

    /// The voices list has TTS 3.0 voices too; the default is a 2.0 one, so this is only for those.
    private static let synthesis3Note: LocalizedStringKey = "要用 TTS 3.0 的声音，再开通「豆包语音合成模型 3.0」。"

    private func step(_ number: Int, _ text: LocalizedStringKey, note: LocalizedStringKey? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.onInk)
                .frame(width: 20, height: 20)
                .background(Palette.ink, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.subheadline)
                if let note { Text(note).font(.footnote).foregroundStyle(Palette.secondary) }
            }
        }
    }

    /// Save a pasted or typed key and check it.
    private func use(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        dismissKeyboard()
        speech.save(key: key)
        draft = ""
        check()
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch status {
        case .passed:
            Group {
                switch purpose {
                case .input: Label("连接成功，可以按住说话了", systemImage: "checkmark.circle.fill")
                case .call: Label("连接成功，可以打电话了", systemImage: "checkmark.circle.fill")
                case .reading: Label("连接成功，可以朗读了", systemImage: "checkmark.circle.fill")
                }
            }
            .foregroundStyle(.green)
            .frame(maxWidth: .infinity)
        case .failed(let message):
            Text(message).foregroundStyle(.red).frame(maxWidth: .infinity).multilineTextAlignment(.center)
        case nil:
            EmptyView()
        }
    }

    private func passed() {
        status = .passed
        Haptics.success()
        if let onReady {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                onReady()
            }
        }
    }

    private func check() {
        guard let credential = speech.credential else { return }
        Haptics.tap()
        checking = true
        status = nil
        let purpose = purpose
        Task {
            do {
                if purpose != .reading { try await VolcSpeech.check(credential) }
                if purpose != .input {
                    let chosen = CallVoice.chosen
                    try await CallSynthesizer.check(credential, voice: chosen.synthesis3 ? chosen : CallVoice.presets[0])
                }
                passed()
            } catch {
                status = .failed(error.localizedDescription)
                Haptics.error()
            }
            checking = false
        }
    }

    /// The first and last four characters.
    private static func masked(_ key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: key.count) }
        return key.prefix(4) + "••••" + key.suffix(4)
    }
}

/// 模型设置 → 朗读和语音消息: which service reads replies aloud and voice messages, picked by the
/// user, and its voice. DeepSeek has voices of its own; Volcengine speaks in the call's voice and
/// is reached the way calls are. Below, where voice messages may be sent (`VoiceMessageSections`).
struct ReadAloudSettingsPage: View {
    @StateObject private var preferences = VoicePreferences.shared
    @StateObject private var reading = ReadAloud.shared
    @StateObject private var speech = VolcSpeech.shared
    @State private var callVoice = CallVoice.chosen
    @StateObject private var preview = VoicePreview.shared

    var body: some View { statsBody.statsPage("read-aloud") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                CheckRows(items: VoiceService.offered, selected: VoiceService.current(preferences.readingSource),
                          title: \.title, detail: \.detail) { $0.pick { preferences.readingSource = $0 } }
            } header: {
                Text("朗读服务")
            } footer: {
                switch preferences.readingSource {
                case .deepseek:
                    Text("朗读回复和语音消息都用 DeepSeek 的声音，同样用「模型设置」里的 DeepSeek API Key，费用由 DeepSeek 按字数收取。")
                case .volcengine:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("朗读回复和语音消息共用语音通话的声音和接入方式。")
                        if FishPocketAPI.available { VolcKeySection.routeNote(VolcSpeech.shared.route) }
                    }
                }
            }
            .groupedRow()

            switch preferences.readingSource {
            case .deepseek:
                deepSeekVoices
                Section {
                    Button {
                        Haptics.tap()
                        if reading.speaking {
                            reading.stop()
                        } else {
                            reading.enqueue(String(localized: "你好，我会用这个声音为你朗读。"), voice: .deepseek(preferences.readingVoice))
                        }
                    } label: {
                        Text(reading.speaking ? "停止" : "试听")
                    }
                    .buttonStyle(.capsule(height: 50))
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            case .volcengine:
                // Without a way in, that comes first: nothing is read until it is set up.
                if speech.configured {
                    volcengineVoices
                    VolcKeySection(purpose: .reading, choosesRoute: false)
                } else {
                    VolcKeySection(purpose: .reading, choosesRoute: false)
                    volcengineVoices
                }
            }

            VoiceMessageSections()
            if onOwnKey { OwnServiceFooter() }
        }
        .groupedList()
        .scrollDismissesKeyboard(.immediately)
        .ownServiceGate(onOwnKey)
        .navigationTitle("朗读和语音消息")
        .navigationBarTitleDisplayMode(.inline)
        .dshOnChangeValue(of: preferences.readingVoice) { _ in ReadAloud.shared.stop() }
        .dshOnChangeValue(of: preferences.readingSource) { _ in
            ReadAloud.shared.stop()
            preview.stop()
        }
        .dshOnChangeValue(of: callVoice) { _ in CallVoice.chosen = callVoice }
        .onDisappear {
            ReadAloud.shared.stop()
            preview.stop()
        }
    }

    private var onOwnKey: Bool { preferences.readingSource == .volcengine && VolcKeySection.onOwnKey }

    private var deepSeekVoices: some View {
        Section {
            ForEach(DeepSeekSpeech.Voice.allCases) { voice in
                Button {
                    Haptics.select()
                    preferences.readingVoice = voice
                } label: {
                    HStack {
                        Text(voice.title).foregroundStyle(Palette.ink)
                        Spacer()
                        if preferences.readingVoice == voice {
                            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("声音")
        } footer: {
            Text("Bot 和会话可以单独选声音：Bot 详情页、会话标题菜单里的「声音」。没单独选的用这个。")
        }
        .groupedRow()
    }

    private var volcengineVoices: some View {
        Section {
            CallVoiceLink(voice: $callVoice, purpose: .reading) {
                Text("和语音通话、语音消息是同一个声音，在这里改了那边也跟着变。试听按火山引擎的价格计费。")
            }
        } footer: {
            Text("Bot 和会话可以单独选声音：Bot 详情页、会话标题菜单里的「声音」。没单独选的用这个。")
        }
        .groupedRow()
    }
}

/// The microphone permission: asked for on the first press of the voice bar.
@MainActor
enum MicrophoneAccess {
    enum State { case granted, denied, undecided }

    static var state: State {
        switch dshRecordPermission() {
        case .granted: .granted
        case .denied: .denied
        default: .undecided
        }
    }

    static func request() async -> Bool {
        await dshRequestRecordPermission()
    }
}
