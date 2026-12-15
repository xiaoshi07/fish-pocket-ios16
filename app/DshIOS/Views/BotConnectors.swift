import SwiftUI

// MARK: - Faces

/// How a connector is shown: its name, what it gives a Bot and its mark, as the Fish Pocket
/// service lists it (`ConnectorCatalog`); DS Bot's own (English) for one the list does not have.
@MainActor
enum ConnectorBrand {
    static func entry(_ row: JSON) -> ConnectorList.Entry? { ConnectorCatalog.shared.list.entry(for: row) }

    static func name(_ row: JSON) -> String {
        entry(row)?.name.local ?? row["name"].string ?? row["id"].string ?? ""
    }

    static func about(_ row: JSON) -> String {
        entry(row)?.about.local ?? row["about"].string ?? ""
    }
}

/// A connector's tile: its mark (or initial) on its colour; one the list does not know gets a plain tile.
struct ConnectorIcon: View {
    let row: JSON
    var size: CGFloat = 40
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        let entry = ConnectorBrand.entry(row)
        ZStack {
            if let hex = entry?.color, let color = Color(hex: hex) {
                let light = Self.luminance(hex)
                // A near-black tile would vanish on a dark page: there it turns white, its mark dark.
                let flipped = scheme == .dark && light < 0.02
                let ink = flipped || light > 0.6 ? Color(white: 0.07) : Color.white
                shape.fill(flipped ? Color.white : color)
                if let mark = entry?.icon.flatMap(ConnectorMark.init) {
                    mark.fill(ink).frame(width: size * 0.56, height: size * 0.56)
                } else {
                    Text(String(ConnectorBrand.name(row).prefix(1)).uppercased()).font(.system(size: size * 0.48, weight: .bold, design: .rounded)).foregroundStyle(ink)
                }
            } else {
                shape.fill(Palette.control)
                Image(systemName: "puzzlepiece.extension.fill").font(.system(size: size * 0.44)).foregroundStyle(Palette.secondary)
            }
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(Palette.stroke, lineWidth: 0.5))
        .accessibilityHidden(true)
    }

/// How light a colour is, 0…1 (relative luminance).
    private static func luminance(_ hex: String) -> Double {
        guard let value = UInt32(hex.dropFirst(), radix: 16) else { return 0 }
        let channels = [16, 8, 0].map { shift -> Double in
            let channel = Double((value >> UInt32(shift)) & 0xff) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }
}

/// A connector's mark: the 24×24 SVG path the service sent, scaled into the frame it is given.
struct ConnectorMark: Shape {
    private let mark: Path

    /// nil for path data that does not read.
    @MainActor init?(_ data: String) {
        guard let mark = Self.read(data) else { return nil }
        self.mark = mark
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let transform = CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale).scaledBy(x: scale, y: scale)
        return mark.applying(transform)
    }

    /// Read once each: the list draws forty of them.
    @MainActor private static var cache: [String: Path] = [:]

    @MainActor private static func read(_ data: String) -> Path? {
        if let path = cache[data] { return path }
        guard let path = SVGPath.parse(data).map(Path.init) else { return nil }
        cache[data] = path
        return path
    }
}

// MARK: - The list

/// Services the Bots can use through MCP: signed in once, shared by the team. The ones in use
/// come first; the rest are found by kind or by name. Which ones are listed, in what kinds, is the
/// Fish Pocket service's list (`ConnectorCatalog`); the user's own and the ones they connected stay
/// whatever it says. This phone's own device capabilities are a category here too (`device`): they
/// need no plugin, so that part shows whatever the Bot plugin does.
struct BotConnectorsPage: View {
    @EnvironmentObject private var app: AppModel
    @State private var adding = false
    @State private var query = ""
    /// nil: every kind.
    @State private var category: String?

    /// The category of this phone's device capabilities, which are not MCP services.
    private static let device = "device"
    /// The user's own connectors, and DS Bot's that the list does not have a kind for.
    private static let custom = "custom"

    var body: some View { statsBody.statsPage("connectors") }

