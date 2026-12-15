import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Combine

enum PetActivity: Int, CaseIterable {
    case resting, thinking, playing, coding, searching, celebrating, waitingForApproval, standby

    var workshopName: String {
        switch self {
        case .resting: "resting"
        case .standby: "standby"
        case .thinking: "thinking"
        case .playing: "playing"
        case .coding: "coding"
        case .searching: "searching"
        case .celebrating: "celebrating"
        case .waitingForApproval: "waiting"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .resting: "休闲"
        case .standby: "待机动作"
        case .thinking: "思考"
        case .celebrating: "完成"
        case .waitingForApproval: "等你确认"
        case .playing: "娱乐"
        case .coding: "敲代码"
        case .searching: "搜索"
        }
    }

    init(call: ToolCall) {
        if ImageGenCard.tools.contains(call.displayName) || call.displayName == "send_voice_message" {
            self = .playing
            return
        }
        switch StepKind(tool: call.name) {
        case .webSearch, .webFetch, .search: self = .searching
        case .commands, .code, .edit, .write: self = .coding
        default: self = .resting
        }
    }
}

enum DeskPetStyle: Equatable {
    case kuroCat, custom(StoredDeskPet)

    static let builtIn: [Self] = [.kuroCat]

    var id: String {
        switch self {
        case .kuroCat: "kuroCat"
        case .custom(let pet): pet.id.uuidString
        }
    }

    @MainActor
    init?(id: String, library: DeskPetLibrary) {
        let styles = library.styles
        guard let selected = styles.first(where: { $0.id == id }) ?? styles.first else { return nil }
        self = selected
    }

    var usesKuroCat: Bool {
        switch self {
        case .kuroCat: true
        case .custom(let pet): pet.hasSkin
        }
    }

    func dimensions(for side: CGFloat) -> CGSize {
        guard case .custom(let pet) = self else { return CGSize(width: side, height: side) }
        let edge = CGFloat(max(pet.width, pet.height))
        return CGSize(width: side * CGFloat(pet.width) / edge, height: side * CGFloat(pet.height) / edge)
    }

    var title: Text {
        switch self {
        case .kuroCat: Text("KuroCat 小黑猫")
        case .custom(let pet): Text(verbatim: pet.name)
        }
    }

    @MainActor @ViewBuilder
    var thumbnail: some View {
        switch self {
        case .kuroCat:
            Image("DeskKuroCat-rest").resizable().scaledToFit()
        case .custom(let pet):
            CustomDeskPet(pet: pet, thumbnail: true).id(pet.id)
        }
    }

    @MainActor @ViewBuilder
    func sprite(activity: PetActivity, stroke: KuroCatStroke = KuroCatStroke(),
                dragPosition: CGPoint? = nil, usesWorkshopScene: Bool = false) -> some View {
        switch self {
        case .kuroCat:
            if usesWorkshopScene || DeskPetLibrary.shared.keyboard != nil {
                DraggableKuroCat(keyboard: DeskPetLibrary.shared.keyboard, activity: activity, stroke: stroke,
                                 dragPosition: dragPosition)
                    .transition(.identity)
            } else {
                KuroCatSprite(activity: activity, stroke: stroke).transition(.identity)
            }
        case .custom(let pet):
            if pet.hasSkin, let skin = DeskPetLibrary.shared.skinJSON(for: pet) {
                KuroWorkshopScene(skin: skin, keyboard: DeskPetLibrary.shared.keyboard,
                                  activity: activity.workshopName, stroke: stroke, dragPosition: dragPosition)
                    .id(pet.id).transition(.identity)
            } else {
                CustomDeskPet(pet: pet, standby: activity == .standby).id(pet.id).transition(.identity)
            }
        }
    }
}

/// Use the same animated rig throughout a conversation, including drag and landing.
private struct DraggableKuroCat: View {
    let keyboard: WorkshopKeyboard?
    let activity: PetActivity
    let stroke: KuroCatStroke
    let dragPosition: CGPoint?
    @State private var ready = false

