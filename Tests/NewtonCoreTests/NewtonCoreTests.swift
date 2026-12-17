import Testing

@testable import NewtonCore

struct ParamsTests {
    /// The Metal struct `Params` in Shader.swift has this layout: float2s at 0, 8,
    /// and 16; a float4 at 32; then six 4-byte fields; 80 bytes in all.
    @Test func matchesTheShadersLayout() {
        #expect(MemoryLayout<NewtonParams>.offset(of: \.origin) == 0)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.dx) == 8)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.dy) == 16)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.background) == 32)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.tolerance) == 48)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.rootRadius) == 52)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.count) == 56)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.maxIterations) == 60)
        #expect(MemoryLayout<NewtonParams>.offset(of: \.shading) == 64)
        #expect(MemoryLayout<NewtonParams>.stride == 80)
    }
}

struct ViewportTests {
    let home = ViewRect(xMin: -1, xMax: 1, yMin: -1, yMax: 1)

    @Test func theHomeViewFitsCenteredWithSquarePixels() {
        let wide = Viewport(home: home, width: 400, height: 200)
        #expect(wide.scale == 100)
        #expect(wide.plane(at: [200, 100]) == [0, 0])
        // The top and bottom edges show the whole height; the sides show more.
        #expect(wide.plane(at: [200, 0]) == [0, -1])
        #expect(wide.plane(at: [200, 200]) == [0, 1])
        #expect(wide.plane(at: [0, 100]) == [-2, 0])
    }

    @Test func yGoesDown() {
        let v = Viewport(home: home, width: 100, height: 100)
        #expect(v.plane(at: [50, 0]).y < v.plane(at: [50, 100]).y)
    }

    @Test func roundTrips() {
        let v = Viewport(home: ViewRect(xMin: 2, xMax: 5, yMin: -7, yMax: -1), width: 333, height: 777)
        let p: SIMD2<Double> = [12.5, 600]
        let back = v.point(for: v.plane(at: p))
        #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
    }

    @Test func affineRecoversAMap() {
        let map = affine { p in [3 + 2 * p.x - p.y, -1 + 0.5 * p.y] }
        #expect(map.origin == [3, -1])
        #expect(map.dx == [2, 0])
        #expect(map.dy == [-1, 0.5])
    }
}

struct RootsTests {
    @Test func sortsByIDAndKeepsTheFirst() {
        let entries = [("w3", 0.3, 0.0), ("d1", 0.1, 0.0), ("w2", 0.2, 0.0)].map { (id: $0.0, x: $0.1, y: $0.2) }
        let (roots, dropped) = chooseRoots(entries, maxRoots: 2)
        #expect(roots.map(\.id) == ["d1", "w2"])
        #expect(dropped == 1)
        #expect(chooseRoots(entries, maxRoots: 10).dropped == 0)
    }

    @Test func neverMoreThanTheShaderTakes() {
        let entries = (0..<100).map { (id: "p\($0)", x: Double($0), y: 0.0) }
        #expect(chooseRoots(entries, maxRoots: 1000).roots.count == rootCapacity)
    }

    @Test func skipsNonFinitePositions() {
        let entries = [(id: "a", x: Double.nan, y: 0.0), (id: "b", x: 1.0, y: .infinity), (id: "c", x: 1.0, y: 2.0)]
        #expect(chooseRoots(entries, maxRoots: 10).roots == [Root(id: "c", x: 1, y: 2)])
    }
}

struct FrameInputsTests {
    @Test func packsRootsColorsAndSettings() {
        var settings = NewtonSettings()
        settings.maxRoots = 2
        settings.shading = .iterations
        settings.background = [1, 0.5, 0]
        let roots = [Root(id: "a", x: 0.5, y: -0.5), Root(id: "b", x: 1, y: 1), Root(id: "c", x: 2, y: 2)]
        let inputs = frameInputs(
            settings: settings, roots: roots, colors: { $0 == "a" ? [1, 0, 0] : [0, 1, 0] },
            pixelToPlane: { p in [-1 + p.x / 100, -1 + p.y / 100] }, rootRadiusPixels: 5
        )
        #expect(inputs.params.count == 2)
        #expect(inputs.roots == [[0.5, -0.5], [1, 1]])
        #expect(inputs.colors == [[1, 0, 0, 1], [0, 1, 0, 1]])
        #expect(inputs.params.background == [1, 0.5, 0, 1])
        #expect(inputs.params.shading == Shading.iterations.code)
        #expect(inputs.params.dx == [0.01, 0])
        #expect(inputs.params.dy == [0, 0.01])
        // Sampled at the center of pixel (0, 0).
        #expect(abs(inputs.params.origin.x - -0.995) < 1e-6)
        #expect(abs(inputs.params.rootRadius - 0.05) < 1e-6)
    }

    @Test func noDotsWhenShowRootsIsOff() {
        var settings = NewtonSettings()
        settings.showRoots = false
        let inputs = frameInputs(settings: settings, roots: [], colors: { _ in [1, 1, 1] }, pixelToPlane: { $0 })
        #expect(inputs.params.rootRadius == 0)
        #expect(inputs.params.count == 0)
    }
}

struct NewtonBasinTests {
    /// The cube roots of unity.
    let roots: [SIMD2<Double>] = [[1, 0], [-0.5, 0.8660254037844386], [-0.5, -0.8660254037844386]]

    @Test func oneRootFillsTheScreenInOneStep() {
        let result = newtonBasin(at: [3, -7], roots: [[0.25, 0.5]], maxIterations: 40, tolerance: 1e-3)
        #expect(result.root == 0)
        #expect(result.steps == 1)
    }

    @Test func pointsNearARootGoToIt() {
        for (i, r) in roots.enumerated() {
            #expect(newtonBasin(at: r * 1.2, roots: roots, maxIterations: 40, tolerance: 1e-3).root == i)
        }
    }

    @Test func noRootsMeansBackground() {
        #expect(newtonBasin(at: [0, 0], roots: [], maxIterations: 40, tolerance: 1e-3).root == nil)
    }

    @Test func theCenterOfSymmetryNeverConverges() {
        // Σ 1/(0 − zᵢ) = 0 for the cube roots of unity, so there's no step to take.
        #expect(newtonBasin(at: [0, 0], roots: roots, maxIterations: 40, tolerance: 1e-3).root == nil)
    }
}

struct HexColorTests {
    @Test func parses() {
        #expect(parseHexColor("#ff8000") == [1, 128.0 / 255, 0])
        #expect(parseHexColor("000000") == [0, 0, 0])
        #expect(parseHexColor("#fff") == nil)
        #expect(parseHexColor("#12345g") == nil)
        #expect(parseHexColor("+12345") == nil)
    }
}
