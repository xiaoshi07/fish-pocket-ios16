#if DEBUG
import Foundation

/// Synthetic session events in the engine's shapes, for `-dshOpen timeline`:
/// every kind of row and tool card without an API key.
enum TimelineFixture {
    private static var seq = 0
    private static var clock = Date().timeIntervalSince1970 * 1000 - 3_600_000

    static func event(_ type: String, _ data: JSON) -> JSON {
        seq += 1
        clock += 1500
        return ["type": .string(type), "seq": .number(Double(seq)), "time": .number(clock), "data": data]
    }

    static func user(_ text: String, files: [String] = [], images: Int = 0, source: JSON = ["kind": "user"], id: String? = nil) -> JSON {
        let attached: [JSON] = files.map { ["type": "file", "attachment": ["attachmentId": .string("sha256-\($0)"), "name": .string($0), "bytes": 20480]] }
        let pictures: [JSON] = (0..<images).map { ["type": "image", "attachment": ["attachmentId": .string("sha256-image\($0)"), "mediaType": "image/png", "width": 1179, "height": 2556]] }
        var data: [String: JSON] = ["content": .array(pictures + attached + [["type": "text", "text": .string(text)]]), "source": source]
        if let id { data["id"] = .string(id) }
        return event("user/message", .object(data))
    }

