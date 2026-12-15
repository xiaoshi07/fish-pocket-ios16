import Foundation

/// One tool invocation as the conversation shows it: the call, then its result.
struct ToolCall: Identifiable, Hashable {
    let id: String
    var name: String
    var arguments: JSON
    var rawArguments: String
    var result: String?
    var resultImages: [Attachment] = []
    var isError = false
    /// `tool/result.data.error`: `{name, code, reason?}` (no message); `interrupted` is
    /// written here when the turn closed before the call had a result, as the web does.
    var errorCode: String?
    var errorName: String?
    var errorReason: String?
    /// `tool/result.data.meta`: the tool's `presentationMeta(args, value)`, present only on success.
    var meta: JSON = .null
    /// `tool/ptc-dispatch*`: what a `run_code` program called, in dispatch order.
    var subCalls: [ToolCall] = []
    /// What the native commands this call ran did, for the cards under it (`DeviceCards`).
    var device: [DeviceOutcome] = []
    /// For `todo_write`: the list recorded before this call; nil when there was none in the loaded window.
    var previousTodos: [TodoItem]?
    /// The loaded events reach the start of the session, so no earlier list can exist.
    var historyComplete = true
    var finished: Bool { result != nil }

    /// The one-line summary without a working directory to shorten paths against.
    var summary: String { rowSummary(cwd: nil) }

    /// `mcp__server__tool` shows as `tool`. DS Bot's `vault_shell` (0.4.7: a group member's
    /// command that uses a vault variable) is a shell command like `bash`, and shows as one.
    var displayName: String {
        let base = name.components(separatedBy: "__").last ?? name
        return base == "vault_shell" ? "bash" : base
    }
}

enum AssistantBlock: Identifiable, Hashable {
    case reasoning(id: String, text: String)
    case text(id: String, text: String)
    case tool(ToolCall)
    case image(id: String, attachment: Attachment)

    var id: String {
        switch self {
        case .reasoning(let id, _), .text(let id, _), .image(let id, _): return id
        case .tool(let call): return "tool-\(call.id)"
        }
    }

    /// A thinking block's id while it streams and after its message is kept, so an open
    /// sheet stays on it: `<turn>:<step>-<index>`, the step key the web uses. Nil without a step.
    static func reasoningId(turn: Int?, step: Int?, index: Int) -> String? {
        guard let turn, let step else { return nil }
        return "\(turn):\(step)-\(index)"
    }
}

/// An image or file block: `{type, attachment: {attachmentId, mediaType, bytes, width, height, name?, originalDimensions?}}`.
struct Attachment: Hashable {
    var attachmentId: String?
    var name: String?
    var mediaType: String?
    var width: Int?
    var height: Int?
    var bytes: Int?
    /// Size before the attachment service scaled it down, when it did.
    var originalWidth: Int?
    var originalHeight: Int?
    /// A `file` block: an uploaded file of any format, kept verbatim.
    var isFile = false

    init(attachmentId: String?, name: String? = nil, mediaType: String? = nil) {
        self.attachmentId = attachmentId
        self.name = name
        self.mediaType = mediaType
    }

    /// The ref sits under `attachment`; older logs carried its fields on the block itself.
    init(block: JSON) {
        isFile = block["type"].string == "file"
        let ref = block["attachment"].isNull ? block : block["attachment"]
        attachmentId = ref["attachmentId"].string
        name = ref["name"].string ?? block["name"].string
        mediaType = ref["mediaType"].string ?? block["mediaType"].string
        width = ref["width"].int
        height = ref["height"].int
        bytes = ref["bytes"].int
        originalWidth = ref["originalDimensions"]["width"].int
        originalHeight = ref["originalDimensions"]["height"].int
    }

    /// The stored ref `session/attachment` reads since 0.2.2 (it takes the whole
    /// ref, not just its id), rebuilt from the parsed fields so an older flat
    /// block still resolves.
    var ref: JSON? {
        guard let attachmentId, let mediaType, let bytes, let width, let height else { return nil }
        var value: [String: JSON] = [
            "attachmentId": .string(attachmentId),
            "mediaType": .string(mediaType),
            "bytes": .number(Double(bytes)),
            "width": .number(Double(width)),
            "height": .number(Double(height)),
        ]
        if let name { value["name"] = .string(name) }
        if let originalWidth, let originalHeight {
            value["originalDimensions"] = ["width": .number(Double(originalWidth)), "height": .number(Double(originalHeight))]
        }
        return .object(value)
    }

    /// Image blocks render inline; file blocks show as a name. A file ref has no
    /// media type (`{attachmentId, name, bytes}`), so the block's type decides.
    var isImage: Bool { !isFile && (mediaType?.hasPrefix("image/") ?? true) }

    /// Where the engine keeps an uploaded file, byte for byte under its own name
    /// (`DSH_HOME/attachments/v1/files/<aa>/<sha256>/<name>`, as `dsh-attachment-local`
    /// lays it out): the path the model is given, which the file preview reads too.
    var storedPath: String? {
        guard isFile, let name, !name.isEmpty, !name.contains("/"),
              let digest = attachmentId?.wholeMatch(of: #/sha256:([0-9a-f]{64})/#)?.output.1 else { return nil }
        return "\(EnginePaths.home)/.dsh/attachments/v1/files/\(digest.prefix(2))/\(digest)/\(name)"
    }
}

enum TimelineItem: Identifiable, Hashable {
    case user(seq: Int, text: String, attachments: [Attachment], requestId: String?)
    case assistant(turn: Int, blocks: [AssistantBlock], startedAt: Date?, endedAt: Date?)
    case notice(seq: Int, text: String, isError: Bool)
    /// The turn stopped at the output token limit; its text stays, the user can ask to go on.
    case maxTokens(seq: Int)
    /// The turn had no working credential: what to do about it, in place of the engine's error.
    /// `reason` is the provider's refusal of a key it was given, in its own words.
    case credential(seq: Int, problem: TurnFailure.CredentialProblem, reason: String?)
    /// The turn ran out of balance; `text` is how the failure reads.
    case quota(seq: Int, text: String)
    /// Fish Pocket wants a phone number on the account before this turn can run.
    case phoneRequired(seq: Int)
    case questionReply(QuestionReply)
    case trigger(TurnTrigger)
    case command(CommandRun)
    case compaction(CompactionCard)
    case retry(RetryState)
    /// The user's message the Fish Pocket service refused under its content safety review: neither
    /// it nor the refusal is shown, only that it was hidden.
    case moderated(seq: Int)

