import SwiftUI
import AVFoundation
import EventKit
import Combine

// MARK: - iOS 16 兼容层
// fish-pocket 原版部署目标为 iOS 17.0，使用了若干 iOS 17+ 才有的 SwiftUI API。
// 本文件提供 iOS 16 可用的等价实现/包装，供 App、LiveActivity、ShareExtension 共用。

/// `ScrollBounceBehavior` 的 iOS 16 占位类型。
/// iOS 16.4 起系统提供 `.scrollBounceBehavior(_:axes:)`；iOS 16.0–16.3 上退化为无操作。
enum DshScrollBounceBehavior {
    case automatic
    case always
    case basedOnSize
}

extension View {
    @ViewBuilder
    func dshScrollBounceBehavior(_ behavior: DshScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View {
        if #available(iOS 16.4, *) {
            switch behavior {
            case .automatic:
                self.scrollBounceBehavior(.automatic, axes: axes)
            case .always:
                self.scrollBounceBehavior(.always, axes: axes)
            case .basedOnSize:
                self.scrollBounceBehavior(.basedOnSize, axes: axes)
            }
        } else {
            self
        }
    }
}

// MARK: - ContentUnavailableView (iOS 17+) 兼容实现

/// 仅在本模块内遮蔽 SwiftUI 的 iOS 17 `ContentUnavailableView`，提供 iOS 16 的等价外观。
struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View {
    private let label: Label
    private let description: Description
    private let actions: Actions

    init(@ViewBuilder label: () -> Label,
         @ViewBuilder description: () -> Description = { EmptyView() },
         @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.label = label()
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            label
            description
                .foregroundStyle(.secondary)
            actions
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CUVTitleLabel: View {
    let title: Text
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            title
                .font(.title3.weight(.semibold))
        }
    }
}

extension ContentUnavailableView where Label == CUVTitleLabel, Description == Text?, Actions == EmptyView {
    init(_ titleKey: LocalizedStringKey, systemImage: String, description: Text? = nil) {
        self.init(label: {
            CUVTitleLabel(title: Text(titleKey), systemImage: systemImage)
        }, description: {
            if let description { description }
        })
    }

    init<S: StringProtocol>(_ title: S, systemImage: String, description: Text? = nil) {
        self.init(label: {
            CUVTitleLabel(title: Text(verbatim: String(title)), systemImage: systemImage)
        }, description: {
            if let description { description }
        })
    }
}

struct CUVSearchLabel: View {
    let text: String?

    var body: some View {
        CUVTitleLabel(title: Text(verbatim: "No Results"), systemImage: "magnifyingglass")
    }
}

extension ContentUnavailableView where Label == CUVSearchLabel, Description == Text?, Actions == EmptyView {
    static func search(text: String? = nil) -> ContentUnavailableView<CUVSearchLabel, Text?, EmptyView> {
        ContentUnavailableView<CUVSearchLabel, Text?, EmptyView>(
            label: { CUVSearchLabel(text: text) },
            description: {
                if let text {
                    Text("No results for \"\(text)\"")
                }
            }
        )
    }
}


// MARK: - iOS 16 可选 Observable 对象包装（@State 持有 Optional 模型）

/// 内部盒子：持有一个可选的 ObservableObject，并把它（以及自身）的变化转发给 SwiftUI。
final class ObservedBox<Object: ObservableObject>: ObservableObject {
    @Published private(set) var object: Object?
    private var cancellable: AnyCancellable?

    init(_ object: Object? = nil) {
        self.object = object
        watch()
    }

    func set(_ object: Object?) {
        guard self.object !== object else { return }
        self.object = object
        watch()
    }

    private func watch() {
        cancellable = object?.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

/// 替代 iOS 17 中 `@State` 持有 `Optional<Observable>` 的写法：
/// 视图内用 `@OptionalObservedObject private var model: Model? = nil`，
/// 读取 `model` 即可，赋值（含置 nil）后视图会随对象变化刷新。
@propertyWrapper
struct OptionalObservedObject<Object: ObservableObject>: DynamicProperty {
    @StateObject private var box: ObservedBox<Object>

    init(wrappedValue: Object? = nil) {
        _box = StateObject(wrappedValue: ObservedBox<Object>(wrappedValue))
    }

    var wrappedValue: Object? {
        get { box.object }
        nonmutating set { box.set(newValue) }
    }
}


// MARK: - 子对象变化转发（iOS 16 ObservableObject 兼容）

/// iOS 16 没有 @Observable 的细粒度追踪：父模型调用本函数，把子模型的变化转发到
/// 父模型的 objectWillChange，让只观察父模型的视图也能随子模型刷新。
func dshForwardChildChanges<Parent: ObservableObject, Child: ObservableObject>(
    from child: Child, to parent: Parent, storage: inout [AnyCancellable]
) where Parent.ObjectWillChangePublisher == ObservableObjectPublisher {
    child.objectWillChange.sink { [weak parent] _ in
        parent?.objectWillChange.send()
    }.store(in: &storage)
}


// MARK: - onChange 兼容（iOS 17 的 onChange(of:initial:_:) -> iOS 16 的 onChange(of:perform:)）

extension View {
    /// 回调收到 (旧值, 新值)，对应 iOS 17 的 `onChange(of:) { old, new in }`。
    func dshOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> some View {
        modifier(DshOnChangeModifier(value: value, initial: initial, action: action))
    }

    /// 只关心新值，并在首次出现时也触发一次，对应 iOS 17 的 `onChange(of:initial:true)`。
    func dshOnChangeInitial<V: Equatable>(of value: V, _ action: @escaping (V) -> Void) -> some View {
        modifier(DshOnChangeInitialModifier(value: value, action: action))
    }
}

private struct DshOnChangeModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: (V, V) -> Void
    @State private var previous: V?
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !appeared else { return }
                appeared = true
                if initial { action(value, value) }
                previous = value
            }
            .onChange(of: value, perform: { newValue in
                let old = previous ?? newValue
                previous = newValue
                action(old, newValue)
            })
    }
}

