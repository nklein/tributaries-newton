import AppKit
import ArgumentParser
import Foundation
import Logging
import NewtonComponent
import NewtonCore
import TributariesKit
import TributariesUI
import Synchronization

struct Options: ParsableArguments {
    static let configuration = CommandConfiguration(
        commandName: "newton",
        abstract: "Serves the newton-fractal factory: the Newton fractal of everyone's positions, in a window per instance."
    )

    @Option(help: "The control plane's RegistryService endpoint (env TRIBUTARIES_REGISTRY).")
    var registry = env("TRIBUTARIES_REGISTRY", "localhost:5700")

    @Option(help: "Address to serve on; port 0 picks a free one (env TRIBUTARIES_LISTEN).")
    var listen = env("TRIBUTARIES_LISTEN", "[::]:0")

    @Option(help: "Host name the control plane should use to reach us (env TRIBUTARIES_ADVERTISE_HOST).")
    var advertiseHost = env("TRIBUTARIES_ADVERTISE_HOST", "localhost")

    @Option(help: "trace, debug, info, notice, warning, error, or critical (env TRIBUTARIES_LOG_LEVEL).")
    var logLevel = env("TRIBUTARIES_LOG_LEVEL", "info")

    @Option(help: "Don't serve: open one window with this many drifting roots; click to add more. Logs the frame rate.")
    var demo: Int?
}

func env(_ name: String, _ fallback: String) -> String {
    ProcessInfo.processInfo.environment[name] ?? fallback
}

let options = Options.parseOrExit()
let level = Logger.Level(rawValue: options.logLevel.lowercased()) ?? .info
LoggingSystem.bootstrap { label in
    var handler = StreamLogHandler.standardError(label: label)
    handler.logLevel = level
    return handler
}
let logger = Logger(label: "newton")

let host: ComponentHost?
if options.demo != nil {
    host = nil
} else {
    do {
        host = try ComponentHost(
            specs: [makeNewtonSpec(surfaces: WindowSurfaceHost())],
            listen: options.listen,
            advertiseHost: options.advertiseHost,
            registry: options.registry,
            logger: logger
        )
    } catch {
        logger.critical("\(error)")
        exit(1)
    }
}

/// Runs the app with no bundle: a Dock icon, a menu with Quit, and a window per
/// instance. Ctrl-C, SIGTERM, and Quit all unregister and exit cleanly.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var signals: [any DispatchSourceSignal] = []
    private var stopping = false
    private var demo: Demo?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in self?.stop { exit(0) } }
            source.resume()
            signals.append(source)
        }
        if let count = options.demo {
            demo = Demo(count: count)
            return
        }
        Task {
            do {
                try await host?.start()
            } catch {
                logger.critical("\(error)")
                exit(1)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func stop(then finish: @escaping @MainActor () -> Void) {
        guard !stopping else { return }
        stopping = true
        Task {
            await host?.stop()
            finish()
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit newton", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        return menu
    }
}

/// Milestone 1 of the plan: the renderer with no networking. Roots drift on
/// circles; each click adds one that stays put.
@MainActor
final class Demo {
    private let state = NewtonState()
    private let surfaces = WindowSurfaceHost()
    private var placed: [(id: String, x: Double, y: Double)] = []
    private var timer: Timer?

    init(count: Int) {
        state.setRunning(true)
        var settings = NewtonSettings()
        settings.maxRoots = rootCapacity
        state.configure(settings)
        surfaces.show(Surface(id: "demo", title: "newton demo", preferredSize: CGSize(width: 960, height: 540)) {
            NewtonView(id: "demo", state: state) { [weak self] z in
                guard let self else { return }
                placed.append(("m\(placed.count + 1)", z.x, z.y))
            }
        })
        let start = Date()
        var lastReport = (time: start, frames: 0)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = Date().timeIntervalSince(start)
                let drifting = (0..<count).map { i -> (id: String, x: Double, y: Double) in
                    let n = Double(i)
                    let r = 0.25 + 0.7 * (n + 1) / Double(count + 1)
                    let a = 2 * .pi * n / Double(max(count, 1)) + t * (0.1 + 0.03 * n.truncatingRemainder(dividingBy: 5))
                    return ("p\(i + 1)", r * cos(a), r * sin(a))
                }
                self.state.setRoots(drifting + self.placed)
                let now = Date()
                if now.timeIntervalSince(lastReport.time) >= 2 {
                    let frames = self.state.framesDrawn.load(ordering: .relaxed)
                    let fps = Double(frames - lastReport.frames) / now.timeIntervalSince(lastReport.time)
                    logger.info("\(String(format: "%.1f", fps)) frames per second, \(count + self.placed.count) roots")
                    lastReport = (now, frames)
                }
            }
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
