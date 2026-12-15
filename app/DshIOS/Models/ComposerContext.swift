import Foundation
import Combine

/// One provider's models in the catalog.
struct ModelGroup: Identifiable {
    let id: String
    var name: String
    var models: [ModelChoice]
}

/// A row of the `/` menu: a host command or a client one (`/file`, `/model`).
struct CommandRow: Identifiable, Hashable {
    enum Kind: Hashable { case host(CommandDescriptor), file, model }
    var kind: Kind
    var name: String
    var label: String?
    var description: String
    var icon: String
    var section: String?
    var id: String { name }
}

/// What every conversation reads from the engine that is the same for all of them: the model
/// catalog, the permission presets, the Agent preset roster, and each session's `/` commands. Held
/// once per engine connection and read again only when the engine says one changed, as the web
/// holds them (`ModelCatalogDirectory`, the permission preset catalog, the command directories):
/// opening a conversation used to read every one of them again, on the engine's one thread, in
/// front of whatever the person did next.
@MainActor
final class EngineCatalogs: ObservableObject {
    /// One value and the revision (`app.revision(…)`) it was read at; callers at the same revision
    /// share a read that is out.
    @MainActor
    final class Slot {
        private var held: (revision: Int, value: JSON)?
        private var reading: (revision: Int, token: Int, task: Task<JSON?, Never>)?
        private var reads = 0

        /// What was read at `revision`, reading it if not yet; `force` reads again regardless
        /// (a key saved just now that the event has not caught up with). Nil when it failed and
        /// nothing was held before.
        func value(at revision: Int, force: Bool = false, read: @escaping @MainActor () async -> JSON?) async -> JSON? {
            if !force {
                if let held, held.revision == revision { return held.value }
                if let reading, reading.revision == revision { return await reading.task.value ?? held?.value }
            }
            reads += 1
            let token = reads
            let task = Task { await read() }
            reading = (revision, token, task)
            let value = await task.value
            if reading?.token == token { reading = nil }
            if let value, held.map({ $0.revision <= revision }) ?? true { held = (revision, value) }
            return value ?? held?.value
        }

        var loaded: Bool { held != nil }
        /// The newest value read, whichever call read it.
        var latest: JSON? { held?.value }
    }

    let catalog = Slot()
    let permissions = Slot()
    let roster = Slot()
    private var commands: [String: Slot] = [:]

    func commands(of sessionId: String) -> Slot {
        if let slot = commands[sessionId] { return slot }
        let slot = Slot()
        commands[sessionId] = slot
        return slot
    }
}

extension AppModel {
    /// The connection's shared catalogs.
    var catalogs: EngineCatalogs { sharedModel(&SharedModelKey.catalogs) { EngineCatalogs() } }

    /// The engine events after which the model catalog is read again (the web's `catalog.refresh()`).
    var modelCatalogRevision: Int {
        revision("llm/adapters-updated", "llm/models-updated", "settings/document-updated", "credentials/record-updated", "credentials/reference-updated")
    }

    var commandsRevision: Int { revision("commands/change", "agent-preset/selected") }
}

/// The model catalog as the pages show it: one parsed copy for the whole app, as the web keeps one
/// `ModelCatalogDirectory`. A conversation page opened later names its model in its first frame.
/// With a copy of its own it showed 「正在加载模型…」 until its read came back, and the bar, laid
/// out for that, showed the name cut short until the push ended: 新会话 flashed every time. A read
/// leaves what is shown in place until its answer replaces it.
///
/// The default a new session starts on is taken only once it holds still (#452). DSH saves every
/// `session/selectModel` as that default, DS Bot's own calls included, so when DS Bot puts one of
/// its Sessions on a Bot's model (every group member's after each engine start, a member's first
/// turn, a chat's next part) the default is the Bot's for a moment, until DS Bot writes the
/// person's back. Read in between, 新会话 named the Bot's line and then its own again, once for
/// each such Session. So a default that differs from the one shown waits (`pending`) until the
/// catalog events have been quiet for `quiet` and a read then still says the same. What the app
/// sets itself (a pick in a conversation, the 默认模型 page, 一键全部使用 Fish Pocket) is not in
/// doubt and is shown at once (`adoptDefault`).
@MainActor
final class ModelCatalog: ObservableObject  {
    typealias Selection = (provider: String, model: String, effort: String?)