    var body: some View {
        ZStack {
            if !ready {
                KuroCatSprite(activity: activity, stroke: stroke)
            }
            KuroWorkshopScene(skin: nil, keyboard: keyboard, activity: activity.workshopName, stroke: stroke,
                              dragPosition: dragPosition, onReady: { ready = $0 })
                .opacity(ready ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

enum PetDefaults {
    static let style = "dsh.deskPet.style"
    static let enabled = "dsh.deskPet.enabled"
    static let standby = "dsh.deskPet.standby"
    static let initialStyle = "kuroCat"
    /// On until the person turns it off in 探索 → 桌宠.
    static let initiallyEnabled = true
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabled) as? Bool ?? initiallyEnabled }
    @MainActor
    static var kuroCatSelected: Bool {
        let selected = UserDefaults.standard.string(forKey: style) ?? initialStyle
        return DeskPetStyle(id: selected, library: .shared)?.usesKuroCat == true
    }

    @MainActor
    static var kuroCatEnabled: Bool {
        isEnabled && kuroCatSelected
    }
    static let size = "dsh.deskPet.size"
    static let x = "dsh.deskPet.x"
    static let y = "dsh.deskPet.y"
    static let sizes = 44.0...176.0
    static let initialSize = 112.0
}

struct DeskPetObstacles: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func deskPetObstacle() -> some View {
        anchorPreference(key: DeskPetObstacles.self, value: .bounds) { [$0] }
    }
}

/// The pet over a conversation stays clear of the cards and chips marked as obstacles; the rows of
/// the timeline scroll, and it cannot step off them. So the timeline's foot leaves it room instead:
/// at the end of the timeline, the last reply, the line saying it is still thinking, a card with a
/// button to tap, all rise above where the pet rests. One per conversation page.
@MainActor
final class DeskPetRoom: ObservableObject  {
    /// The pet's visible part where it rests (not while dragged), in the window. Kept while the pet
    /// hides for a moment (a sheet over the composer, the app in the background): the rows would
    /// jump down and back. Nil when it does not fit.
    @Published var pet: CGRect?
    /// The top of the dock, in the window: where the timeline's visible part ends.
    @Published var floor: CGFloat?

    /// The room the timeline's foot leaves the pet, past the chips' own (`ConversationActivity.room`).
    /// Only for a pet resting at the foot, on the dock or on the chips, over the column the rows are
    /// in: on a wide page it can sit in the margin beside them, and one put up among the rows floats
    /// over them as they go by, as it would over any other place it is dragged to.
    func depth(chips: CGFloat, column: ClosedRange<CGFloat>?) -> CGFloat {
        guard let pet, let floor, !pet.isEmpty else { return 0 }
        if let column, pet.maxX <= column.lowerBound || pet.minX >= column.upperBound { return 0 }
        guard floor - pet.maxY <= chips + pet.height else { return 0 }
        // The rows keep their own bottom padding above it.
        return max(0, (floor - pet.minY).rounded(.up))
    }
}

/// Persist a fraction of the travel, and project it onto the nearest clear spot.
private struct PetBounds {
    let area: CGSize
    let dimensions: CGSize
    let obstacles: [CGRect]
    let footprint: CGRect
    private let inset: CGFloat = 8
    private var left: CGFloat { inset + dimensions.width / 2 }
    private var top: CGFloat { inset + dimensions.height / 2 }
    private var dx: CGFloat { max(0, area.width - 2 * left) }
    private var dy: CGFloat { max(0, area.height - 2 * top) }

    var fits: Bool { area.width >= 2 * left && area.height >= 2 * top }