    var id: String {
        switch self {
        case .user(let seq, _, _, _): return "u\(seq)"
        // A turn interrupted by a retry or a steering message continues in a second item.
        case .assistant(let turn, _, let started, _): return "a\(turn)-\(started?.timeIntervalSince1970 ?? 0)"
        case .notice(let seq, _, _): return "n\(seq)"
        case .maxTokens(let seq): return "m\(seq)"
        case .credential(let seq, _, _): return "k\(seq)"
        case .quota(let seq, _): return "b\(seq)"
        case .phoneRequired(let seq): return "p\(seq)"
        case .questionReply(let reply): return "q\(reply.seq)"
        case .trigger(let trigger): return "t\(trigger.seq)"
        case .command(let command): return "c\(command.id)"
        case .compaction(let card): return "k\(card.seq)"
        case .retry(let retry): return "r\(retry.id)"
        case .moderated(let seq): return "u\(seq)"
        }
    }
}

/// The answer to a question that had already continued (C-118): a `user/message` whose text
/// is `{kind:"answer_to_pending_question", questions, answers}`.
struct QuestionReply: Hashable {
    struct Entry: Hashable {
        var header: String?
        var question: String
        var detail: String?
        var options: [String]
        var values: [String]
    }
    let seq: Int
    let time: Date
    let entries: [Entry]
    /// The message text, shown when it is not the expected JSON.
    let raw: String

    init(seq: Int, time: Date, text: String) {
        self.seq = seq
        self.time = time
        raw = text
        let value = (try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))) ?? .null
        let answers = value["answers"].array
        if value["kind"].string == "answer_to_pending_view" {
            entries = Self.viewEntries(views: value["views"].array, answers: answers)
            return
        }
        entries = value["questions"].array.map { question in
            let answer = answers.first { $0["id"].string == question["id"].string } ?? .null
            let custom = answer["custom"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Entry(
                header: question["header"].string,
                question: question["question"].string ?? "",
                detail: question["detail"].string,
                options: question["options"].array.map { option in
                    [option["label"].string, option["description"].string].compactMap { $0 }.joined(separator: " — ")
                },
                values: answer["selected"].array.compactMap(\.string) + (custom.isEmpty ? [] : [custom])
            )
        }
    }

    /// A Bot's card answered (ds-bot's `show_view`): what was chosen or filled in, under the card's title.
    private static func viewEntries(views: [JSON], answers: [JSON]) -> [Entry] {
        func find(_ id: String, in node: JSON) -> JSON? {
            if node["id"].string == id { return node }
            for child in node["children"].array { if let hit = find(id, in: child) { return hit } }
            return nil
        }
        return answers.map { answer in
            let view = views.first { $0["id"] == answer["id"] } ?? views.first ?? .null
            let part = answer["action"].string.flatMap { find($0, in: view["view"]) } ?? .null
            let values = answer["values"]
            var shown: [String] = values["selected"].array.compactMap(\.string)
            if let confirmed = values["confirmed"].bool {
                shown.append(confirmed ? part["confirmLabel"].string ?? String(localized: "确认") : part["cancelLabel"].string ?? String(localized: "取消"))
            }
            if values["canceled"].bool == true { shown.append(part["cancelLabel"].string ?? String(localized: "取消")) }
            let fields = values["fields"].object
            for field in part["fields"].array {
                guard let id = field["id"].string, let text = fields[id]?.string else { continue }
                shown.append("\(field["label"].string ?? id)：\(text)")
            }
            if shown.isEmpty, part["type"].string == "submit" { shown.append(part["label"].string ?? String(localized: "提交")) }
            let title = view["title"].string ?? ""
            return Entry(header: nil, question: title.isEmpty ? String(localized: "表单") : title, detail: nil, options: [], values: shown)
        }
    }

    var summary: String {
        let values = entries.flatMap(\.values)
        return values.isEmpty ? String(localized: "已跳过") : values.joined(separator: ", ")
    }

    var copyText: String {
        guard !entries.isEmpty else { return raw }
        return entries.map { entry in
            let title = [entry.header, entry.question].compactMap { $0 }.joined(separator: " — ")
            let answer = entry.values.isEmpty ? String(localized: "已跳过") : entry.values.joined(separator: ", ")
            return title + "\n" + String(localized: "回答：") + answer
        }.joined(separator: "\n\n")
    }
}

/// A message from something other than the user that started a turn (C-52).
struct TurnTrigger: Hashable {
    let seq: Int
    let time: Date
    let title: String
    let symbol: String
    let body: String
    /// ds-bot's handoff package that opens a new part of a Bot's chat (`source.handoff`).
    var handoff = false
    /// The Bot that sent it (ds-bot's `source.senderSessionId`), when another Bot did.
    var senderId: String?
    var senderName: String?
    /// A Bot's post into a group chat (`source.role == "post"`): a message of the group, drawn as one.
    var post = false
    /// A post the round it landed in already shows, or one that only marks an event of that round.
    var postShown = false
    /// A post past what a message holds came as a file with only its start: the file, and the whole length.
    var file: JSON?
    var length: Int?
    /// 继续生成 left this: an empty message with nothing to open, drawn as one quiet line.
    var receipt = false

