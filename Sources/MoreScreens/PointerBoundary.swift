import AppKit
import ScreenCore

/// A single event tap covers all owned displays. The callback and the
/// independent cursor sampler share a run loop, away from AX and the UI.
final class PointerBoundary {
    private final class Region {
        private let hosts: [CGDirectDisplayID]
        private let lock = NSLock()
        private var ids: [CGDirectDisplayID] = []
        private var fence = PointerFence()
        var tap: CFMachPort?

        init(hosts: [CGDirectDisplayID]) { self.hosts = hosts }

        func update(_ displays: [CGDirectDisplayID]) {
            lock.withLock { ids = displays }
        }

        func handle(_ input: PointerFence.Input, event: CGEvent) -> Bool {
            let devices = lock.withLock { ids }
            guard !devices.isEmpty else { return true }
            let p = event.location
            // Use current bounds even during a change in display arrangement.
            let physical = hosts.map(CGDisplayBounds)
            let virtual = physical.contains(where: { $0.contains(p) }) ? [] : devices.map(CGDisplayBounds)
            let result = fence.route(input, at: p, hosts: physical, virtual: virtual)
            if let destination = result.destination {
                if input != .sample { event.location = destination }
                CGWarpMouseCursorPosition(destination)
            }
            return !result.suppress
        }

        func filter(_ type: CGEventType, event: CGEvent) -> Bool {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if type == .tapDisabledByTimeout, let tap, CFMachPortIsValid(tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return true
            }
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let input: PointerFence.Input
            switch type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: input = .down(button)
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: input = .up(button)
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: input = .drag(button)
            case .scrollWheel: input = .scroll
            default: input = .motion
            }
            return handle(input, event: event)
        }
    }

    private let region: Region
    private let port: CFMachPort
    private let source: CFRunLoopSource
    var active: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

    init(layout: HostLayout) throws {
        let region = Region(hosts: layout.ids)
        self.region = region
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
            .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, context in
                    if let context {
                        let region = Unmanaged<Region>.fromOpaque(context).takeUnretainedValue()
                        if !region.filter(type, event: event) { return nil }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(region).toOpaque())
        else { throw Failure("Allow Accessibility for MoreScreens to enable pointer protection.") }
        port = tap
        region.tap = tap
        guard let input = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw Failure("Could not start pointer protection.")
        }
        source = input
        let worker = Thread {
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, input, .defaultMode)
            // A system warp can move the cursor without a mouse event.
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
                if let cursor = CGEvent(source: nil) { _ = region.handle(.sample, event: cursor) }
            }
            while CFRunLoopSourceIsValid(input) && CFMachPortIsValid(tap) {
                autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 0.1, false) }
            }
            timer.invalidate()
            CFRunLoopRemoveSource(loop, input, .defaultMode)
        }
        worker.name = "MoreScreens pointer boundary"
        worker.qualityOfService = .userInteractive
        worker.start()
    }

    func update(_ ids: [CGDirectDisplayID]) { region.update(ids) }

    func stop() {
        region.update([])
        CFMachPortInvalidate(port)
        CFRunLoopSourceInvalidate(source)
    }

    deinit { stop() }
}
