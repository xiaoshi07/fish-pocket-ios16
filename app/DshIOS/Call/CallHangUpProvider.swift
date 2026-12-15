import Foundation

/// `call.end` 的实现：模型在通话里说完道别、跑了 `end-call`，让正在进行的通话念完这句再挂
/// （`VoiceCall.endAfterSpeaking`）。`caps_call.m` 只是转发壳。
@objc final class CallHangUpProvider: NSObject, DshCallProviding {
    @objc static let shared = CallHangUpProvider()

    private override init() { super.init() }

    /// 启动时登记，和浏览器挨着，在引擎起来之前。
    @objc static func install() {
        DshCallSetProvider(shared)
    }

    func endCall(afterSpeech done: @escaping (String?) -> Void) {
        Task { @MainActor in
            guard let call = CallCenter.shared.call, !call.ended else {
                done("there is no voice call to end")
                return
            }
            call.endAfterSpeaking()
            done(nil)
        }
    }
}
