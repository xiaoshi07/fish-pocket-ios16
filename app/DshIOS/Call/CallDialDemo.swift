import SwiftUI

#if DEBUG
/// `-dshOpen calldial`: the call's ring of ticks without a call, to see how it moves with a voice.
/// The voice is `DSH_CALL_AUDIO` (a 16 kHz mono WAV, as for the call itself; a made-up run of
/// syllables without it), heard as the user, then a moment of thinking, then her saying
/// `DSH_CALL_REPLY_AUDIO` (the same voice without it), over and over. Levels are read the way the call reads them: the user's from one 10 ms frame
/// every 50 ms, hers from the last 50 ms played.
struct CallDialDemo: View {
    @State private var dial = CallDial()
    @State private var start = Date()
    private let user: [CGFloat]
    private let her: [CGFloat]

    init() {
        let environment = ProcessInfo.processInfo.environment
        func voice(_ name: String) -> [Float]? {
            FileManager.default.contents(atPath: environment[name] ?? "").map { Self.samples(CallAudio.wavPCM($0)) }
        }
        let asked = voice("DSH_CALL_AUDIO") ?? Self.syllables()
        user = Self.levels(asked, window: 160)
        her = Self.levels(voice("DSH_CALL_REPLY_AUDIO") ?? asked, window: 800)
    }

    var body: some View {
        TimelineView(.animation) { context in
            let (phase, level) = moment(context.date.timeIntervalSince(start))
            VStack(spacing: 24) {
                ZStack {
                    Canvas { graphics, canvas in
                        dial.draw(in: &graphics, size: canvas, radius: 94, time: context.date.timeIntervalSinceReferenceDate,
                                  phase: phase, level: level, still: false)
                    }
                    .frame(width: 308, height: 308)
                    Image("LaunchMark")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 188, height: 188)
                        .clipShape(Circle())
                }
                .frame(width: 278, height: 278)
                Text(verbatim: "\(phase) \(String(format: "%.2f", level))")
                    .font(.footnote.monospaced())
                    .foregroundStyle(Palette.ink.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
        }
    }

    private func moment(_ t: TimeInterval) -> (VoiceCall.Phase, CGFloat) {
        let spoken = Double(user.count) * 0.05
        let round = spoken * 2 + 2.5
        let t = t.truncatingRemainder(dividingBy: round)
        if t < spoken { return (.listening, user[min(user.count - 1, Int(t / 0.05))]) }
        if t < spoken + 2.5 { return (.thinking, 0) }
        return (.speaking, her[min(her.count - 1, Int((t - spoken - 2.5) / 0.05))])
    }

    private static func samples(_ pcm: Data) -> [Float] {
        pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32_768 } }
    }

    /// One reading every 50 ms (800 samples), of the last `window` samples before it.
    private static func levels(_ samples: [Float], window: Int) -> [CGFloat] {
        guard samples.count >= 800 else { return [0] }
        return stride(from: 800, through: samples.count, by: 800).map { end in
            let frame = samples[(end - window)..<end]
            let rms = (frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(window)).squareRoot()
            return CGFloat(CallAudio.level(rms: rms))
        }
    }

    /// Six seconds of syllables at a talking voice's pace, with a pause in the middle.
    private static func syllables() -> [Float] {
        var out: [Float] = []
        var seed: UInt64 = 7
        func random() -> Float {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Float(seed >> 40) / Float(1 << 24)
        }
        for index in 0..<22 {
            let length = Int((0.12 + 0.12 * random()) * 16_000)
            let loud = 0.02 + 0.08 * random()
            for k in 0..<length {
                let shape = sin(Float.pi * Float(k) / Float(length))
                out.append(loud * shape * sin(Float(k) * 0.12) + 0.0004 * (random() - 0.5))
            }
            let gap = index == 10 ? 0.6 : 0.03 + 0.08 * Double(random())
            out += (0..<Int(gap * 16_000)).map { _ in 0.0004 * (random() - 0.5) }
        }
        return out
    }
}
#endif
