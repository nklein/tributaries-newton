/// How the home view fits a window: the whole rectangle shows, centered, with
/// square pixels, so a window of another shape shows more on two sides. y goes
/// down the screen, as in the unit square every other window uses, so positions
/// from `dots` through a linear adapter aren't mirrored.
///
/// Points here are the window's own coordinates (SwiftUI points, origin top left),
/// before any panning or zooming, which happens on top.
public struct Viewport: Sendable, Equatable {
    public var home: ViewRect
    /// The window's size, in points.
    public var width: Double
    public var height: Double

    public init(home: ViewRect, width: Double, height: Double) {
        self.home = home
        self.width = width
        self.height = height
    }

    /// Points per unit of the plane.
    public var scale: Double {
        let s = min(width / home.width, height / home.height)
        return s.isFinite && s > 0 ? s : 1
    }

    /// The plane point shown at a window point.
    public func plane(at point: SIMD2<Double>) -> SIMD2<Double> {
        home.center + (point - [width / 2, height / 2]) / scale
    }

    /// The window point that shows a plane point.
    public func point(for plane: SIMD2<Double>) -> SIMD2<Double> {
        (plane - home.center) * scale + [width / 2, height / 2]
    }
}

/// The affine map a function is, found from where it sends (0, 0), (1, 0), and
/// (0, 1): f(p) = origin + p.x · dx + p.y · dy.
public func affine(
    of f: (SIMD2<Double>) -> SIMD2<Double>
) -> (origin: SIMD2<Double>, dx: SIMD2<Double>, dy: SIMD2<Double>) {
    let origin = f([0, 0])
    return (origin, f([1, 0]) - origin, f([0, 1]) - origin)
}