    static func call(_ id: String, _ name: String, _ arguments: JSON) -> JSON {
        let raw = (try? JSONEncoder().encode(arguments)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return ["type": "tool-call", "id": .string(id), "name": .string(name), "arguments": .string(raw)]
    }

    static func assistant(_ turn: Int, id: String, _ content: [JSON], usage: JSON = ["inputTokens": 120, "outputTokens": 340, "cacheReadTokens": 2300, "cacheWriteTokens": 0, "reasoningTokens": 80, "totalTokens": 2760]) -> JSON {
        event("assistant/message", ["turn": .number(Double(turn)), "step": 1, "message": ["id": .string(id), "role": "assistant", "content": .array(content), "source": ["provider": "deepseek", "model": "deepseek-v4-pro"]], "usage": usage])
    }

    static func result(_ id: String, _ text: String, meta: JSON = .null, isError: Bool = false, error: JSON = .null) -> JSON {
        var data: [String: JSON] = ["turn": 1, "step": 1, "message": ["toolCallId": .string(id), "source": ["kind": "tool", "callId": .string(id)], "content": [["type": "text", "text": .string(text)]], "isError": .bool(isError)]]
        if !meta.isNull { data["meta"] = meta }
        if !error.isNull { data["error"] = error }
        return event("tool/result", .object(data))
    }

    static let events: [JSON] = {
        let turn1: [JSON] = [
            user("帮我看看这个工作区，顺便用这个 key 试试 " + "sk-" + "abcdefghij0123456789klmn"),
            event("turn/start", ["turn": 1]),
            assistant(1, id: "m1", [
                ["type": "reasoning", "text": "**先看看目录结构**\n然后再决定读哪些文件。\n\n接着检查构建脚本。\n"],
                call("c1", "bash", ["command": "swift build", "description": "构建项目"]),
                call("c2", "bash", ["command": "ls -la", "description": "列出文件", "workdir": "app"]),
                call("c3", "read", ["file_path": "/tmp/work/README.md", "offset": 3]),
                call("c4", "edit", ["file_path": "/tmp/work/app/main.swift", "old_string": "print(1)", "new_string": "print(2)"]),
                call("c5", "write", ["file_path": "/tmp/work/notes.md", "content": "# 笔记\n第一行\n第二行\n"]),
                call("c6", "grep", ["pattern": "needle", "path": "."]),
                call("c7", "glob", ["pattern": "**/*.swift"]),
                call("c8", "web_search", ["queries": ["SwiftUI 滚动位置", "iOS 18 onScrollGeometryChange"]]),
                call("c9", "web_fetch", ["url": "https://example.com/doc"]),
                call("c10", "todo_write", ["todos": [["content": "读代码", "status": "completed"], ["content": "改代码", "status": "in_progress"], ["content": "跑测试", "status": "pending"]]]),
                call("c11", "ask_user_question", ["questions": [["id": "q1", "question": "用哪个方案？"], ["id": "q2", "question": "要写测试吗？"]]]),
                call("c12", "bash", ["command": "rm -rf /", "description": "清理"]),
                call("c13", "exit_plan_mode", ["plan": "# 重构计划\n\n先拆模块，再补测试。"]),
                call("c14", "present", ["files": [["path": "/tmp/work/report.pdf", "description": "分析报告（PDF）"]]]),
                call("c15", "skill", ["name": "code-review"]),
                call("c16", "mcp__github__list_issues", ["repo": "demo"]),
                call("c17", "run_code", ["code": "const found = await tools.glob({ pattern: \"**/*.swift\" });\nconst listing = await tools.bash({ command: \"ls -la\", description: \"列出文件\" });\nreturn { files: found.paths.length, listing };", "description": "统计 Swift 文件并列出目录"]),
            ]),
            result("c1", "Compiling\nerror: oops\n[exit code: 2]"),
            result("c2", "a.txt\nb.txt", meta: ["cwd": "/tmp/work/app"]),
            result("c3", "<path>/tmp/work/README.md</path>", meta: ["path": "/tmp/work/README.md", "offset": 3, "totalLines": 40, "lang": "markdown", "lines": .array((3...14).map { ["number": .number(Double($0)), "text": .string("第 \($0) 行内容")] })]),
            result("c4", "ok", meta: ["path": "/tmp/work/app/main.swift", "diffs": [["path": "/tmp/work/app/main.swift", "oldText": "import Foundation\nprint(1)\n", "newText": "import Foundation\nprint(2)\n"]]]),
            result("c5", "ok", meta: ["operation": "create", "path": "/tmp/work/notes.md", "diffs": []]),
            result("c6", "Found 3 matches", meta: ["shape": "matches", "truncated": false, "total": 3, "files": [["path": "/tmp/work/a.swift", "matches": [["lineNumber": 3, "line": "// needle: x"], ["lineNumber": 9, "line": "// needle: y"]]], ["path": "/tmp/work/b.swift", "matches": [["lineNumber": 1, "line": "// needle: z"]]]]]),
            result("c7", "a.swift", meta: ["shape": "paths", "truncated": true, "total": 120, "paths": ["/tmp/work/a.swift", "/tmp/work/b.swift"]]),
            result("c8", "...", meta: ["truncated": true, "answer": "可以用 **onScrollGeometryChange**。", "sources": [["url": "https://example.com/a", "title": "滚动几何", "snippet": "摘要文字", "publishedAt": "2026-01-02"], ["url": "https://example.com/b"]]]),
            result("c9", "...", meta: ["url": "https://example.com/doc", "statusCode": 200, "truncated": true]),
            event("todo/write", ["todos": [["content": "读代码", "status": "completed"], ["content": "改代码", "status": "in_progress"], ["content": "跑测试", "status": "pending"]]]),
            result("c10", "ok"),
            result("c11", "{\"answers\":[{\"id\":\"q1\",\"selected\":[\"方案一\"]},{\"id\":\"q2\",\"selected\":[]}]}"),
            result("c12", "Auto review rejected tool", isError: true, error: ["name": "AutoReviewDeniedError", "code": "AUTO_REVIEW_DENIED", "reason": "删除根目录风险太高"]),
            result("c13", "{\"approved\":true}"),
            event("deliverables/presented", ["turn": 1, "callId": "c14", "files": [["path": "/tmp/work/report.pdf", "description": "分析报告（PDF）"]]]),
            result("c14", "ok"),
            result("c15", "# Code review skill\n说明文字"),
            result("c16", "[]"),
            event("tool/ptc-dispatch-start", ["rootCallId": "c17", "parentCallId": "c17", "subCallId": "c17:ptc:1", "name": "glob", "arguments": ["pattern": "**/*.swift"]]),
            event("tool/ptc-dispatch", ["rootCallId": "c17", "parentCallId": "c17", "subCallId": "c17:ptc:1", "name": "glob", "arguments": ["pattern": "**/*.swift"], "isError": false, "content": [["type": "text", "text": "/tmp/work/a.swift\n/tmp/work/b.swift"]], "meta": ["shape": "paths", "truncated": false, "total": 2, "paths": ["/tmp/work/a.swift", "/tmp/work/b.swift"]]]),
            event("tool/ptc-dispatch-start", ["rootCallId": "c17", "parentCallId": "c17", "subCallId": "c17:ptc:2", "name": "bash", "arguments": ["command": "ls -la", "description": "列出文件"]]),
            event("tool/ptc-dispatch", ["rootCallId": "c17", "parentCallId": "c17", "subCallId": "c17:ptc:2", "name": "bash", "arguments": ["command": "ls -la", "description": "列出文件"], "isError": false, "content": [["type": "text", "text": "total 8\ndrwxr-xr-x  4 user staff  128 Jan  1 00:00 .\n[exit code: 0]"]], "meta": ["cwd": "/tmp/work"]]),
            result("c17", "找到 2 个 Swift 文件，目录已列出。"),
            assistant(1, id: "m2", [["type": "text", "text": "改好了，主要在 `main.swift`，另写了 `notes.md`。\n\n- 第一点\n- 第二点"]]),
            event("turn/end", ["turn": 1, "reason": ["kind": "completed"]]),
        ]
        let rest: [JSON] = [
            user("继续", files: ["季度报表.xlsx", "notes.txt"]),
            event("turn/start", ["turn": 2]),
            event("llm/retry", ["retryId": "r1", "turn": 2, "step": 1, "mode": "normal", "retry": 2, "maxRetries": 5, "delayMs": 4000, "failure": ["code": "RATE", "message": "429 Too Many Requests"]]),
            event("llm/retry-started", ["retryId": "r1", "turn": 2, "step": 1, "retry": 2]),
            assistant(2, id: "m3", [["type": "text", "text": "这是一段被截断的回答"]]),
            event("turn/end", ["turn": 2, "reason": ["kind": "max-tokens"]]),
            event("command/run", ["commandId": "cmd1", "name": "compact"]),
            event("compaction/start", ["compactionId": "z1", "sourceCommandId": "cmd1", "turn": .null]),
            event("compaction/summary", ["compactionId": "z1", "sourceCommandId": "cmd1", "summary": [["type": "text", "text": "## 摘要\n之前讨论了重构。"]], "shadowedSeqs": [1, 2, 3], "shadowedTokenCount": 8200]),
            event("compaction/end", ["compactionId": "z1", "sourceCommandId": "cmd1", "turn": .null]),
            event("command/done", ["commandId": "cmd1", "kind": "success", "text": "已压缩"]),
            event("command/run", ["commandId": "cmd2", "name": "status"]),
            event("command/done", ["commandId": "cmd2", "kind": "success", "text": "第一行\n第二行"]),
            event("command/run", ["commandId": "cmd3", "name": "boom"]),
            event("command/done", ["commandId": "cmd3", "kind": "error"]),
            event("agent/inbox/spliced", ["target": "next-turn", "start": 0, "removedCount": 0, "inserted": [["id": "w1", "source": ["kind": "schedule"]]]]),
            event("agent/inbox/spliced", ["target": "next-turn", "start": 0, "removedCount": 1, "inserted": []]),
            event("turn/start", ["turn": 3]),
            user("定时任务：整理今天的待办", source: ["kind": "schedule"], id: "w1"),
            assistant(3, id: "m4", [["type": "text", "text": "待办已整理。"]]),
            event("turn/end", ["turn": 3, "reason": ["kind": "error", "error": ["code": "RATE", "message": "模型服务暂时不可用"]]]),
            user("{\"kind\":\"answer_to_pending_question\",\"tool\":\"ask_user_question\",\"callId\":\"c9\",\"questions\":[{\"id\":\"q\",\"header\":\"方案\",\"question\":\"用哪个？\",\"options\":[{\"label\":\"甲\",\"description\":\"快\"},{\"label\":\"乙\"}]}],\"answers\":[{\"id\":\"q\",\"selected\":[\"甲\"]}]}", source: ["kind": "user-question-reply", "callId": "c9", "outcome": "answered"]),
        ]
        // Formulas: both inline and both display forms, inside emphasis and list items, ones
        // SwiftMath needs adapting for, ones only KaTeX typesets, one neither can, and `$` that is
        // not a formula.
        let math: [JSON] = [
            user("求根公式和旋转矩阵怎么写？"),
            event("turn/start", ["turn": 4]),
            assistant(4, id: "m5", [["type": "text", "text": .string(#"""
                对于 $ax^2 + bx + c = 0$（$a \neq 0$），求根公式为：

                $$\boxed{x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}}$$

                **其中 $\Delta = b^2 - 4ac$ 是判别式**，协方差 $\hat{\sigma}_{xy}$ 与 $\hat{\sigma}_{yx}$ 相等。

                绕原点逆时针旋转 \(\theta\) 的矩阵：

                \[
                R(\theta)=
                \begin{bmatrix}
                \cos\theta & -\sin\theta \\
                \sin\theta & \cos\theta
                \end{bmatrix}
                \]

                - 样本均值 \(\bar{x}=\frac{1}{n}\sum_{i=1}^{n}x_i\)，样本为 $x_1,x_2,\dots,x_n$
                - 多行推导 $$\begin{align} f(x) &= x^2 + 2x + 1 \\ &= (x+1)^2 \end{align}$$
                - 交给 KaTeX 的：$\underbrace{a+b}_{n}$，带中文的：$\frac{路程}{时间}$，都排不了的保留原文：$\frac{a}{b$

                套餐 $5 一个月，高级版 $10，`echo $HOME` 不是公式。
                """#)]]),
            event("turn/end", ["turn": 4, "reason": ["kind": "completed"]]),
            // What SwiftMath cannot typeset and the web version (KaTeX) can: Chinese in
            // `\text{}`, extensible arrows, `\boxed` inside a formula, `\Big|`, `\underbrace`.
            user("曲线积分这道题怎么做？"),
            event("turn/start", ["turn": 5]),
            assistant(5, id: "m6", [["type": "text", "text": .string(#"""
                **(2) 路径 $A(-1,0)\xrightarrow{\text{下半圆}}B(1,0)\xrightarrow{\text{直线}}C(-1,2)$**

                用挖洞法：补上直线段 $CA$（从 $C(-1,2)$ 到 $A(-1,0)$，即 $x=-1$），构成闭曲线。该闭曲线包围原点，故

                $$\oint_{A\to B\to C\to A} = \pi$$

                计算补足段 $CA$（$x=-1,\ dx=0,\ y:2\to 0$）：

                $$I_{CA}=\int_2^0\frac{(-1)\,dy}{4+y^2}=\int_0^2\frac{dy}{4+y^2}=\frac{1}{2}\arctan\frac{y}{2}\Big|_0^2=\frac{\pi}{8}$$

                因此

                $$I=I_{AB}+I_{BC}=\pi-I_{CA}=\pi-\frac{\pi}{8}=\boxed{\frac{7\pi}{8}}$$

                - 速度 $v=\dfrac{\text{路程}}{\text{时间}}$，$\overset{\text{def}}{=}$ 与 $\stackrel{?}{=}$，$\underbrace{1+\cdots+1}_{n}=n$
                - $f(x)=\begin{cases} x^2, & x\ge 0 \\ -x, & x<0 \end{cases}$，$\therefore\ a\equiv b \pmod{3}$
                - 比一行还长的在关系符和运算符后折行：$S_{10}=a_1+a_2+a_3+a_4+a_5+a_6+a_7+a_8+a_9+a_{10}\xrightarrow{\text{等差}}5(a_1+a_{10})$
                - 自带颜色的按原色画，深色模式另画一份：$\color{red}{x^2}+\textcolor{blue}{y}$，$\colorbox{yellow}{重点}=1$，$\cancel{x}+\vec{v}\cdot\overrightarrow{AB}$

                $$\begin{pmatrix} a & b \\ c & d \end{pmatrix}^{-1}=\frac{1}{ad-bc}\begin{pmatrix} d & -b \\ -c & a \end{pmatrix}\tag{1}$$
                """#)]]),
            event("turn/end", ["turn": 5, "reason": ["kind": "completed"]]),
            // Code blocks wrap long lines, prose in a `text` block as well as code.
            user("帮我写一段话，再给个读文件的例子"),
            event("turn/start", ["turn": 6]),
            assistant(6, id: "m7", [["type": "text", "text": .string(#"""
                ```text
                这几个月没白折腾，工具找着了，人也回来了，这回总该把心收回到稿子上了吧，别再拖了，编辑那边已经催了三回。
                ```

                ```swift
                let text = try String(contentsOf: URL(fileURLWithPath: "/home/dsh/workspace/notes/very-long-file-name.md"), encoding: .utf8)
                print(text.count)
                ```
                """#)]]),
            event("turn/end", ["turn": 6, "reason": ["kind": "completed"]]),
            // Voice messages: one alone, one after a few words; a long one is wider.
            user("早上好呀"),
            event("turn/start", ["turn": 7]),
            assistant(7, id: "m8", [call("v1", "send_voice_message", ["text": "早上好！昨晚睡得怎么样？今天天气不错，记得吃早饭哦。"])]),
            result("v1", "{\"sent\":true,\"characters\":25}"),
            event("turn/end", ["turn": 7, "reason": ["kind": "completed"]]),
            user("给我讲个睡前小故事吧"),
            event("turn/start", ["turn": 8]),
            assistant(8, id: "m9", [
                ["type": "text", "text": "好呀，听我慢慢讲～"],
                call("v2", "send_voice_message", ["text": .string("从前有一只小鲸鱼，它每天晚上都会游到海面上看星星。有一天，它发现有一颗星星特别亮，一闪一闪的，好像在跟它打招呼。小鲸鱼就问妈妈：那颗星星为什么这么亮呀？妈妈说：因为它在等一个愿意陪它聊天的朋友。于是小鲸鱼每天晚上都去找那颗星星说话，一直说到睡着。晚安，做个好梦。")]),
            ]),
            result("v2", "{\"sent\":true,\"characters\":140}"),
            event("turn/end", ["turn": 8, "reason": ["kind": "completed"]]),
            // More images than fit across a phone: the thumbnails wrap.
            user("这几张截图里的蓝牙设备都是什么？", images: 7),
        ]
        return turn1 + rest + math + deviceCards
    }()

    /// `device …` commands and the cards under them: what each did, and the capabilities that refused.
    private static func device(_ callId: String, _ capability: String, _ action: String, card: JSON = .null, refused: String? = nil) -> JSON {
        var data: [String: JSON] = ["callId": .string(callId), "capability": .string(capability), "action": .string(action)]
        if !card.isNull { data["card"] = card }
        if let refused { data["refused"] = .string(refused) }
        return event("plugin:ios-native/device", .object(data))
    }

    /// Local time `days` from today, as the native side writes it.
    private static func iso(_ days: Int, _ hour: Int, _ minute: Int = 0) -> JSON {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: .now)) ?? .now
        let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return .string(formatter.string(from: date))
    }

    private static func refusal(_ id: String, _ kind: String, _ text: String) -> JSON {
        result(id, "Error: " + text, isError: true, error: ["name": "NativeRefusal", "code": .string("NATIVE_REFUSED_" + kind.uppercased().replacingOccurrences(of: "-", with: "_"))])
    }

    private static var deviceCards: [JSON] {
        let standup: JSON = ["title": "产品周会", "start": iso(1, 15), "end": iso(1, 16), "allDay": false, "calendar": "工作", "color": "#1BADF8", "location": "3 楼大会议室"]
        let shell = { (id: String, command: String) in call(id, "bash", ["command": .string(command)]) }
        return [
            user("明天下午三点加个产品周会，顺便把周五的体检挪到下午"),
            event("turn/start", ["turn": 9]),
            assistant(9, id: "m10", [
                shell("d1", "device calendar create --title 产品周会 --start 2026-12-06T15:00 --end 2026-12-06T16:00"),
                shell("d3", "device calendar update --id E2 --start 2026-12-09T14:00"),
                ["type": "text", "text": "加好了：明天 15:00 的产品周会在「工作」日历里，体检挪到了周五下午两点。"],
            ]),
            device("d1", "calendar", "create", card: ["kind": "event", "action": "created", "event": standup]),
            result("d1", "{\"saved\":true}"),
            device("d3", "calendar", "update", card: ["kind": "event", "action": "updated",
                "event": ["title": "体检", "start": iso(4, 14), "end": iso(4, 16), "allDay": false, "calendar": "家庭", "color": "#63DA38", "location": "社区医院"],
                "before": ["title": "体检", "start": iso(4, 9), "end": iso(4, 11), "allDay": false, "calendar": "家庭", "color": "#63DA38"]]),
            result("d3", "{\"saved\":true}"),
            event("turn/end", ["turn": 9, "reason": ["kind": "completed"]]),

            user("提醒我买牛奶，闹钟设成工作日早上 7 点，取消周末那个，再把交房租勾掉、删掉周三的会"),
            event("turn/start", ["turn": 10]),
            assistant(10, id: "m11", [
                shell("d4", "device reminders create --title 买牛奶 --due 2026-12-05T18:00"),
                shell("d6", "device reminders complete --id R3"),
                shell("d7", "device alarm create --hour 7 --minute 0 --repeat monday,tuesday,wednesday,thursday,friday"),
                shell("d9", "device alarm cancel --id A2"),
                shell("d10", "device calendar delete --id E9"),
                ["type": "text", "text": "都办好了。"],
            ]),
            device("d4", "reminders", "create", card: ["kind": "reminder", "action": "created", "reminder": ["title": "买牛奶", "due": iso(0, 18), "list": "购物", "color": "#FF9500", "completed": false]]),
            result("d4", "{\"saved\":true}"),
            device("d6", "reminders", "complete", card: ["kind": "reminder", "action": "completed", "reminder": ["title": "交房租", "due": iso(2, 10), "list": "提醒", "color": "#0A84FF", "completed": true]]),
            result("d6", "{\"saved\":true}"),
            device("d7", "alarm", "create", card: ["kind": "alarm", "action": "created", "alarm": ["title": "起床", "hour": 7, "minute": 0, "repeatWeekdays": ["monday", "tuesday", "wednesday", "thursday", "friday"]]]),
            result("d7", "{\"created\":true}"),
            device("d9", "alarm", "cancel", card: ["kind": "alarm", "action": "cancelled", "alarm": ["hour": 9, "minute": 30, "repeatWeekdays": ["saturday", "sunday"]]]),
            result("d9", "{\"cancelled\":true}"),
            device("d10", "calendar", "delete", card: ["kind": "event", "action": "deleted", "event": ["title": "部门例会", "start": iso(3, 10), "end": iso(3, 11), "allDay": false, "calendar": "工作", "color": "#1BADF8"]]),
            result("d10", "{\"deleted\":true}"),
            event("turn/end", ["turn": 10, "reason": ["kind": "completed"]]),

            // Only looking: a turn that also changed what it listed shows the change, not the lists.
            user("这周还有什么安排？提醒和闹钟呢？"),
            event("turn/start", ["turn": 11]),
            assistant(11, id: "m12", [
                shell("d2", "device calendar list --days 7"),
                shell("d5", "device reminders list"),
                shell("d8", "device alarm list"),
                ["type": "text", "text": "这周还有 5 个安排，4 条提醒没做完，闹钟有 4 个。"],
            ]),
            device("d2", "calendar", "list", card: ["kind": "events", "total": 5, "events": [
                standup,
                ["title": "体检", "start": iso(4, 14), "end": iso(4, 16), "allDay": false, "calendar": "家庭", "color": "#63DA38"],
                ["title": "妈妈生日", "start": iso(5, 0), "end": iso(6, 0), "allDay": true, "calendar": "家庭", "color": "#63DA38"],
            ]]),
            result("d2", "{\"events\":[]}"),
            device("d5", "reminders", "list", card: ["kind": "reminders", "total": 4, "reminders": [
                ["title": "买牛奶", "due": iso(0, 18), "list": "购物", "color": "#FF9500", "completed": false],
                ["title": "取快递", "due": iso(1, 19), "list": "提醒", "color": "#0A84FF", "completed": false],
                ["title": "给猫买罐头", "list": "购物", "color": "#FF9500", "completed": false],
            ]]),
            result("d5", "{\"reminders\":[]}"),
            device("d8", "alarm", "list", card: ["kind": "alarms", "total": 4, "alarms": [
                ["title": "起床", "hour": 7, "minute": 0, "repeatWeekdays": ["monday", "tuesday", "wednesday", "thursday", "friday"]],
                ["title": "倒垃圾", "hour": 20, "minute": 0, "repeatWeekdays": ["sunday"]],
                ["title": "体检别吃早饭", "date": "2026-12-20", "hour": 6, "minute": 30],
            ]]),
            result("d8", "{\"alarms\":[]}"),
            event("turn/end", ["turn": 11, "reason": ["kind": "completed"]]),

            user("我现在在哪？附近有什么咖啡馆？开车去第一家要多久？"),
            event("turn/start", ["turn": 12]),
            assistant(12, id: "m13", [
                shell("d11", "device location current"),
                shell("d12", "device maps search --query 咖啡 --near 31.2276,121.4697"),
                shell("d13", "device maps eta --from 31.2276,121.4697 --to 31.2337,121.4790 --mode driving"),
                ["type": "text", "text": "你在静安寺附近。最近的是 Manner Coffee，开车大约 8 分钟。"],
            ]),
            device("d11", "location", "current", card: ["kind": "here", "latitude": 31.2276, "longitude": 121.4697, "accuracyMeters": 35]),
            result("d11", "{\"latitude\":31.2276}"),
            device("d12", "maps", "search", card: ["kind": "places", "total": 8, "query": "咖啡", "places": [
                ["name": "Manner Coffee（南京西路店）", "address": "南京西路 1266 号", "latitude": 31.2337, "longitude": 121.4790, "mapsUrl": "maps://?ll=31.2337,121.4790&q=Manner"],
                ["name": "Seesaw Coffee", "address": "延安中路 1218 号", "latitude": 31.2255, "longitude": 121.4612, "mapsUrl": "maps://?ll=31.2255,121.4612&q=Seesaw"],
                ["name": "星巴克臻选上海烘焙工坊", "address": "南京西路 789 号", "latitude": 31.2366, "longitude": 121.4655, "mapsUrl": "maps://?ll=31.2366,121.4655&q=Starbucks"],
            ]]),
            result("d12", "{\"places\":[]}"),
            // Only coordinates, as cards.mjs writes it: the ends are named after the two cards above.
            device("d13", "maps", "eta", card: ["kind": "route", "seconds": 480, "meters": 2300, "mode": "driving", "name": "南京西路",
                "from": ["latitude": 31.22761, "longitude": 121.46968],
                "to": ["latitude": 31.2337, "longitude": 121.4790]]),
            result("d13", "{\"seconds\":480}"),
            event("turn/end", ["turn": 12, "reason": ["kind": "completed"]]),

            user("把这周的照片整理成相簿，看看通讯录里有没有张三，开一下客厅的灯，再把周会改到四点"),
            event("turn/start", ["turn": 13]),
            assistant(13, id: "m14", [
                shell("d14", "device photos list --days 7"),
                shell("d15", "device contacts search --query 张三"),
                shell("d16", "device homekit list"),
                shell("d17", "device calendar update --id E1 --start 2026-12-06T16:00"),
                ["type": "text", "text": "照片、通讯录还没开，周会也改不了，在上面的卡片里点一下就行。"],
            ]),
            device("d14", "photos", "list", refused: "off"),
            refusal("d14", "off", "the user has not switched photo access on for this app yet."),
            device("d15", "contacts", "search", refused: "denied"),
            refusal("d15", "denied", "contacts access is off for this app."),
            device("d16", "homekit", "list", refused: "restricted"),
            refusal("d16", "restricted", "home data is restricted on this device."),
            device("d17", "calendar", "update", refused: "read-only"),
            refusal("d17", "read-only", "the user has set 'calendar' to read-only."),
            event("turn/end", ["turn": 13, "reason": ["kind": "completed"]]),
        ]
    }
}
#endif