    init(seq: Int, time: Date, source: JSON, body: String, content: JSON = .null) {
        self.seq = seq
        self.time = time
        self.body = body
        handoff = source["kind"].string == "bot" && source["handoff"].bool == true
        if source["kind"].string == "bot" {
            senderId = source["senderSessionId"].string
            senderName = source["senderName"].string
            post = source["role"].string == "post"
            postShown = !source["logged"].isNull || !source["failed"].isNull || source["resumed"].bool == true || source["stopped"].bool == true || source["done"].bool == true
            if let length = source["length"].int {
                self.length = length
                file = content.array.first { $0["type"].string == "file" }?["attachment"]
            }
        }
        switch source["kind"].string {
        case "retry" where body.isEmpty && content.array.isEmpty:
            title = String(localized: "已请求继续生成"); symbol = "arrow.clockwise"
            receipt = true
        case "goal": title = String(localized: "继续执行目标"); symbol = "flag"
        case "agent-message": title = String(localized: "收到任务消息"); symbol = "person"
        case "team-message": title = String(localized: "收到团队消息"); symbol = "person.2"
        case "subagent-settled":
            // How the child's turn ended (`stopReason`); a Host before 0.2.2-rc.3 does not say.
            switch source["stopReason"].string {
            case nil, "": title = String(localized: "子任务状态更新")
            case "completed": title = String(localized: "子智能体已完成任务")
            case "aborted": title = String(localized: "子智能体任务已停止")
            case "error": title = String(localized: "子智能体执行失败")
            case "max-tokens": title = String(localized: "子智能体已达 token 上限")
            case "refusal": title = String(localized: "子智能体拒绝执行")
            default: title = String(localized: "子智能体异常结束")
            }
            symbol = "person.2.circle"
        case "webhook" where source["provider"].string == "github": title = String(localized: "收到 GitHub 事件"); symbol = "chevron.left.forwardslash.chevron.right"
        case "webhook": title = String(localized: "收到外部事件"); symbol = "link"
        case "schedule": title = String(localized: "自动化任务"); symbol = "clock"
        case "tool-jobs": title = String(localized: "后台任务状态更新"); symbol = "gearshape.2"
        case "cordis-host-runner": title = String(localized: "插件状态更新"); symbol = "puzzlepiece.extension"
        // ds-bot's Bot team: another Bot's request or reply, the start of work, a handoff.
        case "bot":
            let name = source["senderName"].string.flatMap { $0 == "You" ? nil : $0 } ?? String(localized: "其他 Bot")
            switch source["role"].string {
            case "kickoff": title = String(localized: "开始工作"); symbol = "sparkles"
            case "request": title = String(localized: "\(name)交来一件事"); symbol = "arrow.down.message"
            case "reply": title = String(localized: "\(name)回复了"); symbol = "arrowshape.turn.up.left"
            case "report": title = String(localized: "\(name)汇报了进展"); symbol = "text.bubble"
            case "stopped": title = String(localized: "\(name)的工作已停止"); symbol = "stop.circle"
            // What came of a card the Bot put up, told to it (ds-bot's secrets, connectors and mail).
            case "secret": title = String(localized: "密钥卡片有了结果"); symbol = "key"
            case "connector": title = String(localized: "连接服务的请求有了结果"); symbol = "point.3.connected.trianglepath.dotted"
            case "mail": title = String(localized: "邮件有了结果"); symbol = "envelope"
            case "update": title = String(localized: "资料改过了"); symbol = "pencil.line"
            case "resume": title = String(localized: "重启后接着做"); symbol = "arrow.clockwise"
            case "continue": title = String(localized: "修好后继续"); symbol = "arrow.clockwise"
            // A group goal's own steps (ds-bot's goals.js): drafted, resumed, or checked on.
            case "goal":
                switch source["goal"].string {
                case "draft": title = String(localized: "设定了群目标")
                case "resume": title = String(localized: "群目标继续推进")
                default: title = String(localized: "检查群目标的进度")
                }
                symbol = "flag"
            default: title = source["handoff"].bool == true ? String(localized: "接着上一段对话继续") : String(localized: "收到团队消息"); symbol = "person.2"
            }
        default: title = String(localized: "收到执行请求"); symbol = "bell"
        }
    }

    /// Kinds that are notifications rather than harness context, for a claim whose ids fall before the window.
    static let wakingKinds: Set<String> = ["retry", "goal", "agent-message", "team-message", "subagent-settled", "webhook", "schedule", "tool-jobs", "cordis-host-runner"]
}

/// A slash command in the conversation (C-48).
struct CommandRun: Hashable {
    let id: String
    var name: String
    var done = false
    var failed = false
    var text: String?

    /// The one line: 「执行中…」, the outcome's text, or how it ended.
    var summary: String {
        guard done else { return name == "compact" ? String(localized: "正在压缩…") : String(localized: "执行中…") }
        if let text, !text.isEmpty { return text.components(separatedBy: "\n").first ?? text }
        return failed ? String(localized: "指令失败") : String(localized: "已完成")
    }
}

/// 「上下文已压缩」 (C-50).
struct CompactionCard: Hashable {
    let seq: Int
    var items: Int?
    var tokens: Int?
    var summary: String?
    /// `/compact`'s own outcome text, when the summary has none.
    var outcome: String?
}

/// One chain of model request retries, showing its latest attempt (C-44).
struct RetryState: Hashable {
    enum Phase: Hashable { case scheduled, started, cancelled }
    let id: String
    var retry: Int
    var maximum: Int?
    var delayMs: Int
    var failure: String
    var scheduledAt: Date
    var phase = Phase.scheduled
    var turn: Int?

    static func failureText(_ failure: JSON) -> String {
        switch failure["code"].string {
        case "AUTH": return String(localized: "API 密钥无效")
        case "QUOTA", "ACCOUNT_QUOTA": return String(localized: "当前请求的额度已用尽")
        default: return failure["message"].string ?? ""
        }
    }
}

/// One line of the `turnOutline` projection, for 跳转到轮次 (C-14).
struct TurnOutline: Identifiable, Hashable {
    let turn: Int
    /// The turn's `turn/start`: paging back through it loads the whole turn.
    let seq: Int
    let prompt: String
    let response: String
    var id: Int { turn }

    init?(_ json: JSON) {
        guard let turn = json["turn"].int, let seq = json["seq"].int else { return nil }
        self.turn = turn
        self.seq = seq
        prompt = json["prompt"].string ?? ""
        response = json["response"].string ?? ""
    }
}

/// Exact token accounting of a closed turn (C-41).
struct TurnUsage: Hashable {
    var uncachedInput = 0
    var output = 0
    var total = 0
    var cacheRead: Int? = 0
    var cacheWrite: Int? = 0
    var reasoning: Int? = 0
    var routes: [String] = []

    mutating func add(_ usage: JSON, route: String?) {
        let input = usage["inputTokens"].int ?? 0
        let out = usage["outputTokens"].int ?? 0
        let read = usage["cacheReadTokens"].int
        let write = usage["cacheWriteTokens"].int
        uncachedInput += input
        output += out
        total += usage["totalTokens"].int ?? input + out + (read ?? 0) + (write ?? 0)
        cacheRead = read.flatMap { value in cacheRead.map { $0 + value } }
        cacheWrite = write.flatMap { value in cacheWrite.map { $0 + value } }
        reasoning = usage["reasoningTokens"].int.flatMap { value in reasoning.map { $0 + value } }
        if let route, !routes.contains(route) { routes.append(route) }
    }
}

