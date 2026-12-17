import MetalKit
import SwiftUI

/// An `MTKView` that draws a `NewtonState` every display frame. It takes no
/// input: the SwiftUI view in front of it has the gestures.
struct MetalView {
    let state: NewtonState

    final class Coordinator {
        var renderer: Renderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    private func makeView(_ coordinator: Coordinator) -> MTKView {
        let view = PassiveMTKView()
        view.colorPixelFormat = .bgra8Unorm
        view.autoResizeDrawable = false
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
        if let renderer = Renderer(state: state, pixelFormat: view.colorPixelFormat) {
            view.device = renderer.device
            view.delegate = renderer
            coordinator.renderer = renderer
        }
        return view
    }
}

#if os(macOS)
extension MetalView: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView { makeView(context.coordinator) }
    func updateNSView(_ view: MTKView, context: Context) {}
    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
        coordinator.renderer = nil
    }
}

/// Clicks and drags go to the SwiftUI view in front.
final class PassiveMTKView: MTKView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#else
extension MetalView: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView {
        let view = makeView(context.coordinator)
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {}
    static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
        coordinator.renderer = nil
    }
}

typealias PassiveMTKView = MTKView
#endif