    func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(left + dx, max(left, point.x)), y: min(top + dy, max(top, point.y)))
    }

    func center(x: Double, y: Double) -> CGPoint? {
        nearest(CGPoint(x: left + dx * CGFloat(x.isFinite ? x : 0),
                        y: top + dy * CGFloat(y.isFinite ? y : 1)))
    }

    func nearest(_ point: CGPoint) -> CGPoint? {
        let desired = clamp(point)
        let blocked = obstacles.filter { !$0.isEmpty }.map { obstacle in
            let gap: CGFloat = 2
            return CGRect(x: obstacle.minX - footprint.maxX * dimensions.width - gap,
                          y: obstacle.minY - footprint.maxY * dimensions.height - gap,
                          width: obstacle.width + footprint.width * dimensions.width + 2 * gap,
                          height: obstacle.height + footprint.height * dimensions.height + 2 * gap)
        }
        func isClear(_ point: CGPoint) -> Bool {
            !blocked.contains { point.x > $0.minX && point.x < $0.maxX && point.y > $0.minY && point.y < $0.maxY }
        }
        if isClear(desired) { return desired }
        let xs = [desired.x, left, left + dx] + blocked.flatMap { [$0.minX, $0.maxX] }
        let ys = [desired.y, top, top + dy] + blocked.flatMap { [$0.minY, $0.maxY] }
        func distance(_ point: CGPoint) -> CGFloat {
            let x = point.x - desired.x
            let y = point.y - desired.y
            return x * x + y * y
        }
        return xs.flatMap { x in ys.map { y in clamp(CGPoint(x: x, y: y)) } }
            .filter(isClear).min { distance($0) < distance($1) }
    }

    func fractions(at center: CGPoint, x: Double, y: Double) -> (Double, Double) {
        (dx > 0 ? Double((center.x - left) / dx) : x,
         dy > 0 ? Double((center.y - top) / dy) : y)
    }
}

private struct PetHitArea: Shape {
    let footprint: CGRect

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.midX + footprint.minX * rect.width,
                    y: rect.midY + footprint.minY * rect.height,
                    width: footprint.width * rect.width,
                    height: footprint.height * rect.height))
    }
}

struct DeskPetLayer: View {
    @ObservedObject var model: SessionModel
    let obstacles: [Anchor<CGRect>]
    let covered: Bool
    @ObservedObject var room: DeskPetRoom
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled
    @AppStorage(PetDefaults.style) private var style = PetDefaults.initialStyle

    var body: some View {
        if enabled && scenePhase == .active && !covered,
           let selected = DeskPetStyle(id: style, library: .shared) {
            ActiveDeskPet(model: model, obstacles: obstacles, style: selected, room: room)
        }
    }
}

private struct ActiveDeskPet: View {
    @ObservedObject var model: SessionModel
    let obstacles: [Anchor<CGRect>]
    let style: DeskPetStyle
    @ObservedObject var room: DeskPetRoom
    @EnvironmentObject private var app: AppModel
    @Environment(\.botTimeline) private var bot
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize
    @AppStorage(PetDefaults.x) private var x = 0.0
    @AppStorage(PetDefaults.y) private var y = 1.0
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var canvas
    @GestureState private var drag: Drag? = nil
    @State private var celebrating: Int?

    private struct Drag {
        let origin: CGPoint
        let translation: CGSize

        var target: CGPoint {
            CGPoint(x: origin.x + translation.width, y: origin.y + translation.height)
        }
    }

    private var waitingForUser: Bool {
        app.isWaiting(model.sessionId)
    }

    private var roomRelays: [RoomRelay] {
        guard bot?.room == true else { return [] }
        return model.items.compactMap { item in
            guard case .assistant(let turn, let blocks, _, _) = item,
                  let relay = RoomRelay(blocks: blocks) else { return nil }
            if let end = model.forkBoundary(turn: turn), end <= model.deskPetLiveAfter {
                // A round can still be speaking when its enclosing session is reopened.
                guard app.botTeam.relayRows[relay.call.id]?["active"].bool == true ||
                      app.botTeam.round(relay.call.id) != nil else { return nil }
            }
            return relay
        }
    }