struct Deliverable: Hashable {
    var path: String
    var description: String?
}

/// What the end of a turn shows besides its blocks.
struct TurnInfo: Hashable {
    var startedAt: Date?
    var closedKind: String?
    /// The last assistant message with text: what is copied and rated (C-35, C-129).
    var closingTime: Date?
    var closingText = ""
    var usage: TurnUsage?
    var usageBroken = false
    var deliverables: [Deliverable] = []
    /// The user steered during this turn, so its work stays open (C-32).
    var steered = false
    /// The user's own message is part of this turn: it is an answer they wait on.
    var userAsked = false
    /// The model said something, called a tool or made a picture in this turn, or the Fish Pocket
    /// service refused it (its own line says so): anything but only thinking.
    var answered = false
    /// The turn ended as asked, on the user's message, with no words and nothing done: the model
    /// only thought. A Bot says nothing then (ds-bot hides only the silent turns Bots start), so
    /// the timeline says it (`TimelineBuilder.applyTurnEnd`).
    var silent = false
    /// DS Bot stopped the turn for a message the user sent meanwhile and answers both in the next
    /// (its `ds-bot/steer` cut): what it had not said yet is not a reply of its own.
    var mergedOnward = false
    /// Paths written or edited, by the name a closing message may use for them (C-24).
    var producedPaths: [String] = []
}

/// A question the agent is waiting on (ask_user_question, plan review…).
struct PendingQuestion: Identifiable, Hashable {
    struct Question: Hashable {
        var id: String
        var question: String
        var detail: String?
        var header: String?
        var options: [(label: String, description: String?)]
        var multiSelect: Bool
        var isPlanReview: Bool
        var approveLabel: String?

        init(_ json: JSON) {
            id = json["id"].string ?? ""
            question = json["question"].string ?? ""
            detail = json["detail"].string
            header = json["header"].string
            options = json["options"].array.map { ($0["label"].string ?? "", $0["description"].string) }
            multiSelect = json["multiSelect"].bool ?? json["multi_select"].bool ?? false
            isPlanReview = json["intent"]["kind"].string == "plan-review"
            approveLabel = json["intent"]["approve"].string
        }

        static func == (lhs: Question, rhs: Question) -> Bool { lhs.id == rhs.id && lhs.question == rhs.question }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }
    /// The tool call, or the waterfall event for a request that names no call (plan review).
    let id: String
    var callId: String?
    /// The held waterfall that answers it; nil once it has continued (answered over RPC).
    var eventId: String?
    /// Answers may be read by the model only for this long; see `QuestionWait`.
    var timed = false
    var questions: [Question]

    init(_ request: QuestionRequest) {
        id = request.callId ?? request.eventId
        callId = request.callId
        eventId = request.eventId
        timed = request.timed
        questions = request.questions
    }

    /// A row of the `userQuestions` projection: it continued without an answer.
    init(continued row: JSON) {
        let call = row["callId"].string ?? ""
        id = call
        callId = call
        questions = row["questions"].array.map(Question.init)
    }

    /// C-119: one single-choice question with the plan as `detail` and an approve option.
    var planReview: PlanReview? {
        guard questions.count == 1, let question = questions.first, question.isPlanReview,
              let plan = question.detail, !question.multiSelect, question.options.count <= 2,
              let approve = question.options.first(where: { $0.label == question.approveLabel }) else { return nil }
        return PlanReview(questionId: question.id, plan: plan, approveLabel: approve.label, approveDescription: approve.description)
    }
}

struct PlanReview {
    var questionId: String
    var plan: String
    var approveLabel: String
    var approveDescription: String?
}

/// The `$events` request behind a question that is still open.
struct QuestionRequest: Hashable {
    let eventId: String
    let callId: String?
    let timed: Bool
    let questions: [PendingQuestion.Question]

    init(eventId: String, request: JSON) {
        self.eventId = eventId
        callId = request["wait"]["callId"].string
        timed = request["wait"]["timed"].bool ?? false
        questions = request["questions"].array.map(PendingQuestion.Question.init)
    }
}

/// How a timed question stands. While the client holds `userQuestions/attachWait` the
/// host runs no timer: the countdown is ours, and at zero we reject with `ASK_TIMED_OUT`.
/// Nothing here goes on the wire except that rejection. 「慢慢回答」 and a first edit simply
/// stop the countdown for good, and the held claim keeps the host waiting.
enum QuestionWait: Equatable {
    case counting(deadline: Date)
    /// The answer field has focus: the countdown is frozen with this much left.
    case focused(remaining: TimeInterval)
    case editing
    /// 「慢慢回答」.
    case held
}

/// The user's unfinished answers to a question; kept on the model so they survive
/// swiping the sheet away.
struct QuestionDraft: Hashable {
    var index = 0
    var answers: [String: Answer] = [:]

    struct Answer: Hashable {
        var selected: Set<String> = []
        var custom = ""
        var skipped = false
    }
}

/// A tool call waiting for the user's permission (`approval/request`).
struct PendingApproval: Identifiable, Hashable {
    let id: String // eventId
    var toolName: String
    var callId: String?
    var reason: String?
}

struct ModelChoice: Hashable, Identifiable {
    var provider: String
    var model: String
    var name: String
    var reasoningEfforts: [(id: String, name: String)]
    var defaultEffort: String?
    /// The short label the provider's listing gives the model (DeepSeek's 「1214」), if any.
    var badge: ModelBadge? = nil
    var id: String { "\(provider)/\(model)" }
    /// The level a turn runs at when none is picked (`ThinkingLevel.implicit`).
    var implicitEffort: String? { ThinkingLevel.implicit(defaultEffort: defaultEffort, ids: reasoningEfforts.map(\.id)) }

    static func == (lhs: ModelChoice, rhs: ModelChoice) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A catalog entry's `badge`: `{text, tone}`, the text a literal or `{en, zh, …}`.
/// The provider writes it (DeepSeek in its `/models` listing, Fish Pocket in `/v1/models`).
struct ModelBadge: Hashable {
    /// `neutral`, `info`, `success` or `warning`.
    var tone: String
    var text: String

