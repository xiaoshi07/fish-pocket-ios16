import SwiftUI

/// The confirmation before deleting for good (删除会话 in a conversation's menus, 已归档会话's 永久删除
/// and 全部永久删除, deleting a Bot, deleting a group chat): what goes, then the warning (`SessionDeletion.warning`) in a box of
/// its own, then 永久删除 and 取消. The app's own sheet, not an alert: in an alert the warning is a
/// line of grey small print under the message.
///
/// The deletion starts once the sheet is gone (`onDismiss`), not on the tap: the pages it is
/// shown on are sheets themselves and close when the deletion is done, and on iOS 17 and 18 a
/// sheet asked to close while the one over it is still closing stays open.
struct PermanentDeleteSheet: View {
    let title: Text
    let detail: Text
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            title
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            detail
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            warning
            VStack(spacing: 10) {
                Button("永久删除") {
                    confirm()
                    dismiss()
                }
                .buttonStyle(.capsule(.destructive))
                Button("取消") { dismiss() }
                    .buttonStyle(.capsule(.secondary))
            }
            .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 28, leading: 22, bottom: 22, trailing: 22))
        .fittedSheet()
        .fittedFormOnIPad()
    }

    /// The warning in the colours of a removal, set here in both appearances: the ink tint the
    /// app puts on everything is near white in dark mode.
    private var warning: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.removed)
                .accessibilityHidden(true)
            SessionDeletion.warning
                .foregroundStyle(Palette.removed)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(14)
        .background(Palette.removedBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.removed.opacity(0.3))
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Asks with a `PermanentDeleteSheet` while `isPresented`; `delete` runs once it is gone.
    func permanentDeleteConfirmation(isPresented: Binding<Bool>, title: Text, detail: Text,
                                     delete: @escaping () -> Void) -> some View {
        modifier(PermanentDeleteConfirmation(isPresented: isPresented, title: title, detail: detail, delete: delete))
    }

    /// Asks with a `PermanentDeleteSheet` for `item`; `delete` runs with it once the sheet is gone.
    func permanentDeleteConfirmation<Item: Identifiable>(item: Binding<Item?>, title: @escaping (Item) -> Text,
                                                         detail: @escaping (Item) -> Text,
                                                         delete: @escaping (Item) -> Void) -> some View {
        modifier(PermanentDeleteItemConfirmation(item: item, title: title, detail: detail, delete: delete))
    }

    /// On an iPad the form sheet takes the content's height (iOS 18 on; before, it is the
    /// system's height with the content at the top).
    @ViewBuilder fileprivate func fittedFormOnIPad() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            self
        }
    }
}

private struct PermanentDeleteConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let title: Text
    let detail: Text
    let delete: () -> Void
    @State private var confirmed = false

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            guard confirmed else { return }
            confirmed = false
            delete()
        }) {
            PermanentDeleteSheet(title: title, detail: detail) { confirmed = true }
        }
    }
}

private struct PermanentDeleteItemConfirmation<Item: Identifiable>: ViewModifier {
    @Binding var item: Item?
    let title: (Item) -> Text
    let detail: (Item) -> Text
    let delete: (Item) -> Void
    @State private var confirmed: Item?

    func body(content: Content) -> some View {
        content.sheet(item: $item, onDismiss: {
            guard let confirmed else { return }
            self.confirmed = nil
            delete(confirmed)
        }) { item in
            PermanentDeleteSheet(title: title(item), detail: detail(item)) { confirmed = item }
        }
    }
}