    @ViewBuilder private var statsBody: some View {
        let team = app.botTeam
        let list = ConnectorCatalog.shared.list
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = list.rows(team.connectors)
        let order = list.categories.map(\.id) + [Self.custom]
        let rows = all.filter { row in
            needle.isEmpty || ConnectorBrand.name(row).lowercased().contains(needle) || (row["name"].string ?? "").lowercased().contains(needle)
                || ConnectorBrand.about(row).lowercased().contains(needle)
        }
        // In use, or on the way there: the ones that need a hand first.
        let mine = rows.filter { $0["state"].string != "off" }.sorted { Self.rank($0) < Self.rank($1) }
        let kinds = order.filter { kind in all.contains { list.kind($0) == kind } }
        List {
            if needle.isEmpty {
                Section { pills([Self.device] + kinds) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            // This phone's own capabilities, listed right here: switched on in place, no page to open.
            // Picked on their own, they get the whole page (privacy note, activity, system settings).
            if needle.isEmpty, category == nil || category == Self.device {
                NativeCapabilitySections(compact: category == nil)
            }
            if category == nil, !mine.isEmpty {
                Section(needle.isEmpty ? String(localized: "已连接") : String(localized: "已连接里找到的")) { ForEach(mine, id: \.["id"]) { link($0) } }
                    .groupedRow()
            }
            ForEach(order.filter { category == nil || $0 == category }, id: \.self) { kind in
                // With every kind shown, the ones in use are above already.
                let group = rows.filter { list.kind($0) == kind && (category != nil || $0["state"].string == "off") }
                if !group.isEmpty {
                    Section(title(kind)) { ForEach(group, id: \.["id"]) { link($0) } }
                        .groupedRow()
                }
            }
            if !needle.isEmpty, rows.isEmpty {
                Section { Text("没有找到「\(query)」").font(.footnote).foregroundStyle(Palette.secondary) }
                    .groupedRow()
            }
            if needle.isEmpty, category == nil, team.status != .ready {
                Section {
                    Text("连接外部服务要等内置的 Bot 插件启动之后。").font(.footnote).foregroundStyle(Palette.secondary)
                }
                .groupedRow()
            }
            if needle.isEmpty, team.status == .ready, category == nil || category == Self.custom {
                Section {
                    Button { adding = true } label: { Label("添加自定义连接器", systemImage: "plus") }
                } footer: {
                    Text("连上的服务，普通会话和 Bot 都能用。连接器是 MCP 服务，iOS 上只能用网址形式的，需要启动本地命令的那种只能在电脑上用。")
                }
                .groupedRow()
            }
        }
        .groupedList()
        .navigationTitle("连接器")
        .navigationBarTitleDisplayMode(.inline)
        .searchableDrawn(text: $query, prompt: "搜索服务")
        .sheet(isPresented: $adding) { CustomConnectorSheet() }
        .task { await team.refreshState() }
        .task { await ConnectorCatalog.shared.refresh(force: true) }
    }

    private func link(_ row: JSON) -> some View {
        NavigationLink { BotConnectorPage(id: row["id"].string ?? "") } label: { ConnectorRow(row: row) }
    }

    /// The kinds, as capsules that scroll sideways; the picked one is filled.
    private func pills(_ kinds: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill(String(localized: "全部"), picked: category == nil) { category = nil }
                ForEach(kinds, id: \.self) { kind in pill(title(kind), picked: category == kind) { category = kind } }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
        }
    }

    private func pill(_ title: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) { action() }
        } label: {
            Text(title).font(.subheadline.weight(picked ? .semibold : .regular))
                .foregroundStyle(picked ? Palette.onInk : Palette.ink)
                .padding(.horizontal, 14).frame(height: 34)
                .background(picked ? Palette.ink : Palette.control, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// What needs the user first: broken, then waiting for a sign-in, then connecting, then fine.
    private static func rank(_ row: JSON) -> Int {
        switch row["state"].string {
        case "error": 0
        case "needs-client", "needs-sign-in": 1
        case "connecting": 2
        default: 3
        }
    }

    /// A kind's name: the service's, or ours for the two that are not services' kinds.
    private func title(_ kind: String) -> String {
        switch kind {
        case Self.device: String(localized: "本机能力")
        case Self.custom: String(localized: "自定义")
        default: ConnectorCatalog.shared.list.categories.first { $0.id == kind }?.title.local ?? String(localized: "自定义")
        }
    }
}

private struct ConnectorRow: View {
    let row: JSON

    var body: some View {
        HStack(spacing: 12) {
            ConnectorIcon(row: row, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(ConnectorBrand.name(row)).foregroundStyle(Palette.ink)
                let about = ConnectorBrand.about(row)
                if !about.isEmpty { Text(about).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            // One not in use says nothing: the list would be forty lines of 「未连接」.
            if row["state"].string != "off" { ConnectorState(row: row) }
        }
        .padding(.vertical, 2)
    }
}

/// Where a connector stands, in a word and its colour.
struct ConnectorState: View {
    let row: JSON

    var body: some View {
        let (symbol, text, color): (String?, String, Color) = switch row["state"].string {
        case "ready": ("checkmark.circle.fill", row["account"].string ?? String(localized: "已连接"), Palette.added)
        case "connecting": (nil, String(localized: "连接中"), Palette.running)
        case "error": ("exclamationmark.circle.fill", String(localized: "出错"), Palette.removed)
        case "needs-client", "needs-sign-in": ("person.crop.circle.badge.exclamationmark", String(localized: "需要登录"), Palette.waiting)
        default: (nil, String(localized: "未连接"), Palette.faint)
        }
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) } else if row["state"].string == "connecting" { ProgressView().controlSize(.mini) }
            Text(text).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(color)
    }
}

// MARK: - One connector

/// One connector: connect it the way it signs in, then which Bots may use it.
struct BotConnectorPage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    /// DS Bot's id, or the list's for a service it has not added yet.
    let id: String
    @State private var key = ""
    @State private var token = ""
    @State private var pasted = ""
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var busy = false

    /// The connector as DS Bot has it, or the list's stand-in for one not added yet (`listed`).
    private var row: JSON { ConnectorCatalog.shared.list.row(id, in: app.botTeam.connectors) ?? .null }
    /// The id DS Bot knows it by, once it has it.
    private var target: String { row["id"].string ?? id }

    var body: some View {
        let row = row
        let state = row["state"].string ?? "off"
        let kind = row["auth"]["kind"].string ?? "none"
        let entry = ConnectorBrand.entry(row)
        let standIn = row["listed"].bool == true
        List {
            Section { header(row, state: state) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            if state == "ready" || state == "connecting" && row["pending"].isNull {
                connected(row)
            } else if let pending = row["pending"].nonNull {
                signingIn(pending)
            } else if state == "needs-client" {
                Section {
                    TextField("Client ID", text: $clientId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Client Secret（可不填）", text: $clientSecret)
                } footer: { Text("这个服务需要你自己的 OAuth 应用。在服务的开发者后台创建后，把 Client ID 填在这里。") }
                .groupedRow()
                action("继续登录", disabled: clientId.isEmpty) { run("connector-client", ["id": .string(target), "clientId": .string(clientId), "clientSecret": .string(clientSecret)]) }
            } else {
                switch kind {
                case "none":
                    action("连接", footer: "不需要登录，连上就能用。") {
                        if standIn, let entry { add(entry) } else { run("connector-connect", ["id": .string(target)]) }
                    }
                case "key":
                    Section {
                        SecureField("API Key", text: $key)
                        if let url = (row["auth"]["keyUrl"].string ?? entry?.mcp?.keyUrl).flatMap(URL.init(string:)) { Link("去申请 Key", destination: url) }
                    }
                    .groupedRow()
                    action("保存并连接", disabled: key.isEmpty) {
                        if standIn, let entry { add(entry, key: key) } else { run("connector-connect", ["id": .string(target), "key": .string(key)]) }
                    }
                default:
                    action(target == "github" ? "用 GitHub 账号登录" : "登录并连接", footer: "会在 App 里打开登录页面，登录完回到这里。") {
                        if standIn, let entry { add(entry) } else { run("connector-connect", ["id": .string(target)]) }
                    }
                    if target == "github" {
                        Section {
                            SecureField("Personal Access Token", text: $token)
                            Button("用令牌连接") { run("connector-connect", ["id": .string(target), "token": .string(token)]) }.disabled(token.isEmpty || busy)
                        } header: { Text("或者粘贴令牌") }
                        .groupedRow()
                    }
                }
            }
            // One the list offers goes when it is disconnected; only the user's own are removed.
            if row["custom"].bool == true, entry == nil {
                Section {
                    Button("移除这个连接器", role: .destructive) {
                        Task { if await call("connector-remove", ["id": .string(target)]) { dismiss() } }
                    }
                }
                .groupedRow()
            }
        }
        .groupedList()
        .disabled(busy)
        .navigationTitle(ConnectorBrand.name(row))
        .navigationBarTitleDisplayMode(.inline)
        .dshOnChangeValue(of: row["pending"]["url"].string) { url in
            // A browser sign-in: the page runs inside the app so the engine, which listens for
            // the redirect, keeps running.
            if let url = url.flatMap(URL.init(string:)) { InAppSafari.open(url) }
        }
    }

    /// The service's face, what it gives a Bot, and where the connection stands.
    private func header(_ row: JSON, state: String) -> some View {
        VStack(spacing: 8) {
            ConnectorIcon(row: row, size: 76)
            Text(ConnectorBrand.name(row)).font(.title3.weight(.semibold)).padding(.top, 4)
            let about = ConnectorBrand.about(row)
            if !about.isEmpty { Text(about).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            ConnectorState(row: row)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            if let error = row["error"].string, state == "error" {
                Text(BotErrorText.text(error)).font(.footnote).foregroundStyle(Palette.removed).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    /// The one thing to do on the page, as the page's one filled button.
    private func action(_ title: LocalizedStringKey, footer: LocalizedStringKey? = nil, disabled: Bool = false, run: @escaping () -> Void) -> some View {
        Section {
            Button { Haptics.tap(); run() } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(Palette.onInk) }
                    Text(title)
                }
            }
            .buttonStyle(.capsule(height: 50))
            .disabled(disabled || busy)
        } footer: {
            if let footer { Text(footer).frame(maxWidth: .infinity).multilineTextAlignment(.center) }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder
    private func connected(_ row: JSON) -> some View {
        let team = app.botTeam
        let off = Set(row["offFor"].array.compactMap(\.string))
        if row["account"].string != nil || (row["tools"].int ?? 0) > 0 {
            Section {
                if let account = row["account"].string { LabeledContent("账号", value: account) }
                if let tools = row["tools"].int, tools > 0 { LabeledContent("可用工具", value: String(localized: "\(tools) 个")) }
            }
            .groupedRow()
        }
        Section {
            ForEach(team.bots) { bot in
                Toggle(isOn: Binding(get: { !off.contains(bot.id) }, set: { on in
                    var next = off
                    if on { next.remove(bot.id) } else { next.insert(bot.id) }
                    run("connector-set", ["id": .string(target), "offFor": .array(next.sorted().map(JSON.string))])
                })) {
                    HStack(spacing: 10) { BotAvatar(bot: bot, size: 26); Text(bot.name) }
                }
            }
        } header: { Text("哪些 Bot 可以用") } footer: { Text("这里只管 Bot。普通会话一直可以用。") }
        .groupedRow()
        if !row["readOnly"].isNull {
            Section {
                Toggle("只读", isOn: Binding(get: { row["readOnly"].bool ?? false }, set: { run("connector-set", ["id": .string(target), "readOnly": .bool($0)]) }))
            } footer: { Text("只读时 Bot 只能查询，不能修改这个服务里的内容。") }
            .groupedRow()
        }
        Section {
            if row["state"].string == "error" { Button("重试") { run("connector-retry", ["id": .string(target)]) } }
            Button("断开连接", role: .destructive) { run("connector-disconnect", ["id": .string(target)]) }
        }
        .groupedRow()
    }

    @ViewBuilder
    private func signingIn(_ pending: JSON) -> some View {
        if pending["kind"].string == "device" {
            Section {
                LabeledContent("验证码", value: pending["userCode"].string ?? "")
                Button("复制验证码并打开网页") {
                    copyToPasteboard(pending["userCode"].string ?? "")
                    if let url = pending["verificationUri"].string.flatMap(URL.init(string:)) { InAppSafari.open(url) }
                }
                Button("取消") { cancelSignIn() }
            } footer: { Text("在打开的网页里粘贴验证码并授权，这里会自动连上。") }
            .groupedRow()
        } else {
            Section {
                if let url = pending["url"].string.flatMap(URL.init(string:)) { Button("打开登录页面") { InAppSafari.open(url) } }
                Button("取消") { cancelSignIn() }
            }
            .groupedRow()
            Section {
                TextField("登录完成后地址栏里的网址", text: $pasted, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("完成登录") { run("connector-sign-in-code", ["id": .string(target), "input": .string(pasted)]) }.disabled(pasted.isEmpty)
            } footer: { Text("登录后页面没有自动回来的话，把最后那个网址整段粘贴到这里。") }
            .groupedRow()
        }
    }

    /// A service the list offers that DS Bot does not have: added as a connector of the user's
    /// (with the key in its header), then signed in from its own row, as one of DS Bot's would be.
    private func add(_ entry: ConnectorList.Entry, key: String? = nil) {
        guard let remote = entry.mcp else { return }
        Task {
            var payload: [String: JSON] = ["name": .string(entry.name.text(["en"])), "url": .string(remote.url)]
            if remote.auth == "oauth" { payload["oauth"] = .bool(true) }
            if let key { payload["headers"] = .object([remote.keyHeader ?? "Authorization": .string((remote.keyPrefix ?? "Bearer ") + key)]) }
            guard await call("connector-add", payload), remote.auth == "oauth", row["listed"].bool != true, row["state"].string != "ready" else { return }
            await call("connector-connect", ["id": .string(target)])
        }
    }

    /// Stops signing in. A service from the list was only added to DS Bot to be connected, so
    /// giving up also removes it: the row goes back to the list's stand-in, and the Agent's
    /// `connectors` doesn't keep a half-added copy.
    private func cancelSignIn() {
        let id = target, added = ConnectorBrand.entry(row)?.mcp != nil && row["custom"].bool == true
        Task {
            guard await call("connector-cancel", ["id": .string(id)]), added else { return }
            await call("connector-disconnect", ["id": .string(id)])
        }
    }

    private func run(_ endpoint: String, _ payload: [String: JSON]) {
        Task { _ = await call(endpoint, payload) }
    }

    @discardableResult
    private func call(_ endpoint: String, _ payload: [String: JSON]) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let value = try await app.botTeam.call(endpoint, .object(payload))
            app.botTeam.applyConnectors(value)
            await app.botTeam.refreshState()
            return true
        } catch {
            app.showToast(BotErrorText.text(error.localizedDescription), tone: .warning)
            return false
        }
    }
}

/// A connector of the user's own: an MCP server at an HTTPS address, or plain HTTP on the
/// local network (the engine lets those through, runtime/lan-http.mjs).
private struct CustomConnectorSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var headers = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名字", text: $name)
                    TextField("https://…", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("局域网里的服务（比如家里电脑上的）也可以填 http:// 地址。") }
                Section {
                    TextField("Authorization: Bearer …", text: $headers, axis: .vertical).lineLimit(2...).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("请求头（可不填）") } footer: { Text("一行一个，写成「名字: 值」。值可以写 $DSH_SECRET_名字，引用保存的密钥。") }
            }
            .navigationTitle("自定义连接器")
            .navigationBarTitleDisplayMode(.inline)
            .saveToolbar(canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty && url.hasPrefix("http"), saving: saving, cancel: { dismiss() }) {
                saving = true
                Task {
                    var fields: [String: JSON] = [:]
                    for line in headers.split(separator: "\n") {
                        guard let colon = line.firstIndex(of: ":") else { continue }
                        fields[line[..<colon].trimmingCharacters(in: .whitespaces)] = .string(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
                    }
                    do {
                        let value = try await app.botTeam.call("connector-add", ["name": .string(name), "url": .string(url), "headers": .object(fields)])
                        app.botTeam.applyConnectors(value)
                        dismiss()
                    } catch {
                        app.showToast(BotErrorText.text(error.localizedDescription), tone: .warning)
                    }
                    saving = false
                }
            }
        }
    }
}

