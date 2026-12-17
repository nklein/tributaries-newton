import CoreGraphics
import Logging
import NewtonCore
import Synchronization
import TributariesKit
import TributariesUI

private func bound(_ name: String, _ value: Double) -> JSONValue {
    ["type": "number", "default": .number(value), "description": .string("The home view's \(name), in input units.")]
}

/// The configuration schema. `settings(from:)` reads it into `NewtonSettings`.
let schema: JSONValue = {
    let d = NewtonSettings()
    return [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "view": [
                "type": "object",
                "additionalProperties": false,
                // Empty, so the kit fills in each edge's default.
                "default": .object([:]),
                "description": .string(
                    "The home view, in input coordinates, with y_min at the top: the whole rectangle shows, "
                        + "centered. The mouse pans and zooms from here; Reset comes back. x_min must be less "
                        + "than x_max, and y_min less than y_max."
                ),
                "properties": [
                    "x_min": bound("left edge", d.view.xMin),
                    "x_max": bound("right edge", d.view.xMax),
                    "y_min": bound("top edge", d.view.yMin),
                    "y_max": bound("bottom edge", d.view.yMax),
                ],
            ],
            "max_iterations": [
                "type": "integer", "minimum": 1, "maximum": 256, "default": .number(Double(d.maxIterations)),
                "description": "Newton steps per pixel, at most.",
            ],
            "tolerance": [
                "type": "number", "minimum": 1e-6, "maximum": 0.1, "default": .number(d.tolerance),
                "description": "Distance from a root, in view units, at which a pixel counts as converged.",
            ],
            "max_roots": [
                "type": "integer", "minimum": 1, "maximum": .number(Double(rootCapacity)),
                "default": .number(Double(d.maxRoots)),
                "description": "The most people drawn, the first by ID order; the rest are left out, with a warning.",
            ],
            "shading": [
                "type": "string", "enum": .array(Shading.allCases.map { .string($0.rawValue) }),
                "default": .string(d.shading.rawValue),
                "description": .string(
                    "How the number of steps darkens a basin: flat (not at all), iterations (in bands), "
                        + "or smooth (smoothed with the final distance)."
                ),
            ],
            "background": [
                "type": "string", "default": "#000000",
                "description": "Color for an empty view and for pixels that don't converge, as #rrggbb.",
            ],
            "show_roots": [
                "type": "boolean", "default": .bool(d.showRoots),
                "description": "Draw a small dot at each person's position.",
            ],
            "resolution_scale": [
                "type": "number", "minimum": 0.25, "maximum": 2, "default": .number(d.resolutionScale),
                "description": "Render size relative to the window, for weaker GPUs.",
            ],
        ],
    ]
}()

/// Reads a configuration, already checked against `schema`. Throws `ConfigError`
/// for what the schema can't check: the view's edges, and the background color.
func settings(from config: [String: JSONValue]) throws -> NewtonSettings {
    var s = NewtonSettings()
    if let view = config["view"]?.objectValue {
        func edge(_ name: String, _ fallback: Double) -> Double { view[name]?.doubleValue ?? fallback }
        s.view = ViewRect(
            xMin: edge("x_min", s.view.xMin), xMax: edge("x_max", s.view.xMax),
            yMin: edge("y_min", s.view.yMin), yMax: edge("y_max", s.view.yMax)
        )
    }
    guard s.view.xMin < s.view.xMax else { throw ConfigError("view: x_min must be less than x_max") }
    guard s.view.yMin < s.view.yMax else { throw ConfigError("view: y_min must be less than y_max") }
    s.maxIterations = config["max_iterations"]?.doubleValue.map { Int($0) } ?? s.maxIterations
    s.tolerance = config["tolerance"]?.doubleValue ?? s.tolerance
    s.maxRoots = config["max_roots"]?.doubleValue.map { Int($0) } ?? s.maxRoots
    if let name = config["shading"]?.stringValue {
        guard let shading = Shading(rawValue: name) else { throw ConfigError("shading: \(name) isn't a shading") }
        s.shading = shading
    }
    if let text = config["background"]?.stringValue {
        guard let color = parseHexColor(text) else {
            throw ConfigError("background: \(text) isn't a color; give it as #rrggbb")
        }
        s.background = color
    }
    s.showRoots = config["show_roots"]?.boolValue ?? s.showRoots
    s.resolutionScale = config["resolution_scale"]?.doubleValue ?? s.resolutionScale
    return s
}

/// The Newton fractal factory. Each instance shows its view as a `.content`
/// surface on `surfaces`: a window of its own in the standalone app, a tab in
/// the shared one.
public func makeNewtonSpec(surfaces: any SurfaceHost) -> FactorySpec {
    FactorySpec(
        name: "newton-fractal",
        description: "Draws the Newton fractal of f(z) = ∏(z − zᵢ), with each person's (x, y) as a root "
            + "zᵢ = x + iy, live on the GPU. Each root's basin is in its ID's color, darker the more "
            + "steps a point takes to get there. Drag to pan, scroll or pinch to zoom, double-click to go home.",
        input: PortSpec(.single, 2),
        configSchema: schema,
        make: { id in await NewtonSink.make(id: id, surfaces: surfaces) }
    )
}

/// One instance: its state, drawn by the view the surface host shows.
final class NewtonSink: Sink {
    let id: String
    let state = NewtonState()
    private let surfaces: (any SurfaceHost)?
    private let logger: Logger
    /// Whether the last frame had more people than max_roots, so as to warn once.
    private let overflowing = Mutex(false)

    @MainActor
    static func make(id: String, surfaces: any SurfaceHost) -> NewtonSink {
        let sink = NewtonSink(id: id, surfaces: surfaces)
        surfaces.show(Surface(id: id, preferredSize: CGSize(width: 800, height: 800)) {
            NewtonView(id: id, state: sink.state)
        })
        return sink
    }

    /// A sink with no view, unless `surfaces` is given (see `make`).
    init(id: String, surfaces: (any SurfaceHost)? = nil) {
        self.id = id
        self.surfaces = surfaces
        self.logger = Logger(label: "newton")
    }

    func configure(_ config: [String: JSONValue]) throws {
        state.configure(try settings(from: config))
    }

    func reset() {
        state.reset()
    }

    func receive(_ snapshot: Snapshot) {
        var entries: [(id: String, x: Double, y: Double)] = []
        entries.reserveCapacity(snapshot.entries.count)
        for (key, values) in snapshot.entries {
            if case let .single(id) = key, values.count >= 2 { entries.append((id, values[0], values[1])) }
        }
        let dropped = state.setRoots(entries)
        let warn = overflowing.withLock { was in
            defer { was = dropped > 0 }
            return dropped > 0 && !was
        }
        if warn {
            logger.warning("\(id): \(entries.count) people, but max_roots is \(state.settings.maxRoots); drawing the first by ID")
        }
    }

    func runStateChanged(_ state: RunState) {
        self.state.setRunning(state == .running)
    }

    func exit() async {
        // The view, and with it the Metal resources, go when the surface does.
        if let surfaces {
            await MainActor.run { [id] in surfaces.remove(id: id) }
        }
    }
}