    static let shared = ModelCatalog()

    /// How long the catalog events stay quiet before a changed default counts. DS Bot writes the
    /// person's default back 0.15–0.25 s after replacing it on the simulator; a phone is slower.
    static let quiet: Duration = .milliseconds(800)

    /// Providers in the app's order (`ComposerContext.ordered`).
    @Published private(set) var groups: [ModelGroup] = []
    /// Providers whose model list failed to load (`failures`), shown with a retry.
    @Published private(set) var failures: [(id: String, name: String, message: String)] = []
    @Published private(set) var defaultSelection: Selection?
    @Published private(set) var loaded = false
    @Published private var reads = 0
    var loading: Bool { reads > 0 }

    /// The connection that asked last: one replaced since (an engine restart) no longer writes here.
    private weak var asker: AppModel?
    /// The answer parsed into what is shown; the same answer again changes nothing on screen.
    private var shown: JSON?
    /// A default read that differs from the one shown, not yet known to hold.
    private var pending: Selection?
    private var settling: Task<Void, Never>?

    private init() {}

    /// Through the connection's slot (`EngineCatalogs.catalog`), which reads only when
    /// `app.modelCatalogRevision` moved, or `force` asks.
    func load(app: AppModel, force: Bool = false) async {
        asker = app
        reads += 1
        defer { reads -= 1 }
        let client = app.client, slot = app.catalogs.catalog
        _ = await slot.value(at: app.modelCatalogRevision, force: force) { try? await client.call("session/modelCatalog") }
        guard asker === app, let value = slot.latest else { return }
        show(value)
        weigh(Self.defaultOf(value))
    }

    /// The default the app has just set itself: shown now, without waiting for it to hold.
    func adoptDefault(_ selection: Selection) {
        stopSettling()
        defaultSelection = selection
    }

    /// A default just read: the first is shown as it comes, the one shown again ends any wait, and
    /// another waits until it holds (`settle`).
    private func weigh(_ read: Selection?) {
        guard let read else { return }
        guard defaultSelection != nil else {
            defaultSelection = read
            return
        }
        if Self.same(read, defaultSelection) { return stopSettling() }
        if Self.same(read, pending), settling != nil { return }
        pending = read
        if settling == nil { settling = Task { [weak self] in await self?.settle() } }
    }

    /// Waits until no catalog event has come for `quiet`, reads again and takes the default if it
    /// is still the one pending; one that moved on waits again.
    private func settle() async {
        while pending != nil, let app = asker {
            var revision: Int
            repeat {
                revision = app.modelCatalogRevision
                try? await Task.sleep(for: Self.quiet)
                if Task.isCancelled { return }
            } while app.modelCatalogRevision != revision
            let client = app.client
            let value = await app.catalogs.catalog.value(at: revision, force: true) { try? await client.call("session/modelCatalog") }
            if Task.isCancelled { return }
            // A read that failed leaves the wait to the next one a page or an event makes.
            guard asker === app, let value else { break }
            show(value)
            // Something changed while it was read: wait for quiet again.
            guard app.modelCatalogRevision == revision else { continue }
            let read = Self.defaultOf(value)
            if read == nil || Self.same(read, defaultSelection) {
                pending = nil
            } else if Self.same(read, pending) {
                defaultSelection = read
                pending = nil
            } else {
                pending = read
            }
        }
        settling = nil
    }

    private func stopSettling() {
        pending = nil
        settling?.cancel()
        settling = nil
    }

