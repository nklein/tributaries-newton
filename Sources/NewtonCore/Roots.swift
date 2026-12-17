/// One person's position, as a root of f(z) = ∏(z − zᵢ).
public struct Root: Sendable, Hashable {
    public var id: String
    /// The root's real part: the input's x.
    public var x: Double
    /// The root's imaginary part: the input's y.
    public var y: Double

    public init(id: String, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// The roots to draw: every entry, in ID order, up to `maxRoots`. Also returns
/// how many were left out, so the caller can warn.
public func chooseRoots(_ entries: [(id: String, x: Double, y: Double)], maxRoots: Int) -> (roots: [Root], dropped: Int) {
    let limit = max(0, min(maxRoots, rootCapacity))
    let sorted = entries
        .filter { $0.x.isFinite && $0.y.isFinite }
        .sorted { $0.id < $1.id }
        .map { Root(id: $0.id, x: $0.x, y: $0.y) }
    return (Array(sorted.prefix(limit)), max(0, sorted.count - limit))
}