    private var working: Bool {
        model.deskPetWorking || roomRelays.contains { relay in
            if let rows = app.botTeam.relayRows[relay.call.id] { return rows["active"].bool == true }
            return !relay.settled && app.botTeam.round(relay.call.id) != nil
        }
    }

    private var completion: Int? {
        guard !working, let seq = model.deskPetCompletion else { return nil }
        guard bot?.room == true else { return seq }
        guard let last = roomRelays.last, last.settled, !last.call.isError, !last.broken else { return nil }
        let replies = app.botTeam.replies(of: last)
        let incomplete = ["failed", "stopped", "missed", "cut"]
        guard replies.contains(where: { $0["kind"].isNull }),
              !replies.contains(where: { incomplete.contains($0["kind"].string ?? "") }) else { return nil }
        return seq
    }

    private var activity: PetActivity {
        if waitingForUser { return .waitingForApproval }
        guard working else {
            return celebrating != nil && celebrating == completion && drag == nil ? .celebrating : .resting
        }
        var calls: [AssistantBlock] = []
        if case .assistant(_, let blocks, _, nil)? = model.items.last(where: {
            if case .assistant = $0 { return true }
            return false
        }) { calls = blocks }
        return (calls + model.live).reduce(.thinking) { state, block in
            guard case .tool(let call) = block, !call.finished else { return state }
            let activity = PetActivity(call: call)
            return activity.rawValue > state.rawValue ? activity : state
        }
    }