    private static func defaultOf(_ value: JSON) -> Selection? {
        guard let provider = value["default"]["provider"].string, let model = value["default"]["model"].string else { return nil }
        return (provider, model, value["default"]["reasoningEffort"].string)
    }

    private static func same(_ a: Selection?, _ b: Selection?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.provider == b.provider && a.model == b.model && a.effort == b.effort
    }

    /// The providers of a `session/modelCatalog` answer, in the app's order (Mini Apps read it too).
    static func groups(of value: JSON) -> [ModelGroup] {
        ComposerContext.ordered(value["groups"].array.map { group in
            let id = group["id"].string ?? ""
            return ModelGroup(id: id, name: ComposerContext.providerName(id, group["name"].string), models: group["models"].array.map { m in
                ModelChoice(
                    provider: id,
                    model: m["id"].string ?? "",
                    name: m["name"].string ?? m["id"].string ?? "",
                    reasoningEfforts: m["reasoning"]["efforts"].array.map { ($0["id"].string ?? "", $0["name"].string ?? "") },
                    defaultEffort: m["reasoning"]["defaultEffort"].string,
                    badge: ModelBadge(m["badge"])
                )
            })
        })
    }

    /// The providers and failures of an answer; the default is weighed apart (`weigh`).
    private func show(_ value: JSON) {
        guard value != shown else { return }
        shown = value
        loaded = true
        groups = Self.groups(of: value)
        failures = value["failures"].array.map {
            let id = $0["id"].string ?? ""
            return (id, ComposerContext.providerName(id, $0["name"].string), $0["message"].string ?? "")
        }
    }
}

/// What the composer and the model picker show of the engine for one conversation: the `/` catalog,
/// the model catalog, permission presets and the busy-Enter preference. The values come from the
/// connection's shared catalogs (`EngineCatalogs`, `ModelCatalog`, the settings mirror); each
/// follows its engine event.
@MainActor
final class ComposerContext: ObservableObject  {
    @Published private(set) var commands: [CommandDescriptor] = []
    /// The `/` catalog has been read for this conversation: it is read when first wanted.
    @Published private(set) var commandsLoaded = false
    /// The model catalog: the app's one copy, so a page that opens has it already.
    private var models: ModelCatalog { .shared }
    /// Providers in the app's order: Fish Pocket, the DeepSeek account, DeepSeek official, then the rest.
    var catalog: [ModelGroup] { models.groups }
    /// Providers whose model list failed to load (`failures`), shown with a retry.
    var catalogFailures: [(id: String, name: String, message: String)] { models.failures }
    var catalogDefault: (provider: String, model: String, effort: String?)? { models.defaultSelection }
    var catalogLoaded: Bool { models.loaded }
    var catalogLoading: Bool { models.loading }
    @Published private(set) var permissionOptions: [(value: String, name: String)] = []
    /// `ui-conversation.busyEnter` (C-141): what Send does while the agent runs; steer unless set to queue.
    @Published private(set) var busyEnter = "steer"

    /// What a conversation page needs as it opens; the `/` catalog waits until it is wanted.
    func load(app: AppModel) async {
        async let catalog: Void = loadCatalog(app: app)
        async let permissions: Void = loadPermissions(app: app)
        async let settings: Void = loadSettings(app: app)
        _ = await (catalog, permissions, settings)
    }

    /// The session's `/` commands, read the first time the composer wants them (it takes focus,
    /// the tray opens, a `/` line is sent), as the web reads them when its `/` menu warms.
    func loadCommands(_ model: SessionModel, app: AppModel) async {
        let client = model.client, sessionId = model.sessionId
        guard let value = await app.catalogs.commands(of: sessionId).value(at: app.commandsRevision, read: {
            try? await client.call("commands/list", ["agentId": .string(sessionId)])
        }) else { return }
        commandsLoaded = true
        commands = value.array.map {
            CommandDescriptor(
                name: $0["name"].string ?? "",
                description: $0["description"].string ?? "",
                definitionId: $0["definitionId"].string,
                hint: $0["input"].isNull ? nil : ($0["input"]["hint"].string ?? ""),
                acceptsAttachments: $0["input"]["attachments"].bool ?? false
            )
        }
    }

