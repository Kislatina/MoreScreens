import AppKit
import ScreenCaptureKit
import ScreenCore

@Observable @MainActor
final class MacDisplay {
    let number: Int
    let session: DisplaySession
    unowned let group: DisplayGroup
    private var filter: SCContentFilter?
    private var filterGeneration: UInt64?
    private(set) var connecting = false
    private(set) var waitingForWindow = false
    private(set) var captureError: String?
    var image: CGImage?
    var pointer: CGPoint?
    var accessibility: Bool { group.accessibility }
    var capture: Bool { group.capture }
    var connected: Bool { group.deviceID(number) != nil }
    var autoConnect: Bool {
        group.mode == .separate && number == 1 && (connected || group.connectedNumbers.isEmpty)
            && (UserDefaults.standard.object(forKey: "nativeEnabled") as? Bool) != false
    }

    init(number: Int, group: DisplayGroup) {
        self.number = number
        self.group = group
        self.session = DisplaySession(number: number)
    }

    var status: String {
        if session.control.owner == .waiting { return "Needs help" }
        if session.control.owner == .human { return connected ? "Your control" : "Paused" }
        if connecting { return "Connecting" }
        if !connected { return "Disconnected" }
        return session.busy ? "Working" : "Agent control"
    }

    func permissions() { group.permissions() }

    func connect(fromViewer: Bool) async throws {
        guard !connecting else { throw Failure("Display is connecting. Check mac_status.") }
        connecting = true
        defer { connecting = false }
        try await group.attach(self, fromViewer: fromViewer)
    }

    func reset() {
        session.control.invalidate()
        session.cancelObservation?()
        filter = nil
        image = nil
        pointer = nil
        waitingForWindow = false
        captureError = nil
    }

    private func bounds() throws -> CGRect { try group.bounds(number) }

    func windows() -> [MacWindow] {
        guard let rect = try? bounds() else { return [] }
        return MacWindow.visible().filter { rect.contains($0.frame) }
    }

    func transfer(_ window: MacWindow, back: Bool = false) throws {
        let rect = try bounds()
        guard let fresh = MacWindow.visible().first(where: { $0.id == window.id && $0.pid == window.pid }) else {
            throw Failure("This window is no longer available.")
        }
        if back {
            guard rect.contains(fresh.frame) else { throw Failure("The window already left this display.") }
            try fresh.move(to: CGDisplayBounds(CGMainDisplayID()))
        } else {
            try fresh.move(to: rect)
            group.manualAccessibility.prepare(fresh.pid)
        }
    }