    private func placement(in geometry: GeometryProxy, x: Double) -> (PetBounds, CGPoint)? {
        let unit = style.dimensions(for: 1)
        let available = min((geometry.size.width - 16) / unit.width, (geometry.size.height - 16) / unit.height)
        let preferred = size.isFinite ? min(max(size, PetDefaults.sizes.lowerBound), PetDefaults.sizes.upperBound) : PetDefaults.initialSize
        let side = min(available, CGFloat(preferred))
        let minimumSide: CGFloat = 28
        guard side >= minimumSide else { return nil }
        let blocked = obstacles.map { geometry[$0] }

        // The padded atlas is larger than its visible cat and keyboard across all poses.
        let footprint = style == .kuroCat
            ? CGRect(x: -0.34, y: -0.29, width: 0.68, height: 0.70)
            : CGRect(x: -0.5, y: -0.5, width: 1, height: 1)
        let candidates = [side] + Array(stride(from: (side / 4).rounded(.down) * 4, through: minimumSide, by: -4))
        for candidate in candidates {
            let bounds = PetBounds(area: geometry.size, dimensions: style.dimensions(for: candidate), obstacles: blocked, footprint: footprint)
            if bounds.fits, let center = bounds.center(x: x, y: y) {
                return (bounds, center)
            }
        }
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            let physicalX = layoutDirection == .rightToLeft ? 1 - x : x
            if let (bounds, origin) = placement(in: geometry, x: physicalX) {
                let current = activity
                let center = drag.map { bounds.clamp($0.target) } ?? origin
                let dragPosition = drag.map { gesture in
                    CGPoint(x: (center.x - gesture.origin.x) / bounds.dimensions.width,
                            y: (center.y - gesture.origin.y) / bounds.dimensions.height)
                }
                LiveDeskPet(style: style, activity: current, composer: model.composer,
                            dragPosition: dragPosition)
                    .frame(width: bounds.dimensions.width, height: bounds.dimensions.height)
                    .contentShape(PetHitArea(footprint: bounds.footprint))
                    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(canvas))
                        .updating($drag) { value, state, transaction in
                            transaction.animation = nil
                            state = Drag(origin: state?.origin ?? origin, translation: value.translation)
                        }
                        .onEnded { value in
                            let released = Drag(origin: drag?.origin ?? origin, translation: value.translation)
                            let fingerCenter = bounds.clamp(released.target)
                            guard let end = bounds.nearest(fingerCenter) else { return }
                            let (nextX, nextY) = bounds.fractions(at: end, x: physicalX, y: y)
                            withAnimation(reduceMotion || end == fingerCenter ? nil : .easeOut(duration: 0.18)) {
                                x = layoutDirection == .rightToLeft ? 1 - nextX : nextX
                                y = nextY
                            }
                        })
                    .contextMenu {
                        Section {
                            Button(action: close) { Label("关闭桌宠", systemImage: "eye.slash") }
                        } header: {
                            Text("可在「探索 → 桌宠」里重新打开")
                        }
                    } preview: {
                        style.thumbnail
                            .frame(width: bounds.dimensions.width, height: bounds.dimensions.height)
                            .padding(8)
                    }
                    .accessibilityLabel(Text("桌宠"))
                    .accessibilityValue(Text(current.title))
                    .accessibilityAction(named: Text("关闭桌宠"), close)
                    .position(center)
                // Where it rests, for the timeline's foot (`DeskPetRoom`): measured, so the window's
                // own offsets come with it. Not where a drag holds it, or the rows would follow the finger.
                let footprint = bounds.footprint
                Color.clear
                    .frame(width: footprint.width * bounds.dimensions.width, height: footprint.height * bounds.dimensions.height)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rest in
                        if room.pet != rest { room.pet = rest }
                    }
                    // The long press that opens the pet's menu (`contextMenu` above) gets a tap of feedback.
                    .background { PetPressFeel() }
                    .position(x: origin.x + footprint.midX * bounds.dimensions.width,
                              y: origin.y + footprint.midY * bounds.dimensions.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                Color.clear.onAppear { room.pet = nil }
            }
        }
        .coordinateSpace(name: canvas)
        .task(id: celebrationCandidate) {
            guard let seq = celebrationCandidate else { return }
            let inputRevision = model.composer.deskPetInputRevision
            // Allow queued work, approvals and typing to take precedence over the celebration.
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled, celebrationCandidate == seq, model.consumeDeskPetCompletion(seq),
                  inputRevision == model.composer.deskPetInputRevision else { return }
            celebrating = seq
            do { try await Task.sleep(for: .seconds(Double(KuroMotion.hop.frameCount) / PetAtlas.framesPerSecond)) } catch { return }
            if celebrating == seq { celebrating = nil }
        }
        .dshOnChangeValue(of: celebrationCandidate) { candidate in
            if candidate != celebrating { celebrating = nil }
        }
        .dshOnChangeValue(of: model.composer.deskPetInputRevision) { _ in
            celebrating = nil
        }
    }

    /// Long-pressing the pet offers to hide it; the switch in 探索 → 桌宠 brings it back.
    private func close() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { enabled = false }
    }

    private var celebrationCandidate: Int? {
        guard !waitingForUser, drag == nil else { return nil }
        return completion
    }
}

/// A tap of feedback when a finger rests on the pet long enough to open its menu. The menu is
/// SwiftUI's `contextMenu`, which says nothing when it opens (its items' `onAppear` runs only the
/// first time), and a long-press gesture beside it keeps the menu from opening. So this watches the
/// window's touches without taking them, like `DeskPetTouchTracking`, over the pet where it rests.
private struct PetPressFeel: UIViewRepresentable {
    func makeUIView(context: Context) -> Area { Area() }
    func updateUIView(_ uiView: Area, context: Context) {}

    static func dismantleUIView(_ uiView: Area, coordinator: ()) {
        uiView.detach()
    }

    final class Area: UIView {
        private lazy var watcher = PressWatcher(area: self)

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(watcher)
        }