    /// The model catalog, shared by every conversation and the model lists without one. `force`
    /// reads it again now: after a write here whose engine event may not have arrived yet.
    func loadCatalog(app: AppModel, force: Bool = false) async {
        await models.load(app: app, force: force)
    }

    func loadPermissions(app: AppModel) async {
        let client = app.client
        guard let value = await app.catalogs.permissions.value(at: app.revision("permission-presets/catalog-changed"), read: {
            try? await client.call("permissionPresets/catalog")
        }) else { return }
        permissionOptions = value["options"].array.map { ($0["value"].string ?? "", $0["name"].string ?? "") }
    }

    /// From the connection's settings mirror, which reads `settings/describe` once per change.
    func loadSettings(app: AppModel) async {
        await app.settings.refresh(revision: app.settingsRevision)
        guard app.settings.loaded else { return }
        // The web's own default is to queue; here a send while the agent works steers it unless the
        // person chose 「排队」 in the web's settings (`user` holds only what they set).
        busyEnter = app.settings.namespace("ui-conversation")?["user"]["busyEnter"].string == "queue" ? "queue" : "steer"
    }

    static func providerName(_ id: String, _ name: String?) -> String {
        switch id {
        case "deepseek-account": String(localized: "DeepSeek 账号")
        case FishPocketAPI.provider: String(localized: "Fish Pocket 账号")
        default: Edition.providerName(id) ?? name ?? id
        }
    }

    /// Fish Pocket first (people who bought credits look for it here), then the DeepSeek account and
    /// official providers; the others keep their catalog order.
    static func ordered(_ groups: [ModelGroup]) -> [ModelGroup] {
        func rank(_ id: String) -> Int {
            switch id {
            case FishPocketAPI.provider: 0
            case "deepseek-account": 1
            case "deepseek-official": 2
            default: 3
            }
        }
        return groups.enumerated().sorted { (rank($0.element.id), $0.offset) < (rank($1.element.id), $1.offset) }.map(\.element)
    }

    // MARK: Model selection

    /// The session's choice, or the catalog default a fresh session will use.
    func selection(_ model: SessionModel) -> (provider: String, model: String, effort: String?)? {
        model.modelSelection ?? catalogDefault.map { ($0.provider, $0.model, nil) }
    }

    private func choice(_ provider: String, _ model: String) -> ModelChoice? {
        catalog.flatMap(\.models).first { $0.provider == provider && $0.model == model }
    }