    // A background launch is a request to the app. Do not try to repair an
    // unexpected activation by stealing focus back from the user.
    private func requireBackground(_ pid: pid_t) throws {
        if session.control.owner == .agent && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
            session.take()
            let message =
                "The target app is in the foreground. Agent access paused. Review the window before returning control."
            session.error = message
            throw Failure(message)
        }
    }

    private func open(_ input: String, revision: UInt64) async throws {
        try session.check(revision)
        let workspace = NSWorkspace.shared
        let url: URL?
        if input.hasPrefix("/") {
            url = URL(fileURLWithPath: input).standardizedFileURL.resolvingSymlinksInPath()
        } else {
            url = workspace.urlForApplication(withBundleIdentifier: input)
        }
        guard let url, url.isFileURL, url.pathExtension.lowercased() == "app",
            let identifier = Bundle(url: url)?.bundleIdentifier, identifier != Bundle.main.bundleIdentifier
        else {
            throw Failure("Use an installed app bundle ID or the full path of a local .app.")
        }
        guard group.launching.insert(identifier).inserted else { throw Failure("This app is already opening.") }
        defer { group.launching.remove(identifier) }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        if !running.isEmpty {
            if windows().contains(where: { window in running.contains(where: { $0.processIdentifier == window.pid }) }
            ) {
                return
            }
            throw Failure(
                "This app is already running on your Mac. Use Move Window in MoreScreens to share one of its windows."
            )
        }
        // Avoid attaching a display for an invalid target or taking an existing window.
        if !connected {
            // Shared mode reserves the initial display change for the explicit
            // Connect Display button, including when a file is dropped.
            guard group.mode != .shared || !group.connectedNumbers.isEmpty,
                session.control.owner == .human || autoConnect
            else {
                throw Failure("Connect this display in MoreScreens first.")
            }
            try await connect(fromViewer: session.control.owner == .human)
        }
        try session.check(revision)
        _ = try bounds()
        guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else {
            throw Failure("The app started during connection. Use Move Window to share it.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        let app = try await workspace.openApplication(at: url, configuration: config)
        // WindowServer can publish bounds before the app exports its AX window.
        var lastFailure: Error?
        let deadline = ContinuousClock.now.advanced(by: .seconds(7))
        while ContinuousClock.now < deadline {
            try session.check(revision)
            try requireBackground(app.processIdentifier)
            let rect = try bounds()
            if let window = MacWindow.visible().first(where: { $0.pid == app.processIdentifier }) {
                do {
                    if !rect.contains(window.frame) {
                        try window.move(to: rect) {
                            guard try self.bounds() == rect else { throw Failure("The display changed.") }
                            try self.requireBackground(app.processIdentifier)
                        }
                    }
                    if windows().contains(where: { $0.id == window.id && $0.pid == window.pid }) { break }
                } catch { lastFailure = error }
            }
            if app.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try session.check(revision)
        try requireBackground(app.processIdentifier)
        if windows().contains(where: { $0.pid == app.processIdentifier }) {
            group.manualAccessibility.prepare(app.processIdentifier)
            return
        }
        if let lastFailure { throw lastFailure }
        throw Failure("The app did not create a movable window. It may still be running.")
    }

    private func checkCaptureArea(_ rect: CGRect) throws {
        if MacWindow.visible().contains(where: { rect.intersects($0.frame) && !rect.contains($0.frame) }) {
            throw Failure("A window crosses the display edge. Ask the user to reposition it before capturing.")
        }
    }

    private func frame(forAgent ticket: UInt64? = nil) async throws -> CGImage {
        let rect = try bounds()
        guard let id = group.deviceID(number) else { throw Failure("Display disconnected.") }
        let generation = group.generation
        let source = try group.mode.sourceRect(for: number)
        if filter == nil || filterGeneration != generation {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard group.generation == generation, try bounds() == rect,
                let display = content.displays.first(where: { $0.displayID == id }),
                CGSize(width: display.width, height: display.height) == group.mode.monitorSize
            else {
                throw Failure("The selected display is not available for recording yet.")
            }
            // The viewer's window picker may list windows from other displays.
            let viewer = content.applications.filter { $0.processID == getpid() }
            let scope = SCContentFilter(display: display, excludingApplications: viewer, exceptingWindows: [])
            scope.includeMenuBar = false
            filterGeneration = generation
            filter = scope
        }
        if let ticket { try session.control.check(ticket) }
        guard let filter else { throw Failure("Display capture unavailable.") }
        let config = SCStreamConfiguration()
        config.sourceRect = source
        config.width = Screen.width
        config.height = Screen.height
        config.showsCursor = false
        config.captureResolution = .nominal
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard group.generation == generation, try bounds() == rect, group.deviceID(number) == id,
            image.width == Screen.width, image.height == Screen.height
        else {
            throw Failure("Display changed during capture.")
        }
        return image
    }

    func watch(thumbnail: Bool = false) async {
        while !Task.isCancelled && connected {
            do {
                if !group.changing
                    && NSApp.windows.contains(where: { $0.isVisible && $0.occlusionState.contains(.visible) })
                {
                    let rect = try bounds()
                    if !MacWindow.visible().contains(where: { rect.intersects($0.frame) }) {
                        // An empty extended display may have no desktop background.
                        // Leave MCP screenshots untouched and idle the live preview.
                        if !waitingForWindow {
                            waitingForWindow = true
                            image = nil
                            pointer = nil
                            captureError = nil
                        }
                    } else {
                        let fresh = try await frame()
                        if !Task.isCancelled {
                            image = fresh
                            waitingForWindow = false
                            captureError = nil
                        }
                    }
                }
            } catch {
                if !Task.isCancelled && !group.changing {
                    filter = nil
                    image = nil
                    waitingForWindow = false
                    captureError = "Live view unavailable. Check Screen Recording in System Settings."
                }
            }
            try? await Task.sleep(for: .milliseconds(thumbnail ? 450 : (waitingForWindow ? 250 : 95)))
        }
    }

    private func target(at point: CGPoint) throws -> (CGRect, CGPoint, MacWindow) {
        let rect = try bounds()
        let global = CGPoint(x: rect.minX + point.x, y: rect.minY + point.y)
        guard let window = windows().first(where: { $0.frame.contains(global) }) else {
            throw Failure("Select a control inside a window on Mac Display.")
        }
        return (rect, global, window)
    }

    func viewerClick(_ point: CGPoint) async throws -> AXUIElement? {
        guard session.control.owner == .human, image != nil else { throw CancellationError() }
        let revision = session.control.revision
        let generation = group.generation
        let (rect, global, window) = try target(at: point)
        let field = try await window.viewerClick(
            at: global, display: rect, accessibility: group.manualAccessibility
        ) {
            try Task.checkCancellation()
            guard self.session.control.revision == revision, self.group.generation == generation,
                self.group.current === self, !self.group.overview, self.image != nil, try self.bounds() == rect
            else { throw CancellationError() }
        }
        if field == nil { pointer = point }
        return field
    }

    func action(_ point: CGPoint, text: String? = nil, action: String = kAXPressAction, expected: AXUIElement? = nil)
        throws
    {
        let (rect, global, window) = try target(at: point)
        try requireBackground(window.pid)
        try window.act(at: global, display: rect, text: text, action: action, expected: expected) {
            guard try self.bounds() == rect else { throw Failure("The display changed.") }
            try self.requireBackground(window.pid)
        }
        try requireBackground(window.pid)
        pointer = point
    }

    func call(_ name: String, _ args: Object) async throws -> Object {
        if name == "mac_status" {
            permissions()
            group.validate()
            var status: Object = [
                "display": number, "connectedDisplays": group.connectedNumbers, "displayLimit": Screen.slots.count,
                "configuring": group.changing, "displayLayout": group.mode.rawValue,
                "connected": connected, "connecting": connecting, "owner": session.control.owner.rawValue,
                "busy": session.busy, "autoConnect": autoConnect,
                "accessibility": accessibility, "screenRecording": capture, "width": Screen.width,
                "height": Screen.height,
            ]
            if session.control.owner == .agent, let rect = try? bounds() {
                status["windows"] = windows().map { $0.info(in: rect) }
            }
            return try Reply.json(status)
        }
        guard !group.changing else { throw Failure("Displays are being configured. Check mac_status.") }
        let ticket = session.control.revision
        guard session.control.owner == .agent else {
            throw Failure("Display \(number) is paused. Poll mac_status until the owner is agent.")
        }
        guard !session.busy else { throw Failure("Mac Display is busy.") }
        session.busy = true
        defer { session.busy = false }
        if name == "mac_help" {
            return try await session.requestHelp(args["message"] as! String)
        }
        if name == "mac_open" {
            try await open(args["app"] as! String, revision: ticket)
            try session.control.check(ticket)
            let rect = try bounds()
            return try Reply.json(["windows": windows().map { $0.info(in: rect) }])
        }
        try session.control.check(ticket)
        let rect = try bounds()
        let point = CGPoint(x: args["x"] as? Int ?? 0, y: args["y"] as? Int ?? 0)
        switch name {
        case "mac_capture":
            try checkCaptureArea(rect)
            let shot = try await frame(forAgent: ticket)
            try session.control.check(ticket)
            try checkCaptureArea(rect)
            guard let png = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]) else {
                throw Failure("Could not encode the display.")
            }
            return Reply.image(png)
        case "mac_press":
            try action(point, action: args["action"] as? String ?? kAXPressAction)
        case "mac_set_text": try action(point, text: args["text"] as? String)
        case "mac_read", "mac_move":
            guard let item = windows().first(where: { Int($0.id) == args["id"] as? Int }) else {
                throw Failure("Use a current window ID from mac_status.")
            }
            if name == "mac_read" {
                // AX queries may block on a busy application. Keep Take Control
                // responsive and reject the entire result if ownership changes.
                let read = Task.detached(priority: .userInitiated) { try item.controls(in: rect) }
                session.cancelObservation = { read.cancel() }
                defer { session.cancelObservation = nil }
                let controls = try await read.value
                try session.control.check(ticket)
                guard windows().contains(where: { $0.pid == item.pid && $0.id == item.id && $0.frame == item.frame })
                else {
                    throw Failure("The window moved during the read. Check mac_status.")
                }
                return try Reply.json(["controls": controls])
            }
            let destination = CGPoint(x: rect.minX + point.x, y: rect.minY + point.y)
            let actual = try item.move(to: rect, point: destination) {
                guard try self.bounds() == rect else { throw Failure("The display changed.") }
                try self.requireBackground(item.pid)
            }
            // AXPosition changes before WindowServer publishes the new bounds.
            // Only return a snapshot that agrees with the AX acknowledgement.
            for _ in 0..<25 {
                try session.control.check(ticket)
                try requireBackground(item.pid)
                let snapshot = windows()
                if snapshot.contains(where: { $0.id == item.id && $0.pid == item.pid && $0.agrees(with: actual) }) {
                    return try Reply.json(["windows": snapshot.map { $0.info(in: rect) }])
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw Failure("Window placement is not confirmed. Check mac_status before continuing.")
        default: throw Failure("Invalid Mac Display tool.")
        }
        try session.control.check(ticket)
        guard try bounds() == rect else { throw Failure("The display changed.") }
        return try Reply.json(["windows": windows().map { $0.info(in: rect) }])
    }
}

extension MacDisplay {
    func launchForUser(_ url: URL) {
        if session.control.owner != .human { session.take() }
        let revision = session.control.revision
        Task {
            do {
                try await open(url.path, revision: revision)
            } catch { session.error = error.localizedDescription }
        }
    }
}
