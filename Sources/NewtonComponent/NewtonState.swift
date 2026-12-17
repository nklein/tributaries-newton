import NewtonCore
import Synchronization
import TributariesUI

/// What the sink writes and the render loop reads, behind one lock. Every call
/// holds the lock only to copy or replace a few values, so the upstream's task,
/// the control calls, and the render loop never wait on each other for long.
public final class NewtonState: Sendable {
    private struct Inner {
        var latest: [Root] = []
        /// While paused, the roots the picture holds still at.
        var held: [Root]?
        var settings = NewtonSettings()
        /// The window's pan and zoom on top of the home view. Window state, not
        /// configuration, so GetConfiguration doesn't change as someone explores.
        var transform = ViewTransform.identity
        var colors: [String: SIMD3<Double>] = [:]
    }

    private let inner = Mutex(Inner())

    /// Frames drawn so far, for checking the frame rate.
    public let framesDrawn = Atomic<Int>(0)

    public init() {}

    /// Replaces the roots with this frame's. Returns how many were left out
    /// because there were more than `maxRoots`.
    @discardableResult
    public func setRoots(_ entries: [(id: String, x: Double, y: Double)]) -> Int {
        inner.withLock { s in
            let (roots, dropped) = chooseRoots(entries, maxRoots: s.settings.maxRoots)
            s.latest = roots
            return dropped
        }
    }

    /// While paused, the picture holds still at the roots it last drew.
    public func setRunning(_ running: Bool) {
        inner.withLock { s in s.held = running ? nil : (s.held ?? s.latest) }
    }

    public var isRunning: Bool { inner.withLock { $0.held == nil } }

    /// Applies a new configuration at the next frame. A new home view also brings
    /// the window back to it.
    public func configure(_ settings: NewtonSettings) {
        inner.withLock { s in
            if settings.view != s.settings.view { s.transform = .identity }
            s.settings = settings
        }
    }

    public var settings: NewtonSettings { inner.withLock { $0.settings } }

    /// Forgets the roots and the cached colors, and goes back to the home view.
    public func reset() {
        inner.withLock { s in
            s.latest = []
            if s.held != nil { s.held = [] }
            s.colors = [:]
            s.transform = .identity
        }
    }

    public var transform: ViewTransform {
        get { inner.withLock { $0.transform } }
        set { inner.withLock { $0.transform = newValue } }
    }

    /// What one frame draws.
    public func frame() -> (roots: [Root], settings: NewtonSettings, transform: ViewTransform, colors: [String: SIMD3<Double>]) {
        inner.withLock { s in
            let roots = s.held ?? s.latest
            for root in roots where s.colors[root.id] == nil {
                let c = IDColor.rgb(for: root.id)
                s.colors[root.id] = [c.red, c.green, c.blue]
            }
            return (roots, s.settings, s.transform, s.colors)
        }
    }
}
