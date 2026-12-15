import SwiftUI

/// The earlier parts of a Bot's chat or a group, above the current one. ds-bot moves a long
/// conversation to a fresh session and keeps the old ones; `earlier` pages through them,
/// newest page first, each page oldest to newest. As in ds-bot's web (`EarlierParts`): the
/// first page loads as soon as the start of the current part is in, the next ones as the reader
/// nears the top, and a line with the time each part started stands between the parts.
struct BotEarlierParts: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.timelineScroll) private var scroll
    let sessionId: String
    @State private var items: [JSON] = []
    @State private var cursor: JSON = .null
    /// When the current part started (`startedAt` of the reply): the line below the earlier parts.
    @State private var startedAt: JSON = .null
    /// The first page has not come yet, or the next one is on its way.
    @State private var loading = true
    @State private var busy = false
    /// The first page was asked for.
    @State private var started = false
    @State private var failed = false
    /// The top of the earlier parts is within a screen of the visible timeline: time for the next page.
    @State private var nearTop = false
    /// It is on screen: the row below it is the one the reader is on.
    @State private var inView = false

    var body: some View {
        let rows = self.rows
        VStack(alignment: .leading, spacing: 16) {
            top
            ForEach(rows, id: \.id) { row in self.row(row.item).id(row.id) }
            if rows.contains(where: { $0.item["kind"].string != "divider" }) { Self.partLine(startedAt) }
        }
        .onAppear {
            guard !started else { return }
            started = true
            Task { await load(keeping: nil) }
        }
    }

    @ViewBuilder
    private var top: some View {
        if loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 36)
                .accessibilityLabel("正在加载更早的消息")
        } else if failed {
            Button { Task { await load(keeping: rows.first?.id) } } label: {
                Text("更早的消息没加载出来 · 重试").font(.footnote).foregroundStyle(Palette.removed).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain)
        } else if !cursor.isNull {
            Button { Task { await load(keeping: rows.first?.id) } } label: {
                Text("加载更早的消息").font(.footnote).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain)
            // A screen ahead of the reader, as the web's 600 px margin.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
                nearTop = $0 > scroll.top - 600
                inView = $0 > scroll.top
            }
            // Again for each page: one that leaves the top near needs the next.
            .task(id: "\(nearTop)-\(items.count)") {
                guard nearTop else { return }
                // The first layout has this near until the bottom anchor takes hold.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, nearTop else { return }
                // Off screen, the bottom anchor keeps the reader's rows where they are as the page
                // lands above; on screen, the row under it is kept at the top.
                // Its own task: scrolling on must not cancel the request halfway.
                let anchor = inView ? rows.first?.id : nil
                Task { await load(keeping: anchor) }
            }
        }
    }

    /// The rows to draw, each with an id that stays as pages come in above it. Consecutive reply
    /// blocks of one turn read as one reply; a part line at either end has nothing to divide.
    private var rows: [(id: String, item: JSON)] {
        var out: [JSON] = []
        for item in items {
            if item["kind"].string == "bot", let last = out.last, last["kind"].string == "bot", last["turn"] == item["turn"] {
                out[out.count - 1] = ["kind": "bot", "turn": item["turn"], "time": last["time"], "seq": last["seq"],
                                      "text": .string((last["text"].string ?? "") + "\n\n" + (item["text"].string ?? ""))]
            } else {
                out.append(item)
            }
        }
        while out.last?["kind"].string == "divider" { out.removeLast() }
        if cursor.isNull, !loading { while out.first?["kind"].string == "divider" { out.removeFirst() } }
        var seen: [String: Int] = [:]
        return out.map { item in
            let key = "earlier:\(item["kind"].string ?? ""):\(item["seq"].double ?? item["time"].double ?? 0)"
            let count = seen[key, default: 0]
            seen[key] = count + 1
            return (count == 0 ? key : "\(key):\(count)", item)
        }
    }

    /// One page more; `keeping` is the row the reader is on, kept in place as the page lands above it.
    private func load(keeping anchor: String?) async {
        // Past the first page, only while there is more.
        guard !busy, items.isEmpty || !cursor.isNull else { return }
        busy = true
        loading = true
        defer { busy = false; loading = false }
        var payload: [String: JSON] = ["sessionId": .string(sessionId)]
        if !cursor.isNull { payload["cursor"] = cursor }
        do {
            let page = try await app.botTeam.call("earlier", .object(payload))
            items = page["items"].array + items
            cursor = page["cursor"]
            if !page["startedAt"].isNull { startedAt = page["startedAt"] }
            failed = false
            if let anchor { scroll.keep(anchor) }
        } catch {
            failed = true
        }
    }

    @ViewBuilder
    private func row(_ item: JSON) -> some View {
        let team = app.botTeam
        switch item["kind"].string {
        case "user":
            QuotedText(text: item["text"].string ?? "").font(.callout)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .userBubble()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 60)
                .textSelection(.enabled)
        case "bot":
            MarkdownView(text: item["text"].string ?? "")
        case "post":
            let bot = item["botId"].string.flatMap(team.bot)
            let text = item["text"].string.map(Self.withoutLongNote) ?? item["texts"].array.compactMap(\.string).joined(separator: "\n\n")
            RoomMessage(bot: bot, name: bot?.name ?? item["name"].string ?? "?", texts: [text], file: item["file"].nonNull, length: item["length"].int)
        case "answer":
            note(String(localized: "你回答了卡片"), symbol: "checkmark.bubble")
        case "closed":
            note(String(localized: "卡片没有回答"), symbol: "xmark.circle")
        case "view":
            note(item["title"].string.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "表单"), symbol: "rectangle.on.rectangle")
        case "event":
            let name = item["name"].string ?? String(localized: "其他 Bot")
            switch item["role"].string {
            case "request": note(String(localized: "\(name)交来一件事"), symbol: "arrow.down.message")
            case "reply": note(String(localized: "\(name)回复了"), symbol: "arrowshape.turn.up.left")
            case "report": note(String(localized: "群聊里的回复"), symbol: "person.3")
            case "stopped", "cancelled": note(String(localized: "\(name)的工作已停止"), symbol: "stop.circle")
            // A reminder's bookkeeping, with no text: nothing the reader needs.
            case "schedule": EmptyView()
            // A note, a question or an answer from another Bot (the web's `Message from`).
            default: note(String(localized: "来自\(name)的消息"), symbol: "bubble.left")
            }
        case "divider":
            Self.partLine(item["time"])
        default:
            EmptyView()
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.footnote).foregroundStyle(Palette.secondary)
    }

    /// A thin line where a part starts, with when it started (ds-bot's `PartLine`).
    static func partLine(_ time: JSON) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(Palette.stroke).frame(height: 1)
            if let date = BotInfo.date(time) {
                Text(dayLabel(date)).font(.caption2).foregroundStyle(Palette.faint).fixedSize()
            }
            Rectangle().fill(Palette.stroke).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    /// 今天 18:30, or the weekday and date with the time (ds-bot's `dayLabel`).
    static func dayLabel(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return String(localized: "今天 \(clock)") }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " " + clock
    }

    /// A long post starts with the plugin's `[A long message: …]` note.
    static func withoutLongNote(_ text: String) -> String {
        guard text.hasPrefix("[A long message"), let end = text.firstIndex(of: "]") else { return text }
        return String(text[text.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The earlier parts of a chat whose current part was started clean, opened from the chat's
/// menu (ds-bot's web: the `Earlier messages` button above a clean part). Newest at the bottom.
struct BotEarlierPartsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let sessionId: String
    @State private var box = TimelineScroll.Box()
    @State private var top: CGFloat = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    BotEarlierParts(sessionId: sessionId)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                .modifier(TimelineAnchor())
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top = $0 }
                .environment(\.timelineScroll, TimelineScroll(box, top: top) { id in
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))
                        proxy.scrollTo(id, anchor: .top)
                    }
                })
            }
            .navigationTitle("更早的消息")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
        }
    }
}
