import NewtonCore
import SwiftUI
import TributariesUI

/// The fractal, with drag or trackpad scroll to pan, pinch or a mouse wheel to
/// zoom about the pointer, and
/// double-click or double-tap to go back to the home view.
public struct NewtonView: View {
    let id: String
    let state: NewtonState
    /// If set, a click or tap gives the plane point under it, as the demo uses
    /// to place roots.
    var onTap: ((SIMD2<Double>) -> Void)?

    public init(id: String, state: NewtonState, onTap: ((SIMD2<Double>) -> Void)? = nil) {
        self.id = id
        self.state = state
        self.onTap = onTap
    }

    private var transform: Binding<ViewTransform> {
        Binding(get: { state.transform }, set: { state.transform = $0 })
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                MetalView(state: state)
                Color.clear
                    .contentShape(Rectangle())
                    .viewTransformGestures(transform, options: .init(rotate: false))
                    .onTapGesture(coordinateSpace: .local) { point in
                        guard let onTap else { return }
                        let settings = state.settings
                        let content = state.transform.invert(point)
                        let viewport = Viewport(home: settings.view, width: geometry.size.width, height: geometry.size.height)
                        onTap(viewport.plane(at: [content.x, content.y]))
                    }
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if !state.isRunning {
                        Text("\(id) · paused").font(.caption).foregroundStyle(.gray).padding(8)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .background(.black)
    }
}
