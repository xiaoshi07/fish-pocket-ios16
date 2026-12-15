import SwiftUI

/// 自定义音色, under the preset voices of every 声音 list: the voices the user added
/// (`CustomVoices`), heard and picked like the rest, renamed or removed with a swipe, and the way
/// to add one. They need the user's own API Key: on the Fish Pocket relay they cannot be used.
struct CustomVoiceSection: View {
    /// The id of the voice picked where the list is.
    let selected: String?
    /// What the sample line says it is for.
    @ObservedObject var purpose: VoicePreview.Purpose = .call
    let select: (CallVoice) -> Void
    @EnvironmentObject private var app: AppModel
    @StateObject private var custom = CustomVoices.shared
    @StateObject private var speech = VolcSpeech.shared
    @State private var renaming: CallVoice?
    @State private var name = ""

    var body: some View {
        let ownKey = speech.route == .ownKey
        Section {
            ForEach(custom.voices) { item in
                CallVoiceRow(voice: item, selected: selected == item.id, purpose: purpose) { select(item) }
                    .disabled(!ownKey)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            Haptics.tap()
                            custom.remove(item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        // Left to the ink accent it is white on near white in dark mode.
                        .tint(Palette.swipeDestructive)
                        Button {
                            name = item.name
                            renaming = item
                        } label: {
                            Label("改名", systemImage: "pencil")
                        }
                        .tint(Palette.swipe)
                    }
            }
            NavigationLink {
                CustomVoiceEditorPage(purpose: purpose) { select($0) }
            } label: {
                Label("添加音色", systemImage: "plus")
            }
            .disabled(!ownKey || !speech.configured)
        } header: {
            Text("自定义音色")
        } footer: {
            if !ownKey {
                Text("自定义音色要用自己的火山引擎 API Key：Fish Pocket 账号转给火山引擎时用的是服务自己的账号，用不了你复刻的声音。把接入方式换成自己的 API Key 后才能添加和使用。")
            } else if !speech.configured {
                Text("先在「探索 → 模型设置 → 语音通话」里填好火山引擎的 API Key，才能添加。")
            } else {
                Text("在火山引擎「声音复刻」里复刻的声音，或语音合成 2.0 里上面没列出的音色，都可以填音色 ID 加进来。只保存在这台设备上，左滑可以改名、删除。")
            }
        }
        .groupedRow()
        .alert("改名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { voice in
            TextField("名字", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = name
                Task {
                    // Checked first, signed in first (mainland edition).
                    guard await NameCheck.approve([(.voiceName, name)], scene: .customVoiceRename, app: app) else { return }
                    custom.rename(voice.id, to: name)
                }
            }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

/// 添加音色: a voice the user's own key can reach, by its id and the resource it is on. It is
/// heard once before it can be saved, so a wrong id, the wrong resource or a 声音复刻 not opened
/// shows here, with Volcengine's reason, and not in the middle of a call.
struct CustomVoiceEditorPage: View {
    @ObservedObject var purpose: VoicePreview.Purpose
    /// The voice saved: picked where the list is.
    let added: (CallVoice) -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview = VoicePreview.shared
    @State private var name = ""
    @State private var speaker = ""
    @State private var resource = CustomVoiceResource.clone2
    @State private var otherResource = ""
    /// The voice last heard; saving needs it to be the one filled in now.
    @State private var heard: CallVoice?
    @State private var problem: String?
    /// The mainland edition saves a voice only with the word that its owner agreed to it.
    @State private var ownerAgreed = false

    var body: some View {
        List {
            Section {
                TextField("名字", text: $name)
                TextField("音色 ID", text: $speaker)
                    // Ids are ASCII: a pinyin keyboard would only get in the way.
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("音色 ID 在豆包语音控制台「声音复刻」的音色列表里，复刻的声音以 S_ 开头。名字只在列表里显示，不填就用音色 ID。")
            }
            .groupedRow()

            Section {
                Picker("资源", selection: $resource) {
                    ForEach(CustomVoiceResource.allCases) { Text($0.title).tag($0) }
                }
                .pickerValueTint()
                if resource == .other {
                    TextField("资源 ID", text: $otherResource)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } footer: {
                Text("要和音色所属的服务一致：复刻的声音按复刻时用的版本选「声音复刻 2.0」或「声音复刻 1.0」；语音合成 2.0 的音色选「语音合成 2.0」；按并发计费等其他情况选「其他」，填控制台上写的资源 ID。")
            }
            .groupedRow()

            if Edition.isMainland {
                Section {
                    Toggle("已取得声音本人的同意", isOn: $ownerAgreed)
                } footer: {
                    Text("复刻谁的声音，要先征得他本人同意。不要用别人的声音冒充本人，也不要用来骗人或做违法的事。")
                }
                .groupedRow()
            }

            Section {
                Button(action: hear) {
                    HStack(spacing: 8) {
                        if loading { ProgressView().tint(Palette.onInk) }
                        Text(playing ? "停止" : "试听")
                    }
                }
                .buttonStyle(.capsule(height: 50))
                .disabled(draft == nil || duplicate)
            } footer: {
                status
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            Section {
                Link(destination: VolcSpeech.consoleURL) {
                    Label("打开豆包语音控制台", systemImage: "arrow.up.right.square")
                }
            }
            .groupedRow()
        }
        .groupedList()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("添加音色")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save).disabled(!verified || duplicate || !agreed)
            }
        }
        // Another id or resource has not been heard yet.
        .onChange(of: draft?.id) { changed() }
        .onChange(of: draft?.resource) { changed() }
        .onDisappear { preview.stop() }
    }

    /// The voice as filled in; nil without an id or a resource.
    private var draft: CallVoice? {
        let id = speaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let resource = resource == .other ? otherResource.trimmingCharacters(in: .whitespacesAndNewlines) : resource.rawValue
        guard !id.isEmpty, !resource.isEmpty else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return CallVoice(id: id, name: title.isEmpty ? id : title, resource: resource, custom: true)
    }

    /// The id is in the list already, a preset's or one added before.
    private var duplicate: Bool {
        guard let draft else { return false }
        return CallVoice.all.contains { $0.id == draft.id }
    }

    private var verified: Bool {
        guard let draft, let heard else { return false }
        return heard.id == draft.id && heard.resource == draft.resource
    }

    private var agreed: Bool { ownerAgreed || !Edition.isMainland }

    private var playing: Bool { draft.map { preview.playing == $0.id } ?? false }
    private var loading: Bool { draft.map { preview.loading == $0.id } ?? false }

    @ViewBuilder
    private var status: some View {
        Group {
            if duplicate {
                Text("这个音色已经在列表里了").foregroundStyle(.red)
            } else if let problem {
                Text(problem).foregroundStyle(.red)
            } else if verified, !agreed {
                Label("试听成功，打开上面的「已取得声音本人的同意」就可以保存了", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if verified {
                Label("试听成功，可以保存了", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text("保存前先试听一句，确认音色 ID 和资源都对。试听按火山引擎的价格计费。")
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    private func hear() {
        guard let draft else { return }
        Haptics.tap()
        dismissKeyboard()
        if playing {
            preview.stop()
            return
        }
        problem = nil
        preview.play(draft, for: purpose, onResult: { error in
            if let error {
                problem = error.localizedDescription
                Haptics.error()
            } else {
                heard = draft
                Haptics.success()
            }
        })
    }

    private func changed() {
        heard = nil
        problem = nil
        preview.stop()
    }

    private func save() {
        guard verified, let draft else { return }
        Task {
            // A name of its own is checked first, signed in first (mainland edition).
            guard await NameCheck.approve([(.voiceName, name)], scene: .customVoiceAdd, app: app) else { return }
            Haptics.success()
            CustomVoices.shared.add(draft)
            added(draft)
            dismiss()
        }
    }
}