    /// Move a conversation whose model no longer routes to one that does, before its
    /// next message. Two cases this is for. The first message went out with no key and
    /// no account, so its turn ran (and failed) on DeepSeek official and the session
    /// recorded that model; signing in moves the default to the account, but the session
    /// keeps the model its last request used and every later turn fails the same way,
    /// while a new session starts on the new default and works. And a conversation that
    /// has sent nothing runs on the default: signing in to Fish Pocket offers its models
    /// but leaves the default on DeepSeek official, where the first message would fail.
    /// The target is the catalog default, else the first model of a line signing in or a key
    /// opens (Fish Pocket, the DeepSeek account, DeepSeek's own API), as
    /// `session/initializeDefaultModel` picks the account's first when that call has not landed
    /// yet. Never a provider the person added: signed out of everything with only such a one
    /// left (a test entry, an address that no longer answers), the message went there and
    /// retried for a minute. Left on the gone model instead, the turn fails at once as signed
    /// out, and that opens the sign-in sheet (`credentialProblem == .missing`).
    func adoptRoutableModel(_ model: SessionModel, app: AppModel) async {
        guard model.subagentAddress == nil, let chosen = selection(model),
              choice(chosen.provider, chosen.model) == nil else { return }
        // The catalog in hand may predate the sign-in or the key: read it again before deciding.
        await loadCatalog(app: app, force: true)
        // A provider whose list failed to load this time is not known to be gone: leave it be.
        guard catalogLoaded, let current = selection(model), choice(current.provider, current.model) == nil,
              !catalogFailures.contains(where: { $0.id == current.provider }) else { return }
        let next: ModelChoice
        var effort: String?
        if let fallback = catalogDefault, let found = choice(fallback.provider, fallback.model) {
            next = found
            effort = fallback.effort
        } else if let first = catalog.first(where: { Self.signInLines.contains($0.id) })?.models.first {
            next = first
        } else {
            return
        }
        do {
            try await model.applyModel(provider: next.provider, model: next.model, effort: effort)
            // Worth saying only if this conversation has answered on the old model. Before that it was
            // just the default of a route with no credential, and signing in replaced it as expected.
            if model.hasReply { model.toast(String(localized: "\(current.model) 当前不可用，已切换到 \(next.name)")) }
        } catch {
            // The prompt goes out as before and its turn reports why.
        }
    }

    /// The lines a sign-in or the official key opens: the only ones a conversation is moved to unasked.
    static let signInLines: Set<String> = [FishPocketAPI.provider, "deepseek-account", "deepseek-official"]

    func currentChoice(_ model: SessionModel) -> ModelChoice? {
        guard let selection = selection(model) else { return nil }
        return catalog.flatMap(\.models).first { $0.provider == selection.provider && $0.model == selection.model }
    }

    func modelName(_ model: SessionModel) -> String {
        guard let selection = selection(model) else {
            return catalogLoaded ? String(localized: "请选择模型") : String(localized: "正在加载模型…")
        }
        return currentChoice(model)?.name ?? selection.model
    }

    /// The line (provider) the next turn goes through, as the model list names it; nil before the catalog knows it.
    func lineName(_ model: SessionModel) -> String? {
        guard let provider = selection(model)?.provider else { return nil }
        return catalog.first { $0.id == provider }?.name
    }

    /// The reasoning level in force, named as the catalog names it; nil when the model has none.
    func effortName(_ model: SessionModel) -> String? {
        guard let choice = currentChoice(model), !choice.reasoningEfforts.isEmpty,
              let current = selection(model)?.effort ?? choice.implicitEffort else { return nil }
        return choice.reasoningEfforts.first { $0.id == current }?.name
    }

    /// 「DeepSeek-V4-Pro · High」: the model and its level, for a menu row's subtitle.
    func modelSummary(_ model: SessionModel) -> String {
        [modelName(model), effortName(model)].compactMap { $0 }.joined(separator: " · ")
    }

    /// 「思考」maps to the adapter's `off` level and the model's default level. With no level
    /// picked it shows the level the request actually runs at (`ThinkingLevel.implicit`).
    func thinking(_ model: SessionModel) -> (choice: ModelChoice, on: String, off: String, isOn: Bool)? {
        guard let choice = currentChoice(model) else { return nil }
        let ids = choice.reasoningEfforts.map(\.id)
        guard let off = ThinkingLevel.off(in: ids),
              let on = choice.defaultEffort.flatMap({ $0 == off ? nil : $0 }) ?? ids.last(where: { $0 != off }) else { return nil }
        let current = selection(model)?.effort ?? choice.implicitEffort
        return (choice, on, off, current != off)
    }

    // MARK: Commands (C-99, C-100)

    /// The plan-mode plugin is in this session's catalog.
    var hasPlanMode: Bool { commands.contains { $0.builtinName == "plan" } }