    init?(_ value: JSON) {
        guard let text = schemaText(value["text"]) else { return nil }
        self.text = text
        tone = value["tone"].string ?? "neutral"
    }
}

struct TodoItem: Hashable {
    var content: String
    var status: String
}

/// One agent inbox, replayed from `agent/inbox/spliced`: a claim removes messages and enters
/// them into the agent, other splices edit the list. Says who the last claim took (C-52).
private struct InboxState {
    private var pending: [(id: String, human: Bool)] = []
    private(set) var claimed: Set<String> = []
    private(set) var claimSeq = -1
    private(set) var claimedHuman = false
    /// A claim of messages from before the loaded window: their ids are unknown.
    private(set) var claimUnknown = false

    mutating func apply(_ splice: JSON, seq: Int) {
        let start = splice["start"].int ?? 0
        let removed = splice["removedCount"].int ?? 0
        let inserted = splice["inserted"].array.compactMap { item in
            item["id"].string.map { (id: $0, human: item["source"]["kind"].string == "user") }
        }
        let at = min(start, pending.count)
        let end = min(at + removed, pending.count)
        let taken = Array(pending[at..<end])
        pending.replaceSubrange(at..<end, with: inserted)
        if removed > 0, splice["outcome"].string != "canceled" {
            claimed = Set(taken.map(\.id))
            claimSeq = seq
            claimedHuman = taken.contains(where: \.human)
            claimUnknown = taken.count < removed
        } else {
            claimed.subtract(inserted.map(\.id))
        }
    }
}

/// Folds durable events into timeline items one at a time, so a new event costs
/// one step instead of re-walking (and re-decoding) the whole history.
struct TimelineBuilder {
    private(set) var items: [TimelineItem] = []
    /// Set before folding when the turn's start may lie before the loaded window; `turn/end` clears it.
    var running = false
    private(set) var title: String?
    /// Seq of each turn's `turn/end`: the inclusive boundary for forking after that turn.
    private(set) var turnEndSeq: [Int: Int] = [:]
    private(set) var turnInfo: [Int: TurnInfo] = [:]
    /// When the open turn started, for the running timer.
    var runningSince: Date? { running ? currentTurn.flatMap { turnInfo[$0]?.startedAt } : nil }
    /// Older pages exist, so a `todo_write` without a recorded list has an unknown baseline.
    var historyComplete = true
    private var toolIndex: [String: (item: Int, block: Int)] = [:]
    /// Native outcomes whose call is not in the loaded window yet, by call id.
    private var pendingDevice: [String: [DeviceOutcome]] = [:]
    /// The places and positions cards have shown so far, oldest first, to name a later route's ends.
    private var namedPoints: [NamedPoint] = []
    private var currentTurn: Int?
    private var turnStartSeq: Int?
    /// Last recorded `todo/write` list.
    private var lastTodos: [TodoItem]?
    /// Summaries by compaction, until its end adds the card.
    private var compactions: [String: (items: Int?, tokens: Int?, summary: String?)] = [:]
    /// What the user sent in the turns the Fish Pocket service refused: sent again, it stays hidden
    /// too (the service then only takes it out for the model, it does not refuse a second time).
    private var moderatedTexts: Set<String> = []
    /// `/compact` runs replaced by their compaction card; their `command/done` adds nothing.
    private var replacedCommands: Set<String> = []
    /// `/permission` runs, which have no line of their own: the mode shows in the composer, and the
    /// web leaves them out too. Only a failure is told, by its `command/done`.
    private var quietCommands: Set<String> = []
    private var commandOutcomes: [String: String] = [:]
    private var nextTurnInbox = InboxState()
    private var nextStepInbox = InboxState()
    private var currentStep: Int?

    /// Apply one event; returns whether `items` changed.
    @discardableResult
    mutating func apply(_ event: JSON) -> Bool {
        let data = event["data"]
        let seq = event["seq"].int ?? 0
        let time = Date(timeIntervalSince1970: (event["time"].double ?? 0) / 1000)
        switch event["type"].string {
        case "user/message":
            return applyUserMessage(data, seq: seq, time: time, surfaceOp: event["surfaceOp"])
        case "agent/inbox/spliced":
            switch data["target"].string {
            case "next-turn": nextTurnInbox.apply(data, seq: seq)
            case "next-step": nextStepInbox.apply(data, seq: seq)
            default: break
            }
            return false
        case "step/start":
            currentStep = data["step"].int
            return false
        case "turn/start":
            let turn = data["turn"].int ?? currentTurn.map { $0 + 1 } ?? 0
            currentTurn = turn
            running = true
            turnInfo[turn, default: TurnInfo()].startedAt = time
            turnStartSeq = seq
            currentStep = nil
            return false
        case "turn/end":
            return applyTurnEnd(data, seq: seq, time: time)
        case "assistant/message":
            return applyAssistantMessage(data, seq: seq, time: time)
        case "assistant/attempt":
            // An attempt that never became a message has usage this fold does not add up.
            if let turn = data["turn"].int { turnInfo[turn, default: TurnInfo()].usageBroken = true }
            return false
        case "tool/result":
            // Pruning rewrites old results for the model under the same call id; the card keeps the original.
            if !event["surfaceOp"].isNull, event["surfaceOp"].string != "append" { return false }
            return applyToolResult(data)
        case "tool/ptc-dispatch-start":
            return applyPtcDispatchStart(data)
        case "tool/ptc-dispatch":
            return applyPtcDispatch(data)
        case "todo/write":
            lastTodos = data["todos"].array.map { TodoItem(content: $0["content"].string ?? "", status: $0["status"].string ?? "pending") }
            return false
        case "deliverables/presented":
            let turn = data["turn"].int ?? currentTurn ?? 0
            var info = turnInfo[turn] ?? TurnInfo()
            for file in data["files"].array {
                guard let path = file["path"].string else { continue }
                info.deliverables.removeAll { $0.path == path }
                info.deliverables.append(Deliverable(path: path, description: file["description"].string))
            }
            turnInfo[turn] = info
            return true
        case "compaction/summary":
            let id = data["compactionId"].string ?? ""
            let text = data["summary"].array.compactMap { $0["type"].string == "text" ? $0["text"].string : nil }.joined()
            compactions[id] = (data["shadowedSeqs"].isNull ? nil : data["shadowedSeqs"].array.count, data["shadowedTokenCount"].int, text.isEmpty ? nil : text)
            return false
        case "compaction/end":
            guard data["error"].isNull else { return false }
            let summary = compactions.removeValue(forKey: data["compactionId"].string ?? "")
            var card = CompactionCard(seq: seq, items: summary?.items, tokens: summary?.tokens, summary: summary?.summary)
            if let command = data["sourceCommandId"].string {
                replacedCommands.insert(command)
                card.outcome = commandOutcomes[command]
                // The card takes the place of `/compact`'s running line.
                if let index = items.lastIndex(where: { if case .command(let run) = $0 { return run.id == command }; return false }) {
                    items[index] = .compaction(card)
                    return true
                }
            }
            items.append(.compaction(card))
            return true
        case "llm/retry":
            return applyRetry(data, time: time)
        case "llm/retry-started":
            return updateRetry(data["retryId"].string) { $0.phase = .started }
        case "step/end":
            return settleRetries(turn: data["turn"].int)
        case "command/run":
            let id = data["commandId"].string ?? "\(seq)"
            if data["name"].string == "permission" {
                quietCommands.insert(id)
                return false
            }
            items.append(.command(CommandRun(id: id, name: data["name"].string ?? String(localized: "指令"))))
            return true
        case "command/done":
            return applyCommandDone(data, seq: seq)
        case "session/title":
            title = data["title"].string ?? title
            return false
        case DeviceOutcome.record:
            return applyDeviceOutcome(data)
        default:
            return false
        }
    }