        func detach() {
            watcher.view?.removeGestureRecognizer(watcher)
        }
    }

    private final class PressWatcher: UIGestureRecognizer {
        /// About when the system's long press opens a context menu.
        private static let hold: Duration = .milliseconds(500)
        private static let slop: CGFloat = 10
        private weak var area: UIView?
        private var start: CGPoint?
        private var timer: Task<Void, Never>?

        init(area: UIView) {
            self.area = area
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let area, start == nil, event.allTouches?.count == 1, let touch = touches.first,
                  area.bounds.contains(touch.location(in: area)) else { return giveUp() }
            start = touch.location(in: nil)
            timer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: Self.hold) } catch { return }
                guard let self, self.start != nil else { return }
                Haptics.firm()
                self.giveUp()
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let start, let touch = touches.first else { return }
            let now = touch.location(in: nil)
            if hypot(now.x - start.x, now.y - start.y) > Self.slop { giveUp() }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { giveUp() }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { giveUp() }

        override func reset() {
            super.reset()
            timer?.cancel()
            timer = nil
            start = nil
        }

        private func giveUp() {
            timer?.cancel()
            timer = nil
            start = nil
            if state == .possible { state = .failed }
        }
    }
}

private struct CustomDeskPet: View {
    let pet: StoredDeskPet
    var thumbnail = false
    var standby = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?

    var body: some View {
        Color.clear.overlay {
            if let image {
                let breathing = standby && !reduceMotion
                TimelineView(.animation(minimumInterval: 1.0 / 8, paused: !breathing)) { tick in
                    let breath = breathing ? 0.98 + 0.02 * cos(tick.date.timeIntervalSinceReferenceDate * 2) : 1
                    Picture(image: image, contentMode: .fit).scaleEffect(x: 1, y: CGFloat(breath), anchor: .bottom)
                }
            }
        }
        .task(id: pet.imageRevision ?? pet.id) {
            let url = DeskPetLibrary.shared.imageURL(for: pet)
            let preview = thumbnail
            let picture = await Task.detached(priority: .userInitiated) {
                DeskPetLibrary.picture(at: url, thumbnail: preview)
            }.value
            if !Task.isCancelled { image = picture }
        }
    }
}

private struct PetAtlas: View {
    static let framesPerSecond = 24.0
    let asset: String
    let frameCount: Int
    let start: Date
    let repeats: Bool
    var key: KuroCatKey? = nil
    var refreshRate = PetAtlas.framesPerSecond

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / refreshRate)) { tick in
            let elapsed = max(0, tick.date.timeIntervalSince(start)) * Self.framesPerSecond
            let phase = repeats ? elapsed.truncatingRemainder(dividingBy: Double(frameCount)) : elapsed
            let frame = Int(min(Double(frameCount - 1), phase))
            Canvas { context, size in
                let side = min(size.width, size.height)
                let viewport = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2,
                                      width: side, height: side)
                let columns = key.map { KuroCatKey.rows[$0.row].count } ?? Int(ceil(sqrt(Double(frameCount))))
                let rows = key == nil ? (frameCount + columns - 1) / columns : frameCount
                let column = key?.slot ?? frame % columns
                let row = key == nil ? frame / columns : frame
                let atlas = CGRect(x: viewport.minX - CGFloat(column) * side,
                                   y: viewport.minY - CGFloat(row) * side,
                                   width: CGFloat(columns) * side,
                                   height: CGFloat(rows) * side)
                var clipped = context
                clipped.clip(to: Path(viewport))
                let spriteSheet = clipped.resolve(Image(asset).interpolation(.high))
                clipped.draw(spriteSheet, in: atlas)
            }
        }
    }
}

/// The timer belongs to the visible pet. Its identity changes whenever it must wake or rearm.
private struct LiveDeskPet: View {
    private struct IdleInput: Equatable {
        let style: String
        let touch: Int
        let input: Int
    }

    let style: DeskPetStyle
    let activity: PetActivity
    @ObservedObject var composer: ComposerModel
    var dragPosition: CGPoint?
    @Environment(\.deskPetTouches) private var touches
    @AppStorage(PetDefaults.standby) private var standbyEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var standingBy: IdleInput?

