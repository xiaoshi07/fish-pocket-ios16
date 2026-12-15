import SwiftUI

/// Under 模型设置's Fish Pocket account row, while signed in and not everything is on it: every
/// default on Fish Pocket in one tap (`FishPocketEverywhere`).
struct FishPocketEverywhereRow: View {
    @State private var confirming = false
    @State private var working = false

    var body: some View {
        Button { confirming = true } label: {
            HStack {
                Label("全部使用 Fish Pocket", systemImage: "wand.and.stars").foregroundStyle(Palette.spot)
                Spacer(minLength: 8)
                if working { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .fishPocketEverywhere(confirming: $confirming, working: $working)
    }
}

/// On the Fish Pocket account page, once signed in and while not everything is on it: the same
/// switch as a card, right under the balance, for people who bought credits and look for where
/// to use them.
struct FishPocketEverywhereCard: View {
    @EnvironmentObject private var app: AppModel
    @State private var confirming = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.title3).foregroundStyle(Palette.spot)
                Text("全部使用 Fish Pocket").font(.headline).foregroundStyle(Palette.ink)
            }
            Text("新会话的模型、语音输入、朗读、语音消息、语音通话和生图，都改用这个账号的积分。会话和 Bot 自己选过的不变。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                confirming = true
            } label: {
                HStack(spacing: 8) {
                    if working { ProgressView().tint(Palette.onInk) }
                    Text("一键全部使用")
                }
            }
            .buttonStyle(.capsule(height: 44))
            .disabled(working)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .fishPocketEverywhere(confirming: $confirming, working: $working)
    }
}

private struct FishPocketEverywhereConfirm: ViewModifier {
    @EnvironmentObject private var app: AppModel
    @Binding var confirming: Bool
    @Binding var working: Bool

    func body(content: Content) -> some View {
        content.alert("全部使用 Fish Pocket？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("全部使用") { run() }
        } message: {
            Text("新会话和新 Bot 的默认模型、语音输入、朗读和语音消息、语音通话、生图，都改用 Fish Pocket 账号，按用量扣积分。会话和 Bot 自己选过的模型、声音不变。")
        }
    }

    private func run() {
        working = true
        Task {
            do {
                try await FishPocketEverywhere.apply(app)
                Haptics.success()
                app.showToast(String(localized: "已全部改用 Fish Pocket"))
            } catch {
                Haptics.error()
                app.showToast(describeFailure(error), duration: 5)
            }
            working = false
        }
    }
}

extension View {
    /// Ask before switching every default to Fish Pocket, then switch and say how it went.
    fileprivate func fishPocketEverywhere(confirming: Binding<Bool>, working: Binding<Bool>) -> some View {
        modifier(FishPocketEverywhereConfirm(confirming: confirming, working: working))
    }
}
