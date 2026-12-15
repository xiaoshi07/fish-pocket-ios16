import AppIntents
import SwiftUI
import WidgetKit

/// A Mini App in Control Center, on the Lock Screen or on the Action button (iOS 18). Each control
/// opens the app picked for it when it was added, so a few of them open a few apps. The control
/// shows the app's current name; with the app gone, or none picked, it shows Mini Apps and opens
/// that page instead of some other app.
@available(iOS 18.0, *)
struct MiniAppControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: MiniAppCatalog.controlKind, provider: MiniAppControlProvider()) { app in
            ControlWidgetButton(action: ControlLinkIntent(app.map { .app($0.id) } ?? .miniApps)) {
                Label {
                    app.map { Text(verbatim: $0.name) } ?? Text("Mini Apps")
                } icon: {
                    // The pinned Mini App's tab icon: a control shows symbols only, not the app's own icon.
                    Image("fp.miniapp")
                }
            }
        }
        .displayName("Mini App")
        .description("点一下打开选好的 Mini App。")
        .promptsForUserConfiguration()
    }
}

/// Which Mini App a control opens.
@available(iOS 18.0, *)
struct MiniAppControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "打开 Mini App"

    @Parameter(title: "Mini App")
    var app: MiniAppEntity?

    init() {}
}

/// The picked app as the list the app last wrote has it: nil when it is gone or none was picked.
@available(iOS 18.0, *)
struct MiniAppControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: MiniAppControlConfiguration) -> MiniAppSummary? {
        picked(configuration)
    }

    func currentValue(configuration: MiniAppControlConfiguration) async throws -> MiniAppSummary? {
        picked(configuration)
    }

    private func picked(_ configuration: MiniAppControlConfiguration) -> MiniAppSummary? {
        guard let id = configuration.app?.id else { return nil }
        return MiniAppCatalog.read().first { $0.id == id }
    }
}
