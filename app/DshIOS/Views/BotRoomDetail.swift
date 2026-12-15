import SwiftUI

/// A group chat's page: its name and notice, who is in it and who speaks first,
/// its scheduled tasks, and stopping or deleting it.
struct RoomDetailView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let roomId: String
    @State private var confirmingDelete = false
    @State private var adding = false
    @State private var confirmingFullAccess = false
    @State private var draftingGoal = false
    @State private var confirmingGoalStop = false
    @State private var avatarOpen = false
    @StateObject private var schedules: BotSchedules

    init(roomId: String) {
        self.roomId = roomId
        _schedules = StateObject(wrappedValue: BotSchedules(target: .room(roomId)))
    }

    var body: some View { statsBody.statsPage("group-profile") }

    @ViewBuilder private var statsBody: some View {
        let team = app.botTeam
        NavigationStack {
            Group {
                if let room = team.room(roomId) {
                    List {
                        Section {
                            VStack(spacing: 8) {
                                // A tap on it gives the group a photo of its own.
                                Button { avatarOpen = true } label: {
                                    RoomAvatar(room: room, size: 88)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "pencil").font(.system(size: 12, weight: .bold)).foregroundStyle(.primary)
                                                .frame(width: 28, height: 28).background(Color(.secondarySystemGroupedBackground), in: Circle())
                                                .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2))
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("更换群头像")
                                Text("\(room.members.count) 个 Bot").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        about(room)
                        members(room)
                        speaking(room)
                        RoomGoalSection(room: room, drafting: $draftingGoal, confirmingStop: $confirmingGoalStop)
                        Section {
                            NavigationLink { BotFolderPage(target: .room(room.id)) } label: {
                                LabeledContent {
                                    Text(BotFolderPage.summary(workDir: room.workDir, extra: room.extraDirs, none: String(localized: "各用自己的"))).lineLimit(1)
                                } label: { Label("工作文件夹", systemImage: "folder") }
                            }
                            if team.team["memory"].bool != false {
                                NavigationLink { RoomMemoryPage(roomId: room.id) } label: { Label("群记忆", systemImage: "brain.head.profile") }
                            }
                        }
                        .groupedRow()
                        if !team.permissionOptions.isEmpty { permission(room) }
                        BotScheduleSection(schedules: schedules)
                        manage(room)
                    }
                    .groupedList()
                    .sheet(isPresented: $adding) { RoomAddMembersSheet(roomId: room.id) }
                    .sheet(isPresented: $avatarOpen) { RoomAvatarSheet(roomId: room.id).sheetNotices() }
                    .botSchedules(schedules, app: app)
                    .sheet(isPresented: $draftingGoal) { GoalDraftSheet(roomId: room.id).sheetNotices() }
                    .alert("让群里的 Bot 都用完全权限？", isPresented: $confirmingFullAccess) {
                        Button("取消", role: .cancel) {}
                        Button("启用", role: .destructive) { Task { await team.update(room, ["permission": "danger-full-access"]) } }
                    } message: {
                        Text("它们在这个群里改文件、跑命令都不再先问你。只在信任要做的事时使用。")
                    }
                    .confirmationDialog("停止这个目标？", isPresented: $confirmingGoalStop, titleVisibility: .visible) {
                        Button("停止", role: .destructive) { RoomGoalSection.control("stop", room: room, team: team) }
                    } message: { Text("群里正在做的事也会一起停下。") }
                    .permanentDeleteConfirmation(
                        isPresented: $confirmingDelete, title: Text("删除「\(team.name(of: room))」？"),
                        detail: Text("群里的聊天记录会永久删除，群记忆和定时任务也会移除，无法恢复。成员 Bot 自己的私聊和记忆不受影响。")
                    ) { Task { await delete(room) } }
                } else {
                    ContentUnavailableView("这个群聊已经不在了", systemImage: "person.2.slash")
                }
            }
            .navigationTitle(team.room(roomId).map(team.name(of:)) ?? String(localized: "群聊"))
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
        }
        .settingsStyle()
    }

    @ViewBuilder
    private func about(_ room: RoomInfo) -> some View {
        let team = app.botTeam
        Section {
            NavigationLink {
                BotTextPage(title: "群名", value: room.named ? room.name : "", limit: 60, placeholder: "不填就用成员的名字", optional: true, checked: .group) {
                    await team.update(room, ["name": .string($0)])
                }
            } label: {
                LabeledContent { Text(team.name(of: room)).lineLimit(1) } label: { Label("群名", systemImage: "tag") }
            }
            NavigationLink {
                BotTextPage(title: "群公告", value: room.notice, limit: 2000, multiline: true, placeholder: "群里每个 Bot 发言前都会先读", optional: true, checked: .groupNotice) {
                    await team.update(room, ["notice": .string($0)])
                }
            } label: {
                LabeledContent {
                    Text(room.notice.isEmpty ? String(localized: "未填写") : ToolCall.firstLine(room.notice)).lineLimit(1)
                } label: { Label("群公告", systemImage: "megaphone") }
            }
        }
        .groupedRow()
    }

    @ViewBuilder
    private func members(_ room: RoomInfo) -> some View {
        let team = app.botTeam
        Section {
            ForEach(room.members, id: \.self) { id in
                let bot = team.bot(id)
                HStack(spacing: 12) {
                    BotAvatar(bot: bot, name: id, size: 32)
                    Text(bot?.name ?? id)
                    if room.admin == id { Text("群主").font(.footnote).foregroundStyle(.secondary) }
                    Spacer()
                    if team.isWorking(id) {
                        StatusDot(state: .running, size: 6)
                        Button("停下") {
                            Haptics.firm()
                            Task { await team.run("stop-member-work", ["roomId": .string(room.id), "botId": .string(id)]) }
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                }
                .swipeActions {
                    if room.members.count > 2 {
                        Button("移出", role: .destructive) { Task { await team.update(room, ["remove": [.string(id)]]) } }
                            .tint(Palette.swipeDestructive)
                    }
                }
            }
            if room.members.count < 12 && team.bots.contains(where: { !room.members.contains($0.id) }) {
                Button { adding = true } label: { Label("添加成员", systemImage: "plus") }
            }
        } header: {
            Text("成员")
        } footer: {
            Text("左滑可以移出成员。一个群至少两个、最多十二个 Bot。")
        }
        .groupedRow()
    }

    @ViewBuilder
    private func speaking(_ room: RoomInfo) -> some View {
        let team = app.botTeam
        Section {
            Picker(selection: Binding(get: { room.admin ?? "" }, set: { id in
                Task { await team.update(room, ["admin": id.isEmpty ? .null : .string(id)]) }
            })) {
                Text("不设群主").tag("")
                ForEach(room.members, id: \.self) { id in Text(team.bot(id)?.name ?? id).tag(id) }
            } label: { Label("群主", systemImage: "crown") }
            .pickerValueTint()
            if room.admin != nil {
                Picker(selection: Binding(get: { room.mode }, set: { mode in
                    Task { await team.update(room, ["mode": .string(mode)]) }
                })) {
                    Text("群主先接，再点名").tag("admin")
                    Text("每个 Bot 轮流回复").tag("everyone")
                } label: { Label("谁先回复", systemImage: "arrow.triangle.branch") }
                .pickerValueTint()
            }
        } header: {
            Text("发言")
        } footer: {
            Text(room.admin == nil
                 ? "没有群主时，你发的每条消息，群里的 Bot 都会轮流回复。"
                 : room.mode == "admin" ? "你发的消息先交给群主，群主再 @ 需要的成员。@ 某个 Bot 时直接交给它。" : "你发的每条消息，群主先回，其他 Bot 再轮流回复。")
        }
        .groupedRow()
    }

    @ViewBuilder
    private func permission(_ room: RoomInfo) -> some View {
        let team = app.botTeam
        Section {
            Picker(selection: Binding(get: { room.permission ?? "" }, set: { value in
                if value == "danger-full-access" { confirmingFullAccess = true; return }
                Task { await team.update(room, ["permission": value.isEmpty ? .null : .string(value)]) }
            })) {
                Text("各用自己的权限").tag("")
                ForEach(team.permissionOptions, id: \.["value"]) { option in
                    Text(SettingsView.permissionName(option)).tag(option["value"].string ?? "")
                }
            } label: { Label("权限", systemImage: "lock.shield") }
            .pickerValueTint()
        } footer: {
            Text("统一设了权限，群里的 Bot 在这个群里都按它工作。")
        }
        .groupedRow()
    }

    @ViewBuilder
    private func manage(_ room: RoomInfo) -> some View {
        let team = app.botTeam
        let busy = room.members.contains(where: team.isWorking)
        Section {
            if busy {
                Button("让所有人停下") {
                    Haptics.firm()
                    Task { await team.run("stop-room-work", ["roomId": .string(room.id)]) }
                }
            }
            Button("删除群聊", role: .destructive) { confirmingDelete = true }
        }
        .groupedRow()
    }

    private func delete(_ room: RoomInfo) async {
        Haptics.firm()
        if await app.botTeam.deleteRoom(room) {
            dismiss()
            app.botTeam.openRequest = BotOpenRequest(route: nil)
        }
    }
}

/// Bots to add to a group: the team's others.
private struct RoomAddMembersSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let roomId: String
    @State private var picked: Set<String> = []
    @State private var saving = false

    var body: some View {
        let team = app.botTeam
        let room = team.room(roomId)
        let others = team.bots.filter { !(room?.members.contains($0.id) ?? true) }
        NavigationStack {
            Form {
                Section {
                    ForEach(others) { bot in
                        Button {
                            if picked.contains(bot.id) { picked.remove(bot.id) } else { picked.insert(bot.id) }
                            Haptics.select()
                        } label: {
                            HStack(spacing: 12) {
                                BotAvatar(bot: bot, size: 32)
                                Text(bot.name).foregroundStyle(Palette.ink)
                                Spacer()
                                Image(systemName: picked.contains(bot.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(bot.id) ? Palette.ink : Palette.faint)
                            }
                        }
                    }
                } footer: {
                    if let room { Text("最多还能加 \(max(0, 12 - room.members.count)) 个。") }
                }
            }
            .navigationTitle("添加成员")
            .navigationBarTitleDisplayMode(.inline)
            .saveToolbar(canSave: !picked.isEmpty && (room.map { $0.members.count + picked.count <= 12 } ?? false), saving: saving, cancel: { dismiss() }) {
                guard let room else { return }
                saving = true
                Task {
                    let done = await team.update(room, ["add": .array(picked.map(JSON.string))])
                    saving = false
                    if done { dismiss() }
                }
            }
        }
    }
}