    /// A typed line's command: exact name first, then a built-in's localized token.
    /// Returns the descriptor and the line spelled with the catalog name.
    func resolve(line: String) -> (CommandDescriptor, String)? {
        guard line.hasPrefix("/") else { return nil }
        let token = String(line.dropFirst().prefix { !$0.isWhitespace })
        guard !token.isEmpty else { return nil }
        let descriptor = commands.first { $0.name == token }
            ?? CommandDescriptor.aliases[token].flatMap { name in commands.first { $0.definitionId == CommandDescriptor.builtins[name] } }
        guard let descriptor else { return nil }
        return (descriptor, "/" + descriptor.name + line.dropFirst(token.count + 1))
    }

    /// The `/` menu: host commands (built-ins with their localized face) and the
    /// client's `/file` and `/model`. Commands taking arguments only open a draft.
    /// An empty query lists the 添加 and 指令 sections in usage order; a typed one ranks.
    func commandRows(query: String, leading: Bool) -> [CommandRow] {
        var rows: [CommandRow] = commands.map { descriptor in
            let face = Self.builtinFace(descriptor.builtinName)
            return CommandRow(kind: .host(descriptor), name: descriptor.name, label: face?.label,
                              description: face?.description ?? descriptor.description, icon: face?.icon ?? "command", section: nil)
        }
        let names = Set(rows.map(\.name))
        if !names.contains("file") {
            rows.append(CommandRow(kind: .file, name: "file", label: String(localized: "文件"), description: String(localized: "添加文件或图片"), icon: "paperclip", section: nil))
        }
        if !names.contains("model") {
            rows.append(CommandRow(kind: .model, name: "model", label: String(localized: "模型"), description: String(localized: "选择本会话使用的模型"), icon: "cpu", section: nil))
        }
        let visible = rows.filter { row in
            guard case .host(let descriptor) = row.kind else { return true }
            return leading || descriptor.hint == nil
        }
        guard query.isEmpty else { return FuzzyRank.rank(visible, query: query) { [$0.name] + ($0.label.map { [$0] } ?? []) } }
        let add = ["file", "goal", "plan"], listed = ["compact", "permission", "model", "export"]
        func pick(_ names: [String], _ section: String) -> [CommandRow] {
            names.compactMap { name in visible.first { $0.name == name } }.map { var row = $0; row.section = section; return row }
        }
        let rest = visible.filter { !add.contains($0.name) && !listed.contains($0.name) }.map { var row = $0; row.section = String(localized: "指令"); return row }
        return pick(add, String(localized: "添加")) + pick(listed, String(localized: "指令")) + rest
    }

    static func builtinFace(_ name: String?) -> (label: String, description: String, icon: String)? {
        switch name {
        case "goal": (String(localized: "目标"), String(localized: "设置或查看长期任务目标"), "scope")
        case "plan": (String(localized: "计划"), String(localized: "进入或退出计划模式"), "list.bullet.clipboard")
        case "compact": (String(localized: "压缩"), String(localized: "压缩以上对话内容"), "arrow.down.right.and.arrow.up.left")
        case "permission": (String(localized: "权限"), String(localized: "切换权限预设（沙箱模式与审批策略）"), "lock.shield")
        case "export": (String(localized: "导出日志"), String(localized: "将当前会话内容导出为 ZIP"), "square.and.arrow.down")
        default: nil
        }
    }

    /// The command-argument hint (C-84): the web's translation for built-ins, else the catalog's.
    func hint(for descriptor: CommandDescriptor, hasGoal: Bool) -> String? {
        guard let raw = descriptor.hint else { return nil }
        switch descriptor.builtinName {
        case "goal": return hasGoal ? String(localized: "当前目标进行中。可输入 edit 修改 / pause 暂停 / resume 继续 / clear 清除") : String(localized: "输入目标，智能体将持续执行")
        case "plan": return String(localized: "描述你的任务以生成计划")
        default: return raw.isEmpty ? nil : raw
        }
    }
}
