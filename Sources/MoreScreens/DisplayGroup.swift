import AppKit
import ScreenCore

/// One physical layout and pointer guard, with a separate session for each workspace.
@Observable @MainActor
final class DisplayGroup {
    private(set) var screens: [MacDisplay] = []
    private(set) var selected = 1
    var overview = false
    var current: MacDisplay { screens[selected - 1] }
    private var active = Set<Int>()
    var connectedNumbers: [Int] { active.sorted() }
    private(set) var mode: DisplayLayout
    var canChangeMode: Bool { devices.isEmpty && !changing }

    var visible: [MacDisplay] {
        screens.filter {
            $0.connected || $0.connecting || $0.number == selected || $0.session.control.owner != .agent
        }
    }
    var next: MacDisplay? { screens.first { !$0.connected && !$0.connecting } }
    private(set) var changing = false
    private(set) var generation: UInt64 = 0
    private(set) var accessibility = AXIsProcessTrusted()
    private(set) var capture = CGPreflightScreenCaptureAccess()
    let manualAccessibility = ManualAccessibility()
    @ObservationIgnored var launching = Set<String>()
    @ObservationIgnored private var layout: HostLayout?
    @ObservationIgnored private var boundary: PointerBoundary?
    @ObservationIgnored private var positions: [Int: CGRect] = [:]
    @ObservationIgnored private var health: Task<Void, Never>?
    private var devices: [Int: VirtualMonitor] = [:]

    init() {
        mode = UserDefaults.standard.string(forKey: "displayLayout").flatMap(DisplayLayout.init) ?? .shared
        screens = Screen.slots.map { MacDisplay(number: $0, group: self) }
    }

    func chooseLayout(_ value: DisplayLayout) {
        guard canChangeMode else { return }
        mode = value
        UserDefaults.standard.set(value.rawValue, forKey: "displayLayout")
    }

    func select(_ screen: MacDisplay) {
        overview = false
        selected = screen.number
    }

    func permissions() {
        accessibility = AXIsProcessTrusted()
        capture = CGPreflightScreenCaptureAccess()
    }

    func deviceID(_ number: Int) -> CGDirectDisplayID? {
        guard active.contains(number) else { return nil }
        return devices[mode.monitor(for: number)]?.id
    }

    private var valid: Bool {
        accessibility && capture && boundary?.active == true && layout?.valid(devices, positions: positions) == true
    }

    func bounds(_ number: Int) throws -> CGRect {
        let key = mode.monitor(for: number)
        guard !changing, active.contains(number), valid, let rect = positions[key], devices[key]?.bounds == rect
        else {
            throw Failure("Display \(number) is unavailable. Check mac_status before continuing.")
        }
        return try mode.bounds(for: number, on: rect)
    }

    func attach(_ screen: MacDisplay, fromViewer: Bool) async throws {
        guard !changing else { throw Failure("Display configuration is in progress. Check mac_status.") }
        guard !screen.connected else {
            _ = try bounds(screen.number)
            return
        }
        guard fromViewer || screen.autoConnect else {
            throw Failure("Choose Add Display in MoreScreens to connect Display \(screen.number).")
        }
        permissions()
        guard accessibility && capture else {
            throw Failure("Allow Accessibility and Screen Recording for MoreScreens, then reopen the app.")
        }
        guard devices.isEmpty || valid else { throw Failure("Check the existing displays before adding another.") }
        // An existing workspace surface already has all eight regions. Adding
        // a session must not enter the WindowServer or viewer activation paths.
        let key = mode.monitor(for: screen.number)
        if let surface = devices[key] {
            guard mode == .shared, let frame = surface.bounds, frame == positions[key] else {
                throw Failure("Shared monitor is unavailable.")
            }
            let region = try mode.bounds(for: screen.number, on: frame)
            // A Mac app can restore a window in a region before it is opened.
            if screen.session.control.owner == .agent
                && MacWindow.visible().contains(where: { region.intersects($0.frame) })
            {
                screen.session.take()
                screen.session.error = "A window was already here. Review it before returning control to the agent."
            }
            active.insert(screen.number)
            return
        }
        changing = true
        generation &+= 1
        defer { changing = false }
        let ticket = screen.session.control.revision
        if fromViewer, let viewer = NSApp?.keyWindow as? ViewerWindow {
            try await viewer.prepareForDisplayChange()
            try screen.session.check(ticket)
        }
        let host = try layout ?? HostLayout()
        let proposed = try DisplayBoundary.placement(
            for: Array(devices.keys) + [key], hosts: host.frames, size: mode.monitorSize)
        if boundary == nil { boundary = try PointerBoundary(layout: host) }
        layout = host
        do {
            try await install(screen.number, host: host, positions: proposed, ticket: ticket)
        } catch {
            // The uncommitted monitor has been released. Keep other displays alive.
            boundary?.update(devices.values.map(\.id))
            if devices.isEmpty {
                stopMonitoring()
                if screen.number == 1 { UserDefaults.standard.set(false, forKey: "nativeEnabled") }
            }
            throw error
        }
        positions = proposed
        active.insert(screen.number)
        if mode == .separate && screen.number == 1 { UserDefaults.standard.set(true, forKey: "nativeEnabled") }
        monitorHealth()
    }

