import Foundation

/// The fragment shader's parameters, laid out as the Metal struct `Params` in
/// `NewtonComponent/Shader.swift`. `ParamsTests` checks the layout: change both.
public struct NewtonParams: Sendable, Equatable {
    /// The plane point at drawable pixel (0, 0), and how far one pixel across and
    /// one pixel down move in the plane.
    public var origin: SIMD2<Float> = .zero
    public var dx: SIMD2<Float> = [1, 0]
    public var dy: SIMD2<Float> = [0, 1]
    /// Red, green, blue, and 1.
    public var background: SIMD4<Float> = [0, 0, 0, 1]
    public var tolerance: Float = 1e-3
    /// The radius of a root's dot, in plane units; 0 for none.
    public var rootRadius: Float = 0
    public var count: Int32 = 0
    public var maxIterations: Int32 = 40
    public var shading: Int32 = Shading.smooth.code
    public var padding: Int32 = 0

    public init() {}
}

/// Everything the shader needs for one frame.
public struct FrameInputs: Sendable, Equatable {
    public var params: NewtonParams
    /// One per root, up to `rootCapacity`.
    public var roots: [SIMD2<Float>]
    /// Red, green, blue, and 1, one per root.
    public var colors: [SIMD4<Float>]
}

/// Builds one frame's shader inputs.
///
/// - `pixelToPlane`: where a drawable pixel's corner lands in the plane, after
///   the window's pan and zoom.
/// - `pointsPerPixel`: window points per drawable pixel, to size the root dots.
/// - `colors`: each root's color, as red, green, and blue from 0 to 1.
public func frameInputs(
    settings: NewtonSettings,
    roots: [Root],
    colors: (String) -> SIMD3<Double>,
    pixelToPlane: (SIMD2<Double>) -> SIMD2<Double>,
    rootRadiusPixels: Double = 5
) -> FrameInputs {
    let map = affine(of: pixelToPlane)
    var p = NewtonParams()
    // Sample at each pixel's center.
    let center = map.origin + 0.5 * map.dx + 0.5 * map.dy
    p.origin = SIMD2<Float>(center)
    p.dx = SIMD2<Float>(map.dx)
    p.dy = SIMD2<Float>(map.dy)
    let bg = settings.background
    p.background = [Float(bg.x), Float(bg.y), Float(bg.z), 1]
    p.tolerance = Float(settings.tolerance)
    let perPixel = (sqrt((map.dx * map.dx).sum()) + sqrt((map.dy * map.dy).sum())) / 2
    p.rootRadius = settings.showRoots ? Float(rootRadiusPixels * perPixel) : 0
    let drawn = Array(roots.prefix(min(settings.maxRoots, rootCapacity)))
    p.count = Int32(drawn.count)
    p.maxIterations = Int32(max(1, settings.maxIterations))
    p.shading = settings.shading.code
    return FrameInputs(
        params: p,
        roots: drawn.map { [Float($0.x), Float($0.y)] },
        colors: drawn.map { root in
            let c = colors(root.id)
            return [Float(c.x), Float(c.y), Float(c.z), 1]
        }
    )
}

/// What a pixel at plane point z shows, as the shader computes it, for tests: the
/// index of the root it converges to (nil for none) and how many steps it took.
/// Uses Double, so it agrees with the shader except near basin boundaries.
public func newtonBasin(
    at z0: SIMD2<Double>, roots: [SIMD2<Double>], maxIterations: Int, tolerance: Double
) -> (root: Int?, steps: Int) {
    guard !roots.isEmpty else { return (nil, 0) }
    var z = z0
    for k in 0...maxIterations {
        for (i, r) in roots.enumerated() {
            let d = z - r
            if (d * d).sum() < tolerance * tolerance { return (i, k) }
        }
        guard k < maxIterations else { break }
        // s = Σ 1 / (z − zᵢ); z ← z − 1/s
        var s = SIMD2<Double>.zero
        for r in roots {
            let d = z - r
            let n = (d * d).sum()
            s += [d.x / n, -d.y / n]
        }
        let n = (s * s).sum()
        guard n > 0, n.isFinite else { break }
        z -= [s.x / n, -s.y / n]
    }
    return (nil, maxIterations)
}
