import SwiftUI
import UIKit

/// What minor mode keeps behind the guardian's passcode, as these lead out of what minor mode
/// watches (the day's limit, blocked Bots, the help card): the in-app browser, links out of a
/// conversation, the web version, installing plugins and the chat app page. Over a page,
/// `guardianLocked` covers it until the passcode is entered; for one action, `GuardianPrompt.ask`
/// asks first. A right passcode opens all of them for a while (`Wellbeing.guardianOpen`).
struct GuardianLock: ViewModifier {
    /// Why the passcode is asked here, in a line.
    let reason: LocalizedStringKey
    /// A way off the page, where it has no navigation bar of its own above the lock.
    var close: (() -> Void)?
    @State private var opened = false

    func body(content: Content) -> some View {
        content.overlay {
            if !opened, !Wellbeing.shared.guardianOpen {
                GuardianPasscode(reason: reason, close: close) { opened = true }
                    .background(Palette.background.ignoresSafeArea())
            }
        }
    }
}

extension View {
    /// In minor mode, this page waits for the guardian's passcode (`GuardianLock`).
    func guardianLocked(_ reason: LocalizedStringKey, close: (() -> Void)? = nil) -> some View {
        modifier(GuardianLock(reason: reason, close: close))
    }

    /// In minor mode, a web page that a `Link` here would open in Safari waits for the guardian's
    /// passcode first. App Store pages, mail and phone links go straight through.
    func guardsWebLinks() -> some View {
        environment(\.openURL, OpenURLAction { url in
            let web = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            let store = ["apps.apple.com", "itunes.apple.com"].contains(url.host()?.lowercased() ?? "")
            guard web, !store, !Wellbeing.shared.guardianOpen else { return .systemAction }
            Task {
                if await GuardianPrompt.ask("未成年人模式下，打开网页链接要监护人输入密码。") {
                    await UIApplication.shared.open(url)
                }
            }
            return .handled
        })
    }
}

/// The lock itself: what is asked and why, and four boxes for the passcode.
struct GuardianPasscode: View {
    let reason: LocalizedStringKey
    var close: (() -> Void)?
    let opened: () -> Void
    @State private var entry = ""
    @State private var wrong = 0

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .padding(.bottom, 4)
            Text("需要监护人密码")
                .font(.title3.bold())
                .foregroundStyle(Palette.ink)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            PasscodeField(code: $entry, autofocus: true, putsAwayKeyboard: false)
                .modifier(Shake(times: CGFloat(wrong)))
                .animation(.default, value: wrong)
                .padding(.top, 8)
            if let close {
                Button("取消", action: close)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.secondary)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
        }
        .padding(32)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dshOnChangeValue(of: entry) { code in
            guard code.count == 4 else { return }
            if Wellbeing.shared.checks(code) {
                Haptics.success()
                opened()
            } else {
                Haptics.error()
                wrong += 1
            }
            entry = ""
        }
    }
}

/// The guardian's passcode before one action, as a sheet over whatever is open.
@MainActor
enum GuardianPrompt {
    /// True once the passcode is right, or at once when nothing needs asking; false when the sheet is
    /// put away without it.
    static func ask(_ reason: LocalizedStringKey) async -> Bool {
        guard !Wellbeing.shared.guardianOpen else { return true }
        guard let top = Wellbeing.topController() else { return false }
        return await withCheckedContinuation { continuation in
            let answer = Answer(continuation)
            let controller = UIHostingController(rootView: GuardianPromptSheet(reason: reason, answer: answer))
            controller.modalPresentationStyle = .formSheet
            controller.sheetPresentationController?.detents = [.medium(), .large()]
            top.present(controller, animated: true)
        }
    }

    /// Resumes the caller once, whichever way the sheet goes.
    final class Answer {
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func give(_ value: Bool) {
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}

private struct GuardianPromptSheet: View {
    let reason: LocalizedStringKey
    let answer: GuardianPrompt.Answer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GuardianPasscode(reason: reason) {
                answer.give(true)
                dismiss()
            }
            .background(Palette.background.ignoresSafeArea())
            .closeButton {
                answer.give(false)
                dismiss()
            }
        }
        // Presented from UIKit, it has no tint from the app's root: before iOS 26 its ✕ came out
        // the system blue.
        .inkTint()
        // Swiped away: the action does not happen.
        .onDisappear { answer.give(false) }
    }
}