    private mutating func applyUserMessage(_ data: JSON, seq: Int, time: Date, surfaceOp: JSON) -> Bool {
        let content = data["content"].array
        let text = content.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }.joined(separator: "\n")
        let source = data["source"]
        let kind = source["kind"].string
        let id = data["id"].string
        if kind == "compact-checkpoint" { return false }
        // What woke the model on a quiet call (`ios-call`): its question is the turn, not this.
        if kind == "voice-call-idle" { return false }
        // Replacements rewrite earlier history for the model; they are not new input.
        if !surfaceOp.isNull, surfaceOp.string != "append" { return false }
        if kind == "user-question-reply" {
            items.append(.questionReply(QuestionReply(seq: seq, time: time, text: text)))
            return true
        }
        // Only what the user typed is a user turn: harness injections (time context,
        // reminders) have other source kinds and stay hidden, except what woke this turn.
        if let kind, kind != "user" {
            let claimed = id.map { nextTurnInbox.claimed.contains($0) } ?? false
            guard claimed || idleSteer(id) || (nextTurnInbox.claimUnknown && TurnTrigger.wakingKinds.contains(kind)) else { return false }
            items.append(.trigger(TurnTrigger(seq: seq, time: time, source: source, body: text, content: data["content"])))
            return true
        }
        // Taken from the next-step inbox: it joined a running turn.
        if let turn = currentTurn, let id, nextStepInbox.claimed.contains(id) { turnInfo[turn, default: TurnInfo()].steered = true }
        if running, let turn = currentTurn { turnInfo[turn, default: TurnInfo()].userAsked = true }
        if !text.isEmpty, moderatedTexts.contains(text) {
            items.append(.moderated(seq: seq))
            return true
        }
        let attachments = content.filter { $0["type"].string != "text" }.map(Attachment.init(block:))
        items.append(.user(seq: seq, text: text, attachments: attachments, requestId: source["rpcId"].string))
        return true
    }

    /// A notification that reached an idle session through the next-step inbox wakes its turn too.
    private func idleSteer(_ id: String?) -> Bool {
        guard let id, currentStep == 1, let turnStartSeq else { return false }
        return nextStepInbox.claimSeq > turnStartSeq && nextTurnInbox.claimSeq < turnStartSeq
            && !nextStepInbox.claimedHuman && nextStepInbox.claimed.contains(id)
    }

    private mutating func applyTurnEnd(_ data: JSON, seq: Int, time: Date) -> Bool {
        running = false
        let turn = data["turn"].int ?? currentTurn ?? 0
        turnEndSeq[turn] = seq
        var changed = settleRetries(turn: turn)
        turnInfo[turn, default: TurnInfo()].closedKind = data["reason"]["kind"].string ?? "completed"
        // The last item of the turn closes it, even when a retry or notice came after it.
        if let index = items.lastIndex(where: { if case .assistant(let t, _, _, _) = $0 { return t == turn }; return false }),
           case .assistant(let t, var blocks, let started, _) = items[index] {
            // A call with no result when its turn closed never finished; the web closes it the same way.
            for (position, block) in blocks.enumerated() {
                if case .tool(var call) = block, !call.finished {
                    call.result = ""
                    call.isError = true
                    call.errorCode = "interrupted"
                    call.errorName = "Interrupted"
                    interruptSubcalls(&call)
                    blocks[position] = .tool(call)
                }
            }
            items[index] = .assistant(turn: t, blocks: blocks, startedAt: started, endedAt: time)
            changed = true
        }
        if let failure = TurnFailure(reason: data["reason"]) {
            if let problem = failure.credentialProblem {
                let reason = failure.code == "AUTH" ? failure.providerMessage : ""
                items.append(.credential(seq: seq, problem: problem, reason: reason.isEmpty ? nil : reason))
            } else if failure.isQuota {
                items.append(.quota(seq: seq, text: failure.message))
            } else if failure.isPhoneRequired {
                items.append(.phoneRequired(seq: seq))
            } else {
                items.append(.notice(seq: seq, text: failure.message, isError: true))
            }
            changed = true
        } else if data["reason"]["kind"].string == "max-tokens" {
            items.append(.maxTokens(seq: seq))
            changed = true
        } else if data["reason"]["kind"].string == "aborted" || data["reason"].string == "cancelled" || data["outcome"].string == "cancelled" {
            let cause = data["reason"]["reason"]
            let merged = cause["kind"].string == "hook" && cause["reason"].string == "ds-bot/steer"
            turnInfo[turn, default: TurnInfo()].mergedOnward = merged
            items.append(.notice(seq: seq, text: merged ? String(localized: "已并进下一条回复") : String(localized: "已中断"), isError: false))
            changed = true
        } else if data["reason"]["kind"].string ?? "completed" == "completed", let info = turnInfo[turn], info.userAsked, !info.answered {
            turnInfo[turn]?.silent = true
            items.append(.notice(seq: seq, text: String(localized: "这一轮没有回复，可以再发一次"), isError: false))
            changed = true
        }
        return changed
    }

