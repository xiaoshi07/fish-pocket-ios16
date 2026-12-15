#if DEBUG
import SwiftUI
import UIKit

/// `-dshOpen longtimeline`: a long session (`-dshTurns`, 300 by default) loaded a page at a time,
/// scrolled through by itself while the frames are timed: the measure for changes to how the
/// timeline is drawn. It scrolls to the top (loading every older page on the way), back down to
/// the end, then streams a reply as a send would; each phase's dropped frames go to the log as
/// `[perf] …` lines.
extension TimelineFixture {
    /// One turn of the kinds a long conversation is made of: prose with inline styling and a
    /// formula, a list, a code block, a table, a formula on its own lines; every few turns a tool call.
    static func long(turns: Int) -> [[JSON]] {
        (1...max(1, turns)).map { turn in
            var content: [JSON] = []
            if turn % 4 == 0 {
                content.append(call("lc\(turn)", "bash", ["command": .string("swift test --filter Case\(turn)"), "description": "运行测试"]))
            }
            content.append(["type": "text", "text": .string(#"""
                ## 第 \#(turn) 轮的小结

                这一轮看了 **构建脚本** 和 `Package.swift`，结论是依赖没问题。Here is some *English* text mixed in, with a [link](https://example.com/\#(turn)) and the energy $E=mc^2$ written inline, so the line wraps somewhere in the middle of a long sentence.

                - 第一点：缓存命中率从 62% 升到 \#(turn % 40 + 50)%
                - 第二点：冷编译 348 CPU 秒，热编译 56 CPU 秒
                - 第三点：还要再看一下 `ci_post_clone.sh`

                ```swift
                let total = (1...\#(turn)).reduce(0, +)
                print("sum:", total)
                ```

                | 项目 | 改前 | 改后 |
                | --- | --- | --- |
                | 冷编译 | 45 秒 | 23 秒 |
                | 进程数 | 14 | 2 |

                $$\sum_{k=1}^{n} k = \frac{n(n+1)}{2}$$

                下一步按这个顺序改，改完再跑一遍测试。
                """#)])
            var events: [JSON] = [user("第 \(turn) 个问题：帮我看看构建为什么慢，顺便给个总结"), event("turn/start", ["turn": .number(Double(turn))]),
                                  assistant(turn, id: "lm\(turn)", content)]
            if turn % 4 == 0 { events.append(result("lc\(turn)", "Test Suite passed\n[exit code: 0]")) }
            events.append(event("turn/end", ["turn": .number(Double(turn)), "reason": ["kind": "completed"]]))
            return events
        }
    }

    static func streamedReply(turn: Int) -> String {
        (1...12).map { "第 \($0) 段：这是模拟发送后流式写出来的回复，带 **加粗**、`代码` 和公式 $a^2+b^2=c^2$，看列表跟着往下走时掉不掉帧。" }
            .joined(separator: "\n\n")
    }
}

/// Times every frame with a display link and counts the ones that came late.
@MainActor
final class FrameMeter {
    static let shared = FrameMeter()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0
    private var hitches = 0
    private var hitchTime: CFTimeInterval = 0
    private var worst: CFTimeInterval = 0
    private var started: CFTimeInterval = 0
    private var phase = ""
    /// Called on every frame while it runs (the scroller drives from it).
    var tick: ((CFTimeInterval) -> Void)?

    func begin(_ phase: String) {
        self.phase = phase
        frames = 0; hitches = 0; hitchTime = 0; worst = 0; last = 0
        started = CACurrentMediaTime()
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    func end() {
        let seconds = CACurrentMediaTime() - started
        let line = String(format: "[perf] %@: %.1f s, %d frames, %d hitches, hitch time %.0f ms (%.1f ms/s), worst frame %.0f ms",
                          phase, seconds, frames, hitches, hitchTime * 1000, seconds > 0 ? hitchTime * 1000 / seconds : 0, worst * 1000)
        NSLog("%@", line)
        PerfLog.write(line)
    }

    func note(_ line: String) {
        NSLog("[perf] %@", line)
        PerfLog.write("[perf] " + line)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        if last > 0 {
            let interval = now - last
            let expected = link.targetTimestamp - link.timestamp
            frames += 1
            worst = max(worst, interval)
            if interval > max(expected, 1.0 / 120) * 1.5 {
                hitches += 1
                hitchTime += interval - max(expected, 1.0 / 120)
            }
        }
        last = now
        tick?(now)
    }
}

/// The `[perf]` lines also go to `perf.log` in the app's documents, read without the console.
enum PerfLog {
    static func write(_ line: String) {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let file = folder.appendingPathComponent("perf.log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile(); handle.write(data); try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }
}

/// Scrolls the conversation's scroll view by itself, at a steady speed.
@MainActor
enum PerfScroller {
    /// The tallest vertical scroll view on screen: the timeline.
    static func timeline() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var best: UIScrollView?
        func visit(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.bounds.height > 300, scroll.contentSize.height > scroll.bounds.height,
               scroll.bounds.width >= (best?.bounds.width ?? 0), !(view is UITextView) {
                if best == nil || scroll.contentSize.height > best!.contentSize.height { best = scroll }
            }
            view.subviews.forEach(visit)
        }
        windows.forEach(visit)
        return best
    }

    /// Up (negative) or down, `speed` points a second, until the edge stays put for two seconds.
    static func run(_ phase: String, speed: CGFloat, until done: @escaping () -> Bool = { false }) async {
        guard let scroll = timeline() else { FrameMeter.shared.note("no scroll view"); return }
        let meter = FrameMeter.shared
        meter.begin(phase)
        var previous: CFTimeInterval = 0
        var stuckSince: CFTimeInterval?
        await withCheckedContinuation { (finish: CheckedContinuation<Void, Never>) in
            meter.tick = { now in
                defer { previous = now }
                guard previous > 0 else { return }
                let top = -scroll.adjustedContentInset.top
                let bottom = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                let target = min(max(scroll.contentOffset.y + speed * CGFloat(now - previous), top), bottom)
                let atEdge = speed < 0 ? target <= top + 0.5 : target >= bottom - 0.5
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
                if atEdge {
                    if stuckSince == nil { stuckSince = now }
                    if now - stuckSince! > 2, done() {
                        meter.tick = nil
                        finish.resume()
                    }
                } else {
                    stuckSince = nil
                }
            }
        }
        meter.end()
    }
}

extension SessionModel {
    /// The long fixture's latest `page` turns now, the rest as older pages behind `loadOlder`.
    func debugLoadLong(turns: Int, page: Int) {
        var all = TimelineFixture.long(turns: turns)
        let shown = all.suffix(page)
        all.removeLast(min(page, all.count))
        debugOlderPages = stride(from: all.count, to: 0, by: -page).map { end in Array(all[max(0, end - page)..<end].joined()) }
        debugLoadFixture(Array(shown.joined()), hasMore: !debugOlderPages.isEmpty)
    }

    /// A message and its reply streamed in, as after a send.
    func debugStreamReply() async {
        let turn = (turnInfo.keys.max() ?? 0) + 1
        debugAppend([TimelineFixture.debugUser("再总结一下"), TimelineFixture.debugEvent("turn/start", ["turn": .number(Double(turn))])])
        try? await Task.sleep(for: .milliseconds(400))
        let reply = TimelineFixture.streamedReply(turn: turn)
        debugStream(["type": "start", "attemptId": "perf", "turn": .number(Double(turn)), "step": 1])
        var sent = reply.startIndex
        while sent < reply.endIndex {
            let next = reply.index(sent, offsetBy: 6, limitedBy: reply.endIndex) ?? reply.endIndex
            debugStream(["type": "chunk", "attemptId": "perf", "chunk": ["type": "text-delta", "index": 0, "text": .string(String(reply[sent..<next]))]])
            sent = next
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(200))
        debugAppend([TimelineFixture.debugAssistant(turn, text: reply), TimelineFixture.debugEvent("turn/end", ["turn": .number(Double(turn)), "reason": ["kind": "completed"]])],
                    endStream: true)
    }
}

extension TimelineFixture {
    static func debugUser(_ text: String) -> JSON { user(text) }
    static func debugEvent(_ type: String, _ data: JSON) -> JSON { event(type, data) }
    static func debugAssistant(_ turn: Int, text: String) -> JSON { assistant(turn, id: "lm\(turn)", [["type": "text", "text": .string(text)]]) }
}

/// What `-dshOpen longtimeline` does once the conversation is on screen.
@MainActor
enum LongTimelineRun {
    static func run(_ model: SessionModel) async {
        let turns = UserDefaults.standard.integer(forKey: "dshTurns")
        let page = UserDefaults.standard.integer(forKey: "dshPage")
        let speed = CGFloat(UserDefaults.standard.integer(forKey: "dshSpeed"))
        let started = CACurrentMediaTime()
        model.debugLoadLong(turns: turns > 0 ? turns : 300, page: page > 0 ? page : 30)
        FrameMeter.shared.note(String(format: "loaded %d turns of %d in %.0f ms", page > 0 ? page : 30, turns > 0 ? turns : 300, (CACurrentMediaTime() - started) * 1000))
        try? await Task.sleep(for: .seconds(4))
        await PerfScroller.run("scroll up, loading older pages", speed: -(speed > 0 ? speed : 2500)) { !model.hasMoreHistory && !model.loadingOlder }
        try? await Task.sleep(for: .seconds(1))
        await PerfScroller.run("scroll down through all turns", speed: speed > 0 ? speed : 2500) { true }
        try? await Task.sleep(for: .seconds(1))
        FrameMeter.shared.begin("send and stream a reply")
        await model.debugStreamReply()
        try? await Task.sleep(for: .seconds(1))
        FrameMeter.shared.end()
        FrameMeter.shared.note("done")
    }
}
#endif
