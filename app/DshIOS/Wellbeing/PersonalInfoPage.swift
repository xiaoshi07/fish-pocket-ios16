import SwiftUI

/// 设置 → 个人信息与权利, in the mainland edition: where to see and copy what the app keeps, where
/// to delete it, whom to ask, and how to take back the agreement to the user agreement and privacy
/// policy. Everything here points at pages the app already has; the page itself keeps nothing.
struct PersonalInfoPage: View {
    @EnvironmentObject private var app: AppModel
    @State private var confirmingWithdraw = false
    @State private var withdrawing = false

    var body: some View {
        List {
            Section {
                NavigationLink { StoragePage() } label: { Label("存储空间", systemImage: "internaldrive") }
                NavigationLink { DataExportPage() } label: { Label("导出 Bot", systemImage: "square.and.arrow.up") }
            } header: {
                Text("查阅和复制")
            } footer: {
                Text("会话、工作区文件和设置都保存在这台设备上。导出一个会话：打开它，在标题菜单里选「导出日志」。导出 Bot 会带上它的人设、记忆和私聊。")
            }

            Section {
                NavigationLink { DrawerView.archive() } label: { Label("已归档会话", systemImage: "archivebox") }
                if app.fishPocket.signedIn {
                    NavigationLink { FishPocketPage() } label: { Label("Fish Pocket 账号", systemImage: "person.crop.circle") }
                }
            } header: {
                Text("删除")
            } footer: {
                Text("会话：长按会话或点开会话的标题，选「删除会话」；已归档的在「已归档会话」里永久删除。Bot：在它的资料页底部删除，和它的私聊一起删除。Fish Pocket 账号：在账号页底部注销，剩余积分作废。")
            }

            Section {
                if let email = app.fishPocket.complaints?.email, let url = URL(string: "mailto:\(email)") {
                    Link(destination: url) {
                        LabeledContent { Text(verbatim: email) } label: { Text("联系邮箱") }
                    }
                    .foregroundStyle(Palette.ink)
                }
                Link(destination: AppLinks.privacyPolicy) {
                    LabeledContent {
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                    } label: {
                        Text("隐私政策")
                    }
                }
                .foregroundStyle(Palette.ink)
            } header: {
                Text("提出请求")
            } footer: {
                if app.fishPocket.complaints != nil {
                    Text("想查阅、更正或删除 Fish Pocket 服务器上和你有关的信息，或对个人信息的处理有疑问，可以发邮件给我们。")
                } else {
                    Text("想查阅、更正或删除 Fish Pocket 服务器上和你有关的信息，或对个人信息的处理有疑问，可以按《隐私政策》里写的方式联系我们。")
                }
            }

            Section {
                Button(role: .destructive) { confirmingWithdraw = true } label: {
                    if withdrawing {
                        ProgressView()
                    } else {
                        Text("撤回同意")
                    }
                }
                .disabled(withdrawing)
            } footer: {
                Text("撤回对《用户服务协议》和《隐私政策》的同意后，App 会退出你的 Fish Pocket 账号，回到同意页面，重新同意之前不能继续使用。这台设备上的会话、文件和设置不会删除。")
            }
        }
        .navigationTitle("个人信息与权利")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.fishPocket.loadAppOptions() }
        .alert("撤回同意？", isPresented: $confirmingWithdraw) {
            Button("撤回", role: .destructive) { withdraw() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会退出你的 Fish Pocket 账号，回到同意页面。重新同意之前不能继续使用 App。")
        }
    }

    private func withdraw() {
        withdrawing = true
        Task {
            if app.fishPocket.signedIn { await app.fishPocket.signOut() }
            PrivacyConsent.shared.withdraw()
            withdrawing = false
        }
    }
}