    private var idleInput: IdleInput? {
        guard standbyEnabled, !reduceMotion, scenePhase == .active,
              activity == .resting, dragPosition == nil, touches?.pressed != true else { return nil }
        return IdleInput(style: style.id, touch: touches?.revision ?? 0, input: composer.deskPetInputRevision)
    }

    var body: some View {
        let input = idleInput
        let current = input != nil && standingBy == input ? PetActivity.standby : activity
        style.sprite(activity: current, stroke: composer.kuroCatStroke,
                     dragPosition: dragPosition, usesWorkshopScene: true)
            .task(id: input) {
                guard !Task.isCancelled else { return }
                standingBy = nil
                guard let input else { return }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard !Task.isCancelled, idleInput == input else { return }
                standingBy = input
            }
    }
}

struct DraftDeskPet: View {
    @ObservedObject var composer: ComposerModel
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled
    @AppStorage(PetDefaults.style) private var style = PetDefaults.initialStyle
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize

    var body: some View {
        if enabled, let selected = DeskPetStyle(id: style, library: .shared) {
            LiveDeskPet(style: selected, activity: .resting, composer: composer)
                .frame(width: CGFloat(min(size, 72)), height: CGFloat(min(size, 72)))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 12)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

private enum KuroMotion: String {
    case idle, left, right, think, search, hop

    var frameCount: Int {
        switch self {
        case .left, .right: 10
        case .idle, .think, .search: 36
        case .hop: 25
        }
    }
}

private struct KuroCatSprite: View {
    let activity: PetActivity
    let stroke: KuroCatStroke
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var tap: KuroCatKey?
    @State private var tapStart = Date()

    private var canAnimate: Bool { !reduceMotion && scenePhase == .active }

    var body: some View {
        Group {
            if !canAnimate {
                Image("DeskKuroCat-rest").resizable().interpolation(.high).scaledToFit()
            } else if let tap {
                PetAtlas(asset: "DeskKuroCat-keys-\(tap.row)", frameCount: KuroCatKey.frames,
                         start: tapStart, repeats: false, key: tap)
            } else if activity == .resting || activity == .waitingForApproval {
                Image("DeskKuroCat-rest").resizable().interpolation(.high).scaledToFit()
            } else {
                KuroCatActivity(activity: activity).id(activity)
            }
        }
        .overlay {
            GeometryReader { geometry in
                if canAnimate, let tap {
                    let side = min(geometry.size.width, geometry.size.height)
                    Text(verbatim: tap.label)
                        .font(.system(size: min(10, side * 0.22), weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Palette.ink)
                        .frame(width: side * 0.34, height: side * 0.24)
                        .background(Palette.field, in: RoundedRectangle(cornerRadius: 4))
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.stroke) }
                        .position(x: geometry.size.width / 2 + side * 0.17, y: geometry.size.height / 2 - side * 0.17)
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .dshOnChangeValue(of: stroke.revision) { _ in
            guard canAnimate, let key = stroke.recentKey else { return }
            tap = key
            tapStart = Date()
        }
        .dshOnChangeValue(of: canAnimate) { _ in
            if !canAnimate { tap = nil }
        }
        .task(id: tapStart) {
            guard tap != nil else { return }
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            guard !Task.isCancelled else { return }
            tap = nil
        }
    }
}

private struct KuroCatActivity: View {
    let activity: PetActivity
    @State private var start = Date()

    private var motion: KuroMotion {
        switch activity {
        case .resting, .standby, .waitingForApproval: .idle
        case .thinking: .think
        case .coding: .left
        case .searching: .search
        case .playing, .celebrating: .hop
        }
    }

    var body: some View {
        PetAtlas(asset: "DeskKuroCat-\(motion.rawValue)", frameCount: motion.frameCount,
                 start: start, repeats: activity != .celebrating,
                 refreshRate: activity == .standby ? 8 : PetAtlas.framesPerSecond)
    }
}
