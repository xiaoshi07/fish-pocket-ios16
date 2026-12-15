import AppIntents
import SwiftUI
import WidgetKit

/// The 网页版 in Control Center, on the Lock Screen or on the Action button (iOS 18).
@available(iOS 18.0, *)
struct WebControl: ControlWidget {
    static let kind = "DshWebControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenWebIntent()) {
                Label("DeepSeek 官方网页", systemImage: "globe")
            }
        }
        .displayName("DeepSeek 官方网页")
        .description("点一下就打开 DeepSeek 官方网页。")
    }
}
