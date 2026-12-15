import SwiftUI

/// In place of a message the Fish Pocket service refused under its content safety review: the
/// message is not shown, only that it cannot be handled under the rules, in words that pass no
/// judgment on what it said. `name` is the Bot whose answer was a refusal,
/// in a group chat; nil for the user's own message.
struct ModeratedNotice: View {
    var name: String?

    var body: some View {
        Label {
            if let name {
                Text("\(name)没有回复：根据相关规定，无法处理这类消息")
            } else {
                Text("很抱歉，根据相关规定，无法处理这类消息")
            }
        } icon: {
            Image(systemName: "trash")
        }
        .font(.footnote)
        .foregroundStyle(Palette.secondary)
        .frame(maxWidth: .infinity, alignment: name == nil ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }
}