    private func install(_ number: Int, host: HostLayout, positions: [Int: CGRect], ticket: UInt64) async throws {
        var candidate = devices
        let key = mode.monitor(for: number)
        let initial = mode == .shared ? host.primarySize : mode.monitorSize
        let monitor = try VirtualMonitor(number: key, initialSize: initial, targetSize: mode.monitorSize)
        candidate[key] = monitor
        boundary?.update(candidate.values.map(\.id))
        if initial != mode.monitorSize {
            // Never advertise the large surface while macOS may still be
            // mirroring the newly registered virtual device onto the host.
            let startup = try DisplayBoundary.placement(for: [key], hosts: host.frames, size: initial)
            try await settle(host, candidate, startup, allowAutomaticOrigin: true)
            try screens[number - 1].session.check(ticket)
            guard boundary?.active == true, host.independentlyExtended(candidate) else {
                throw Failure("Could not verify an independent virtual display.")
            }
            try monitor.resize(to: mode.monitorSize)
        }
        try await settle(host, candidate, positions)
        try screens[number - 1].session.check(ticket)
        guard boundary?.active == true else { throw Failure("Pointer protection is unavailable.") }
        devices = candidate
    }

    /// Allow a single successful transaction per stage. At startup only break
    /// a mirror. Wait for the final virtual mode before placing the monitor.
    private func settle(
        _ host: HostLayout, _ monitors: [Int: VirtualMonitor], _ frames: [Int: CGRect],
        allowAutomaticOrigin: Bool = false
    ) async throws {
        var submitted = false
        var confirmed = false
        for attempt in 0..<10 {
            let ready =
                allowAutomaticOrigin ? host.independentlyExtended(monitors) : host.valid(monitors, positions: frames)
            if ready && confirmed { return }
            confirmed = ready
            // applySettings can return while the old virtual dimensions are
            // still visible. Only commit the final origin for the final size.
            if !ready && !submitted
                && (host.mirroring(monitors)
                    || (!allowAutomaticOrigin && monitors.values.allSatisfy({ $0.bounds != nil })))
            {
                do {
                    try host.arrange(monitors, positions: frames)
                    submitted = true
                } catch { if attempt == 9 { throw error } }
            }
            try await Task.sleep(for: .milliseconds(70))
        }
        guard confirmed,
            allowAutomaticOrigin ? host.independentlyExtended(monitors) : host.valid(monitors, positions: frames)
        else {
            throw Failure("macOS did not confirm the extended display layout. Check Displays in System Settings.")
        }
    }

    func disconnect(_ screen: MacDisplay) async {
        guard !changing, screen.connected, let host = layout else { return }
        let keepSurface = mode == .shared && active.count > 1
        if keepSurface {
            guard let region = try? bounds(screen.number),
                !MacWindow.visible().contains(where: { region.intersects($0.frame) })
            else {
                screen.session.error = "Move the windows off this display before disconnecting it."
                return
            }
        }
        screen.reset()
        active.remove(screen.number)
        if selected == screen.number { selected = connectedNumbers.first ?? 1 }
        if active.count < 2 { overview = false }
        if keepSurface { return }

        changing = true
        generation &+= 1
        defer { changing = false }
        if mode == .separate && screen.number == 1 { UserDefaults.standard.set(false, forKey: "nativeEnabled") }
        let key = mode.monitor(for: screen.number)
        devices[key] = nil
        positions[key] = nil
        boundary?.update(devices.values.map(\.id))
        if devices.isEmpty {
            stopMonitoring()
            return
        }
        do {
            let remaining = try DisplayBoundary.placement(for: connectedNumbers, hosts: host.frames)
            try await settle(host, devices, remaining)
            positions = remaining
        } catch {
            // Validate the actual remaining placement after leaving the transaction.
            changing = false
            validate()
        }
    }

    private func monitorHealth() {
        guard health == nil else { return }
        health = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.validate()
            }
        }
    }

    func validate() {
        guard !changing, !devices.isEmpty else { return }
        permissions()
        guard !valid else { return }
        // A manual move of just the virtual devices is safe if all physical
        // displays remain unchanged and no two rectangles overlap.
        let moved = devices.compactMapValues(\.bounds)
        if accessibility && capture && boundary?.active == true,
            layout?.valid(devices, positions: moved) == true,
            moved.allSatisfy({ n, rect in !moved.contains { $0.key != n && $0.value.intersects(rect) } })
        {
            positions = moved
            generation &+= 1
            return
        }
        // Require deliberate recovery instead of reattaching on the next agent retry.
        UserDefaults.standard.set(false, forKey: "nativeEnabled")
        shutdown()
        current.session.error =
            "Host layout, permissions or pointer protection changed. Check Settings and reconnect."
    }

    private func stopMonitoring() {
        health?.cancel()
        health = nil
        boundary?.stop()
        boundary = nil
        layout = nil
        positions = [:]
    }

    func shutdown() {
        generation &+= 1
        for screen in screens where screen.connected || screen.connecting { screen.reset() }
        active.removeAll()
        devices = [:]
        stopMonitoring()
        overview = false
    }
}
