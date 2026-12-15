import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Combine

@MainActor
final class DeskPetTouches: ObservableObject  {
    @Published private(set) var revision = 0
    @Published private(set) var pressed = false

    func update(pressed: Bool) {
        self.pressed = pressed
        revision &+= 1
    }
}

extension EnvironmentValues {
    @Entry var deskPetTouches: DeskPetTouches? = nil
}

/// Watch touches without changing the response of buttons, scrolling, or pet dragging.
struct DeskPetTouchTracking: ViewModifier {
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled
    @AppStorage(PetDefaults.standby) private var standbyEnabled = true
    @StateObject private var touches = DeskPetTouches()

    func body(content: Content) -> some View {
        content
            .environment(\.deskPetTouches, touches)
            .background {
                if enabled && standbyEnabled {
                    DeskPetTouchProbe(touches: touches)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct DeskPetTouchProbe: UIViewRepresentable {
    @ObservedObject var touches: DeskPetTouches

    func makeUIView(context: Context) -> TouchHost {
        TouchHost(touches: touches)
    }

    func updateUIView(_ uiView: TouchHost, context: Context) {}

    static func dismantleUIView(_ uiView: TouchHost, coordinator: ()) {
        uiView.detach()
    }

    final class TouchHost: UIView {
        private let capture: TouchObserver

        init(touches: DeskPetTouches) {
            capture = TouchObserver(touches: touches)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(capture)
        }

        func detach() {
            capture.view?.removeGestureRecognizer(capture)
            capture.clear()
        }
    }

    private final class TouchObserver: UIGestureRecognizer {
        private weak var activity: DeskPetTouches?
        private var tracked: Set<UITouch> = []

        init(touches: DeskPetTouches) {
            activity = touches
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            tracked.formUnion(touches)
            activity?.update(pressed: true)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            end(touches)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            end(touches)
        }

        override func reset() {
            super.reset()
            clear()
        }

        func clear() {
            guard !tracked.isEmpty else { return }
            tracked.removeAll()
            activity?.update(pressed: false)
        }

        private func end(_ touches: Set<UITouch>) {
            tracked.subtract(touches)
            activity?.update(pressed: !tracked.isEmpty)
            if tracked.isEmpty { state = .failed }
        }
    }
}
