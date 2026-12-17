import Logging
import MetalKit
import NewtonCore
import Synchronization
import TributariesUI

/// Draws the fractal into an `MTKView` every display frame: one triangle that
/// covers the view, with all the work in the fragment shader.
@MainActor
final class Renderer: NSObject, MTKViewDelegate {
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let state: NewtonState

    private static let logger = Logger(label: "newton.metal")

    /// Nil if there's no GPU or the shader doesn't compile.
    init?(state: NewtonState, pixelFormat: MTLPixelFormat) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            Self.logger.error("No Metal device")
            return nil
        }
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "newtonVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "newtonFragment")
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            Self.logger.error("Couldn't build the shader: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        self.state = state
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let bounds = view.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let (roots, settings, transform, colors) = state.frame()

        // Size the drawable ourselves, for resolution_scale.
        let wanted = CGSize(
            width: max(1, (bounds.width * contentScale(of: view) * settings.resolutionScale).rounded()),
            height: max(1, (bounds.height * contentScale(of: view) * settings.resolutionScale).rounded())
        )
        if view.drawableSize != wanted { view.drawableSize = wanted }

        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }

        let viewport = Viewport(home: settings.view, width: bounds.width, height: bounds.height)
        let pointsPerPixel = SIMD2<Double>(bounds.width / wanted.width, bounds.height / wanted.height)
        var inputs = frameInputs(
            settings: settings,
            roots: roots,
            colors: { colors[$0] ?? [1, 1, 1] },
            pixelToPlane: { pixel in
                let point = pixel * pointsPerPixel
                let content = transform.invert(CGPoint(x: point.x, y: point.y))
                return viewport.plane(at: [content.x, content.y])
            },
            rootRadiusPixels: 5 / pointsPerPixel.x
        )
        // Metal needs a buffer even when there are no roots.
        if inputs.roots.isEmpty {
            inputs.roots = [.zero]
            inputs.colors = [.zero]
        }

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&inputs.params, length: MemoryLayout<NewtonParams>.stride, index: 0)
        inputs.roots.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        inputs.colors.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        state.framesDrawn.add(1, ordering: .relaxed)
    }

    private func contentScale(of view: MTKView) -> CGFloat {
        #if os(macOS)
        view.window?.backingScaleFactor ?? 2
        #else
        view.contentScaleFactor
        #endif
    }
}
