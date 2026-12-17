/// A rectangle of the complex plane, in input coordinates.
public struct ViewRect: Sendable, Hashable {
    public var xMin: Double
    public var xMax: Double
    public var yMin: Double
    public var yMax: Double

    public init(xMin: Double, xMax: Double, yMin: Double, yMax: Double) {
        self.xMin = xMin
        self.xMax = xMax
        self.yMin = yMin
        self.yMax = yMax
    }

    public var width: Double { xMax - xMin }
    public var height: Double { yMax - yMin }
    public var center: SIMD2<Double> { [(xMin + xMax) / 2, (yMin + yMax) / 2] }
}

/// How the number of Newton steps darkens a basin.
public enum Shading: String, Sendable, CaseIterable {
    /// Every pixel of a basin in the root's color.
    case flat
    /// Darker the more steps it took, in visible bands.
    case iterations
    /// Darker the more steps it took, smoothed with the final distance.
    case smooth

    /// The value the shader reads.
    public var code: Int32 {
        switch self {
        case .flat: 0
        case .iterations: 1
        case .smooth: 2
        }
    }
}

/// An instance's configuration, as the component's schema describes it.
public struct NewtonSettings: Sendable, Equatable {
    /// The home view; the mouse pans and zooms from here.
    public var view = ViewRect(xMin: -1.25, xMax: 1.25, yMin: -1.25, yMax: 1.25)
    /// Newton steps per pixel, at most.
    public var maxIterations = 40
    /// Distance from a root, in view units, at which a pixel has converged.
    public var tolerance = 1e-3
    /// The most roots drawn; the rest, by ID order, are left out.
    public var maxRoots = 32
    public var shading = Shading.smooth
    /// For an empty view and for pixels that don't converge: red, green, blue, 0 to 1.
    public var background: SIMD3<Double> = [0, 0, 0]
    /// Draw a small dot at each root.
    public var showRoots = true
    /// Render size relative to the window, for weaker GPUs.
    public var resolutionScale = 1.0

    public init() {}
}

/// The most roots the shader can take, whatever `maxRoots` says.
public let rootCapacity = 64

/// Parses "#rrggbb" into red, green, and blue from 0 to 1.
public func parseHexColor(_ text: String) -> SIMD3<Double>? {
    let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
    guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let n = UInt32(digits, radix: 16) else { return nil }
    return [Double((n >> 16) & 0xFF) / 255, Double((n >> 8) & 0xFF) / 255, Double(n & 0xFF) / 255]
}