private struct DshOnChangeInitialModifier<V: Equatable>: ViewModifier {
    let value: V
    let action: (V) -> Void
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !appeared else { return }
                appeared = true
                action(value)
            }
            .onChange(of: value, perform: { newValue in
                action(newValue)
            })
    }
}


// MARK: - 持续观察兼容（替代 withObservationTracking）

extension ObservableObject where Self.ObjectWillChangePublisher == ObservableObjectPublisher {
    /// 订阅 `objectWillChange`，返回可取消句柄。iOS 16 下用它替代 `withObservationTracking`。
    func dshWillChange(_ handler: @escaping () -> Void) -> AnyCancellable {
        objectWillChange.sink { _ in handler() }
    }
}


// MARK: - @Bindable 局部绑定替代

/// 为 ObservableObject 的某个可写属性生成 Binding（替代 iOS 17 的 `@Bindable var x = ...; $x.foo`）。
func dshBinding<Object: ObservableObject, Value>(_ object: Object, _ keyPath: ReferenceWritableKeyPath<Object, Value>) -> Binding<Value> {
    Binding(get: { object[keyPath: keyPath] }, set: { object[keyPath: keyPath] = $0 })
}


// MARK: - iOS 16.4 / 17 修饰符兼容（部署目标 16.0）

extension View {
    @ViewBuilder func dshScrollClipDisabled() -> some View {
        if #available(iOS 17.0, *) { self.scrollClipDisabled() } else { self }
    }

    @ViewBuilder func dshPresentationCornerRadius(_ radius: CGFloat) -> some View {
        if #available(iOS 16.4, *) { self.presentationCornerRadius(radius) } else { self }
    }

    @ViewBuilder func dshPresentationBackground<S: ShapeStyle>(_ style: S) -> some View {
        if #available(iOS 16.4, *) { self.presentationBackground(style) } else { self }
    }

    @ViewBuilder func dshPresentationBackgroundInteraction(_ enabled: Bool, height: CGFloat) -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackgroundInteraction(enabled ? .enabled(upThrough: .height(height)) : .disabled)
        } else {
            self
        }
    }

    @ViewBuilder func dshPresentationCompactAdaptationPopover() -> some View {
        if #available(iOS 16.4, *) { self.presentationCompactAdaptation(.popover) } else { self }
    }
}

// MARK: - 麦克风权限（iOS 16 用 AVAudioSession，iOS 17+ 用 AVAudioApplication）

func dshRecordPermission() -> AVAudioSession.RecordPermission {
    if #available(iOS 17.0, *) {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined: return .undetermined
        @unknown default: return .undetermined
        }
    }
    return AVAudioSession.sharedInstance().recordPermission
}

func dshRequestRecordPermission() async -> Bool {
    if #available(iOS 17.0, *) {
        return await AVAudioApplication.requestRecordPermission()
    }
    return await withCheckedContinuation { continuation in
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            continuation.resume(returning: granted)
        }
    }
}


// MARK: - iOS 17 navigationDestination(item:) / scrollIndicatorsFlash 兼容

extension View {
    /// iOS 16 兼容：`navigationDestination(item:)`（iOS 17）用 `isPresented:` 实现。
    func dshNavigationDestination<Item, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        modifier(DshNavDestinationItemModifier(item: item, destination: destination))
    }

    @ViewBuilder func dshScrollIndicatorsFlash(onAppear: Bool) -> some View {
        if #available(iOS 17.0, *) {
            self.scrollIndicatorsFlash(onAppear: onAppear)
        } else {
            self
        }
    }
}

private struct DshNavDestinationItemModifier<Item, Destination: View>: ViewModifier {
    @Binding var item: Item?
    let destination: (Item) -> Destination

    func body(content: Content) -> some View {
        content.navigationDestination(isPresented: Binding(
            get: { item != nil },
            set: { if !$0 { item = nil } }
        )) {
            if let item {
                destination(item)
            }
        }
    }
}

// MARK: - EventKit 写权限（iOS 16 用 requestAccess(to:)，iOS 17+ 用 requestWriteOnlyAccessToEvents）

func dshRequestEventWriteAccess() async -> Bool {
    if #available(iOS 17.0, *) {
        return (try? await EKEventStore().requestWriteOnlyAccessToEvents()) == true
    }
    return await withCheckedContinuation { continuation in
        EKEventStore().requestAccess(to: .event) { granted, _ in
            continuation.resume(returning: granted)
        }
    }
}


// MARK: - onChange(of:) 单值兼容（iOS 16 旧 API perform: 形式）

extension View {
    /// 单参新值回调（对应 iOS 17 的 `onChange(of:) { newValue in }`，内部用 iOS 16 的 perform: 形式）。
    func dshOnChangeValue<V: Equatable>(of value: V, _ action: @escaping (V) -> Void) -> some View {
        modifier(DshOnChangeValueModifier(value: value, action: action))
    }
}

private struct DshOnChangeValueModifier<V: Equatable>: ViewModifier {
    let value: V
    let action: (V) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: value, perform: { newValue in action(newValue) })
    }
}
