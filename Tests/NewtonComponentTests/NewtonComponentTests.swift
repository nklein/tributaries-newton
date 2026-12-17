import Metal
import NewtonCore
import Testing
import TributariesKit
import TributariesUI

@testable import NewtonComponent

private func config(_ text: String = "{}") throws -> [String: JSONValue] {
    try parseConfig(schema: schema, text: text)
}

struct ConfigurationTests {
    @Test func theSchemaIsOneTheKitCanEnforce() throws {
        try checkSchema(schema)
    }

    @Test func defaultsMatchTheCore() throws {
        #expect(try settings(from: try config()) == NewtonSettings())
        // GetConfiguration shows every default, the view's edges included.
        let filled = try config()
        #expect(filled["view"] == ["x_min": -1.25, "x_max": 1.25, "y_min": -1.25, "y_max": 1.25])
        #expect(filled["shading"] == "smooth")
        #expect(filled["background"] == "#000000")
    }

    @Test func readsEverySetting() throws {
        let s = try settings(from: try config("""
            {"view": {"x_min": -2, "x_max": 3, "y_min": 0, "y_max": 1}, "max_iterations": 12,
             "tolerance": 0.01, "max_roots": 5, "shading": "flat", "background": "#ff0000",
             "show_roots": false, "resolution_scale": 0.5}
            """))
        #expect(s.view == ViewRect(xMin: -2, xMax: 3, yMin: 0, yMax: 1))
        #expect(s.maxIterations == 12 && s.tolerance == 0.01 && s.maxRoots == 5)
        #expect(s.shading == .flat && s.background == [1, 0, 0] && !s.showRoots && s.resolutionScale == 0.5)
    }

    @Test func aPartialViewKeepsTheOtherEdges() throws {
        #expect(try settings(from: try config("{\"view\": {\"x_max\": 4}}")).view
            == ViewRect(xMin: -1.25, xMax: 4, yMin: -1.25, yMax: 1.25))
    }

    @Test(arguments: [
        "{\"view\": {\"x_min\": 1, \"x_max\": 1}}",
        "{\"view\": {\"y_min\": 2}}",
        "{\"background\": \"black\"}",
        "{\"background\": \"#00000\"}",
    ])
    func rejectsWhatTheSchemaCantCheck(text: String) throws {
        #expect(throws: ConfigError.self) { try settings(from: try config(text)) }
    }

    @Test(arguments: [
        "{\"max_iterations\": 0}", "{\"max_iterations\": 2.5}", "{\"tolerance\": 1}", "{\"max_roots\": 65}",
        "{\"shading\": \"glossy\"}", "{\"resolution_scale\": 3}", "{\"view\": {\"z_min\": 0}}", "{\"colour\": 1}",
    ])
    func theSchemaRejectsTheRest(text: String) {
        #expect(throws: ConfigError.self) { try config(text) }
    }
}

struct SinkTests {
    private func frame(_ entries: [String: [Double]]) -> Snapshot {
        Snapshot(seq: 1, time: 0, entries: Dictionary(uniqueKeysWithValues: entries.map { (.single($0.key), $0.value) }))
    }

    @Test func peopleComeAndGo() {
        let sink = NewtonSink(id: "newton-fractal#1")
        sink.runStateChanged(.running)
        sink.receive(frame(["w2": [0.5, 0.25], "d1": [-1, 0]]))
        #expect(sink.state.frame().roots == [Root(id: "d1", x: -1, y: 0), Root(id: "w2", x: 0.5, y: 0.25)])
        sink.receive(frame(["w2": [0.5, 0.3]]))
        #expect(sink.state.frame().roots.map(\.id) == ["w2"])
        sink.receive(frame([:]))
        #expect(sink.state.frame().roots.isEmpty)
    }

    @Test func pausedHoldsStill() {
        let sink = NewtonSink(id: "n")
        sink.runStateChanged(.running)
        sink.receive(frame(["a": [0, 0]]))
        sink.runStateChanged(.paused)
        sink.receive(frame(["b": [1, 1]]))
        #expect(sink.state.frame().roots.map(\.id) == ["a"])
        sink.runStateChanged(.running)
        #expect(sink.state.frame().roots.map(\.id) == ["b"])
    }

    @Test func resetClearsTheRootsAndGoesHome() {
        let sink = NewtonSink(id: "n")
        sink.runStateChanged(.running)
        sink.receive(frame(["a": [0, 0]]))
        sink.state.transform = ViewTransform(scale: 4)
        _ = sink.state.frame()
        sink.reset()
        let after = sink.state.frame()
        #expect(after.roots.isEmpty && after.transform == .identity && after.colors.isEmpty)
    }

    @Test func aNewHomeViewGoesHomeButOtherSettingsDont() throws {
        let sink = NewtonSink(id: "n")
        sink.state.transform = ViewTransform(scale: 4)
        try sink.configure(try config("{\"max_iterations\": 10}"))
        #expect(sink.state.transform.scale == 4)
        try sink.configure(try config("{\"view\": {\"x_min\": -3}}"))
        #expect(sink.state.transform == .identity)
    }

    @Test func colorsComeFromIDColor() {
        let sink = NewtonSink(id: "n")
        sink.runStateChanged(.running)
        sink.receive(frame(["d1": [0, 0]]))
        let c = IDColor.rgb(for: "d1")
        #expect(sink.state.frame().colors["d1"] == [c.red, c.green, c.blue])
    }