    private mutating func applyAssistantMessage(_ data: JSON, seq: Int, time: Date) -> Bool {
        let turn = data["turn"].int ?? currentTurn ?? 0
        if FishPocketModeration.refused(data["message"]) {
            turnInfo[turn, default: TurnInfo()].answered = true
            return hideRefusedTurn()
        }
        var blocks: [AssistantBlock] = []
        var texts: [String] = []
        for (index, part) in data["message"]["content"].array.enumerated() {
            let id = "\(seq)-\(index)"
            switch part["type"].string {
            case "reasoning":
                if let text = part["text"].string, !text.isEmpty {
                    let stepId = AssistantBlock.reasoningId(turn: data["turn"].int, step: data["step"].int, index: index)
                    blocks.append(.reasoning(id: stepId ?? id, text: text))
                }
            case "text":
                if let text = part["text"].string, !text.isEmpty {
                    blocks.append(.text(id: id, text: text))
                    texts.append(text)
                }
            case "image":
                blocks.append(.image(id: id, attachment: Attachment(block: part)))
            case "tool-call":
                let raw = part["arguments"].string ?? ""
                let args = (try? JSONDecoder().decode(JSON.self, from: Data(raw.utf8))) ?? part["arguments"]
                var call = ToolCall(id: part["id"].string ?? id, name: part["name"].string ?? "tool", arguments: args, rawArguments: raw)
                if call.displayName == "todo_write" {
                    call.previousTodos = lastTodos
                    call.historyComplete = historyComplete
                }
                if let outcomes = pendingDevice.removeValue(forKey: call.id) { call.device = outcomes }
                blocks.append(.tool(call))
            default:
                break
            }
        }
        var info = turnInfo[turn] ?? TurnInfo()
        let closing = texts.joined()
        if !closing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            info.closingTime = time
            info.closingText = closing
            info.answered = true
        }
        if blocks.contains(where: { if case .reasoning = $0 { false } else if case .text = $0 { false } else { true } }) { info.answered = true }
        let exact = !data["usage"]["totalTokens"].isNull || (!data["usage"]["cacheReadTokens"].isNull && !data["usage"]["cacheWriteTokens"].isNull)
        // Without the turn's start or an exact count the sum would be a guess; the capsule hides.
        if info.startedAt == nil || !exact { info.usageBroken = true }
        if !data["usage"].isNull {
            var usage = info.usage ?? TurnUsage()
            let source = data["message"]["source"]
            usage.add(data["usage"], route: source["provider"].string.flatMap { provider in source["model"].string.map { "\(provider) / \($0)" } })
            info.usage = usage
        } else {
            info.usageBroken = true
        }
        turnInfo[turn] = info
        let offset: Int
        if case .assistant(let t, var existing, let started, _) = items.last, t == turn {
            offset = existing.count
            existing.append(contentsOf: blocks)
            items[items.count - 1] = .assistant(turn: t, blocks: existing, startedAt: started, endedAt: nil)
        } else {
            offset = 0
            items.append(.assistant(turn: turn, blocks: blocks, startedAt: time, endedAt: nil))
        }
        for (index, block) in blocks.enumerated() {
            if case .tool(let call) = block { toolIndex[call.id] = (items.count - 1, offset + index) }
        }
        return true
    }

    /// The Fish Pocket service refused this turn: the user's messages that started it are hidden, and
    /// the refusal itself is not shown (the hidden line says it all).
    private mutating func hideRefusedTurn() -> Bool {
        var index = items.count - 1
        var changed = false
        while index >= 0 {
            switch items[index] {
            case .user(let seq, let text, _, _):
                if !text.isEmpty { moderatedTexts.insert(text) }
                items[index] = .moderated(seq: seq)
                changed = true
            case .moderated:
                break
            default:
                return changed
            }
            index -= 1
        }
        return changed
    }

    private mutating func applyToolResult(_ data: JSON) -> Bool {
        let message = data["message"]
        guard let callId = message["toolCallId"].string ?? message["source"]["callId"].string ?? data["callId"].string,
              let location = toolIndex[callId],
              case .assistant(let t, var blocks, let started, let ended) = items[location.item],
              case .tool(var call) = blocks[location.block] else { return false }
        let content = message["content"].array
        call.result = content.compactMap { $0["type"].string == "text" ? $0["text"].string : nil }.joined(separator: "\n")
        call.resultImages = content.filter { $0["type"].string == "image" }.map(Attachment.init(block:))
        call.isError = message["isError"].bool ?? data["isError"].bool ?? false
        call.errorCode = data["error"]["code"].string
        call.errorName = data["error"]["name"].string
        call.errorReason = data["error"]["reason"].string
        call.meta = data["meta"]
        // The program is over; anything it started that never reported did not finish.
        if call.displayName == "run_code" { interruptSubcalls(&call) }
        blocks[location.block] = .tool(call)
        items[location.item] = .assistant(turn: t, blocks: blocks, startedAt: started, endedAt: ended)
        // What a closing message may refer to by name (C-24).
        if !call.isError, ["write", "edit", "str_replace_editor"].contains(call.displayName),
           let path = call.arguments["file_path"].string ?? call.arguments["path"].string {
            var info = turnInfo[t] ?? TurnInfo()
            if !info.producedPaths.contains(path) { info.producedPaths.append(path) }
            turnInfo[t] = info
        }
        return true
    }

    /// A native command's outcome, onto the call that ran it.
    private mutating func applyDeviceOutcome(_ data: JSON) -> Bool {
        guard let callId = data["callId"].string, var outcome = DeviceOutcome(data) else { return false }
        outcome = outcome.namingRouteEnds(after: namedPoints)
        namedPoints += NamedPoint.points(in: outcome.card)
        guard let location = toolIndex[callId],
              case .assistant(let t, var blocks, let started, let ended) = items[location.item],
              case .tool(var call) = blocks[location.block] else {
            pendingDevice[callId, default: []].append(outcome)
            return false
        }
        call.device.append(outcome)
        blocks[location.block] = .tool(call)
        items[location.item] = .assistant(turn: t, blocks: blocks, startedAt: started, endedAt: ended)
        return true
    }

    /// A PTC subcall starts: put it under its root `run_code` call until its result arrives.
    private mutating func applyPtcDispatchStart(_ data: JSON) -> Bool {
        guard let root = data["rootCallId"].string,
              let id = data["subCallId"].string,
              let location = toolIndex[root],
              case .assistant(let turn, var blocks, let started, let ended) = items[location.item],
              case .tool(var call) = blocks[location.block] else { return false }
        let name = data["name"].string ?? "tool"
        let sub = ToolCall(id: id, name: name, arguments: dispatchedArguments(data["arguments"]), rawArguments: "")
        if !updateSubcall(id, in: &call, { _ in }) {
            let parent = data["parentCallId"].string ?? root
            if !attach(sub, to: parent, in: &call) { call.subCalls.append(sub) }
        }
        blocks[location.block] = .tool(call)
        items[location.item] = .assistant(turn: turn, blocks: blocks, startedAt: started, endedAt: ended)
        return true
    }

    /// A PTC subcall settles: its content, error and `meta` are all a card may use (C-59/C-60).
    private mutating func applyPtcDispatch(_ data: JSON) -> Bool {
        guard let root = data["rootCallId"].string,
              let id = data["subCallId"].string,
              let location = toolIndex[root],
              case .assistant(let turn, var blocks, let started, let ended) = items[location.item],
              case .tool(var call) = blocks[location.block] else { return false }
        let content = data["content"].array
        let text = content.compactMap { $0["type"].string == "text" ? $0["text"].string : nil }.joined(separator: "\n")
        let images = content.filter { $0["type"].string == "image" }.map(Attachment.init(block:))
        let error = data["error"]
        let update: (inout ToolCall) -> Void = { sub in
            sub.result = text
            sub.resultImages = images
            sub.isError = data["isError"].bool ?? false
            sub.errorCode = error["code"].string
            sub.errorName = error["name"].string
            sub.errorReason = error["reason"].string
            sub.meta = data["meta"]
        }
        if !updateSubcall(id, in: &call, update) {
            // A result whose start never reached this window still gets a row.
            var sub = ToolCall(id: id, name: data["name"].string ?? "tool", arguments: dispatchedArguments(data["arguments"]), rawArguments: "")
            update(&sub)
            let parent = data["parentCallId"].string ?? root
            if !attach(sub, to: parent, in: &call) { call.subCalls.append(sub) }
        }
        blocks[location.block] = .tool(call)
        items[location.item] = .assistant(turn: turn, blocks: blocks, startedAt: started, endedAt: ended)
        return true
    }

    /// `arguments` is the program's logged call arguments; older logs may hold them as JSON text.
    private func dispatchedArguments(_ value: JSON) -> JSON {
        guard let text = value.string else { return value }
        return (try? JSON.parse(Data(text.utf8))) ?? value
    }

    /// Attach a subcall to `parent`, which may be the root or another subcall.
    private func attach(_ sub: ToolCall, to parent: String, in call: inout ToolCall) -> Bool {
        if call.id == parent {
            call.subCalls.append(sub)
            return true
        }
        for index in call.subCalls.indices {
            if attach(sub, to: parent, in: &call.subCalls[index]) { return true }
        }
        return false
    }

    private func updateSubcall(_ id: String, in call: inout ToolCall, _ change: (inout ToolCall) -> Void) -> Bool {
        for index in call.subCalls.indices {
            if call.subCalls[index].id == id {
                change(&call.subCalls[index])
                return true
            }
            if updateSubcall(id, in: &call.subCalls[index], change) { return true }
        }
        return false
    }

    /// A `run_code` program that ended leaves anything still running as interrupted.
    private func interruptSubcalls(_ call: inout ToolCall) {
        for index in call.subCalls.indices {
            if !call.subCalls[index].finished {
                call.subCalls[index].result = ""
                call.subCalls[index].isError = true
                call.subCalls[index].errorCode = "interrupted"
                call.subCalls[index].errorName = "Interrupted"
            }
            interruptSubcalls(&call.subCalls[index])
        }
    }

    private mutating func applyRetry(_ data: JSON, time: Date) -> Bool {
        let id = data["retryId"].string ?? ""
        let turn = data["turn"].int
        if let turn { turnInfo[turn, default: TurnInfo()].usageBroken = true }
        let maximum = data["mode"].string == "normal" ? data["maxRetries"].int : nil
        let state = RetryState(
            id: id, retry: data["retry"].int ?? 1, maximum: maximum, delayMs: data["delayMs"].int ?? 0,
            failure: RetryState.failureText(data["failure"]), scheduledAt: time, turn: turn
        )
        if updateRetry(id, { $0 = state }) { return true }
        items.append(.retry(state))
        return true
    }

    private mutating func updateRetry(_ id: String?, _ change: (inout RetryState) -> Void) -> Bool {
        guard let id, let index = items.lastIndex(where: { if case .retry(let state) = $0 { return state.id == id }; return false }),
              case .retry(var state) = items[index] else { return false }
        change(&state)
        items[index] = .retry(state)
        return true
    }

    /// A step or turn that closes with a retry still scheduled cancelled it.
    private mutating func settleRetries(turn: Int?) -> Bool {
        var changed = false
        for (index, item) in items.enumerated() {
            if case .retry(var state) = item, state.phase == .scheduled, state.turn == turn {
                state.phase = .cancelled
                items[index] = .retry(state)
                changed = true
            }
        }
        return changed
    }

    private mutating func applyCommandDone(_ data: JSON, seq: Int) -> Bool {
        let id = data["commandId"].string ?? ""
        let failed = data["kind"].string == "error"
        let text = data["text"].string
        if let text { commandOutcomes[id] = text }
        if quietCommands.contains(id) {
            guard failed else { return false }
            items.append(.notice(seq: seq, text: text ?? String(localized: "指令执行失败"), isError: true))
            return true
        }
        if replacedCommands.contains(id) {
            guard let index = items.lastIndex(where: { if case .compaction = $0 { return true }; return false }),
                  case .compaction(var card) = items[index], card.outcome == nil, let text else { return false }
            card.outcome = text
            items[index] = .compaction(card)
            return true
        }
        if let index = items.lastIndex(where: { if case .command(let run) = $0 { return run.id == id }; return false }),
           case .command(var run) = items[index] {
            run.done = true
            run.failed = failed
            run.text = text
            items[index] = .command(run)
            return true
        }
        // Its run lies before the loaded window.
        guard let text, !text.isEmpty else { return false }
        items.append(.notice(seq: seq, text: text, isError: failed))
        return true
    }
}