    @Test func drawsOnlyMaxRoots() throws {
        let sink = NewtonSink(id: "n")
        try sink.configure(try config("{\"max_roots\": 2}"))
        sink.runStateChanged(.running)
        sink.receive(frame(["c": [0, 0], "a": [1, 0], "b": [2, 0]]))
        #expect(sink.state.frame().roots.map(\.id) == ["a", "b"])
    }
}

@MainActor
final class RecordingSurfaces: SurfaceHost {
    var shown: [String: Surface.Role] = [:]
    func show(_ surface: Surface) { shown[surface.id] = surface.role }
    func remove(id: String) { shown[id] = nil }
}

@MainActor
struct SurfaceTests {
    @Test func anInstanceShowsItsViewUntilItExits() async throws {
        let surfaces = RecordingSurfaces()
        let spec = makeNewtonSpec(surfaces: surfaces)
        #expect(spec.name == "newton-fractal")
        #expect(spec.input == PortSpec(.single, 2))
        #expect(spec.output == nil && spec.maxInstances == nil && spec.upstreams == nil)
        let behavior = await spec.make("newton-fractal#1")
        #expect(surfaces.shown == ["newton-fractal#1": .content])
        await behavior.component.exit()
        #expect(surfaces.shown.isEmpty)
    }
}

/// Runs the real shader offscreen and compares it with `newtonBasin`, the same
/// method on the CPU in Double.
struct ShaderTests {
    let size = 48

    private func render(_ inputs: FrameInputs) throws -> [UInt8] {
        let device = try #require(MTLCreateSystemDefaultDevice(), "no Metal device")
        let library = try device.makeLibrary(source: shaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "newtonVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "newtonFragment")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false
        )
        textureDescriptor.usage = [.renderTarget]
        textureDescriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: textureDescriptor))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        let commands = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        var params = inputs.params
        let roots = inputs.roots.isEmpty ? [SIMD2<Float>.zero] : inputs.roots
        let colors = inputs.colors.isEmpty ? [SIMD4<Float>.zero] : inputs.colors
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&params, length: MemoryLayout<NewtonParams>.stride, index: 0)
        roots.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        colors.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()

        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return pixels
    }

    private func pixelToPlane(_ p: SIMD2<Double>) -> SIMD2<Double> {
        [-1.5 + 3 * p.x / Double(size), -1.5 + 3 * p.y / Double(size)]
    }

    @Test func basinsMatchTheCPU() throws {
        var settings = NewtonSettings()
        settings.shading = .flat
        settings.showRoots = false
        settings.background = [1, 1, 1]
        let roots = [Root(id: "r", x: 1, y: 0), Root(id: "g", x: -0.5, y: 0.866), Root(id: "b", x: -0.5, y: -0.866)]
        let palette: [String: SIMD3<Double>] = ["r": [1, 0, 0], "g": [0, 1, 0], "b": [0, 0, 1]]
        let inputs = frameInputs(settings: settings, roots: roots, colors: { palette[$0]! }, pixelToPlane: pixelToPlane)
        let pixels = try render(inputs)

        var mismatches = 0
        for y in 0..<size {
            for x in 0..<size {
                let z = pixelToPlane([Double(x) + 0.5, Double(y) + 0.5])
                let expected = newtonBasin(
                    at: z, roots: roots.map { [$0.x, $0.y] }, maxIterations: settings.maxIterations,
                    tolerance: settings.tolerance
                ).root
                let o = (y * size + x) * 4
                let rgb = (pixels[o], pixels[o + 1], pixels[o + 2])
                let got: Int? = switch rgb {
                case (255, 0, 0): 0
                case (0, 255, 0): 1
                case (0, 0, 255): 2
                default: nil
                }
                if got != expected { mismatches += 1 }
            }
        }
        // Float and Double part ways only right at the basins' boundaries.
        #expect(mismatches < size * size / 50, "\(mismatches) of \(size * size) pixels differ")
    }

    @Test func nobodyMeansBackgroundOnly() throws {
        var settings = NewtonSettings()
        settings.background = [0, 0.5, 1]
        let pixels = try render(frameInputs(settings: settings, roots: [], colors: { _ in [1, 1, 1] }, pixelToPlane: pixelToPlane))
        for o in stride(from: 0, to: pixels.count, by: 4) {
            #expect(pixels[o] == 0 && (127...128).contains(pixels[o + 1]) && pixels[o + 2] == 255)
        }
    }

    @Test func oneRootIsOneColor() throws {
        var settings = NewtonSettings()
        settings.showRoots = false
        settings.shading = .iterations
        let pixels = try render(frameInputs(
            settings: settings, roots: [Root(id: "a", x: 0.3, y: 0.1)], colors: { _ in [1, 0, 0] }, pixelToPlane: pixelToPlane
        ))
        // Every pixel takes one step (shade 0.92), apart from any that start within the tolerance.
        let reds = Set(stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] })
        #expect(reds.isSubset(of: [234, 235, 255]))
    }

    @Test func rootsGetDots() throws {
        var settings = NewtonSettings()
        settings.shading = .flat
        let inputs = frameInputs(
            settings: settings, roots: [Root(id: "a", x: 0, y: 0)], colors: { _ in [1, 0, 0] },
            pixelToPlane: pixelToPlane, rootRadiusPixels: 4
        )
        let pixels = try render(inputs)
        let center = (size / 2 * size + size / 2) * 4
        #expect(pixels[center] == 255 && pixels[center + 1] == 255 && pixels[center + 2] == 255)
        #expect(pixels[0] == 255 && pixels[1] == 0)  // a corner: in the basin
    }
}
