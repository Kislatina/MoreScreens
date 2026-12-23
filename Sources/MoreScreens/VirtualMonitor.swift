import AppKit
import ScreenCore

// CoreGraphics exports these Objective-C classes on macOS, but the SDK does not
// publish their interfaces. Keep the private ABI and runtime checks in this file.
@objc private protocol MonitorDescriptor: NSObjectProtocol {
    init()
    var name: String { get set }
    var vendorID: UInt32 { get set }
    var productID: UInt32 { get set }
    var serialNum: UInt32 { get set }
    var maxPixelsWide: UInt32 { get set }
    var maxPixelsHigh: UInt32 { get set }
    var sizeInMillimeters: CGSize { get set }
    var queue: DispatchQueue { get set }
}

@objc private protocol MonitorSettings: NSObjectProtocol {
    init()
    var modes: [AnyObject] { get set }
    var hiDPI: UInt32 { get set }
}

@objc private protocol MonitorMode: NSObjectProtocol {
    @objc(initWithWidth:height:refreshRate:)
    init?(width: UInt32, height: UInt32, refreshRate: Double)
}

@objc private protocol MonitorDevice: NSObjectProtocol {
    @objc(initWithDescriptor:) init?(descriptor: AnyObject)
    var displayID: UInt32 { get }
    @objc(applySettings:) func apply(_ settings: AnyObject) -> Bool
}

final class VirtualMonitor {
    static let vendor: UInt32 = 0x4D53
    static let product: UInt32 = 0x1001
    private let device: MonitorDevice
    let id: CGDirectDisplayID

    static func checkedClass(_ name: String, _ selectors: [String]) throws -> AnyClass {
        guard let cls = NSClassFromString(name),
            selectors.allSatisfy({ class_getInstanceMethod(cls, NSSelectorFromString($0)) != nil })
        else {
            throw Failure("This macOS build does not provide a compatible virtual display interface.")
        }
        return cls
    }

    init() throws {
        let descriptorClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplayDescriptor",
            [
                "init", "setName:", "setVendorID:", "setProductID:", "setSerialNum:", "setQueue:",
                "setMaxPixelsWide:", "setMaxPixelsHigh:", "setSizeInMillimeters:",
            ])
        let modeClass: AnyClass = try Self.checkedClass("CGVirtualDisplayMode", ["initWithWidth:height:refreshRate:"])
        let settingsClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplaySettings", ["init", "setModes:", "setHiDPI:"])
        let deviceClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplay", ["initWithDescriptor:", "applySettings:", "displayID"])
        let width = UInt32(Screen.width)
        let height = UInt32(Screen.height)
        let descriptor = unsafeBitCast(descriptorClass, to: MonitorDescriptor.Type.self).init()
        descriptor.queue = .main
        descriptor.name = "MoreScreens"
        descriptor.vendorID = Self.vendor
        descriptor.productID = Self.product
        descriptor.serialNum = 1
        descriptor.maxPixelsWide = width
        descriptor.maxPixelsHigh = height
        descriptor.sizeInMillimeters = CGSize(width: 336, height: 210)
        let settings = unsafeBitCast(settingsClass, to: MonitorSettings.Type.self).init()
        settings.hiDPI = 0
        guard
            let mode = unsafeBitCast(modeClass, to: MonitorMode.Type.self).init(
                width: width, height: height, refreshRate: 60)
        else {
            throw Failure("Could not configure the display mode.")
        }
        settings.modes = [mode]
        guard let display = unsafeBitCast(deviceClass, to: MonitorDevice.Type.self).init(descriptor: descriptor),
            display.apply(settings), display.displayID != 0
        else {
            throw Failure("macOS declined the second display.")
        }
        device = display
        id = display.displayID
    }

    var bounds: CGRect? {
        guard CGDisplayIsActive(id) != 0, CGDisplayIsMain(id) == 0, CGDisplayIsInMirrorSet(id) == 0,
            CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay, CGDisplayIsAsleep(id) == 0
        else {
            return nil
        }
        let rect = CGDisplayBounds(id)
        guard rect.size == WindowBox.desktop.size else { return nil }
        return rect
    }
}

/// Capture the complete topology before attaching. Never replay a saved
/// configuration onto a host that may have been unplugged or rearranged.
struct HostLayout {
    private struct Host {
        let id: CGDirectDisplayID
        let frame: CGRect
        let mode: CGDisplayMode
        let rotation: Double

        var unchanged: Bool {
            guard CGDisplayIsActive(id) != 0, CGDisplayIsAsleep(id) == 0, CGDisplayIsInMirrorSet(id) == 0,
                CGDisplayBounds(id) == frame, CGDisplayRotation(id) == rotation,
                let current = CGDisplayCopyDisplayMode(id)
            else { return false }
            return mode.pixelWidth == current.pixelWidth && mode.pixelHeight == current.pixelHeight
                && mode.width == current.width && mode.height == current.height
                && mode.refreshRate == current.refreshRate
        }
    }

    private let primary = CGMainDisplayID()
    private let hosts: [Host]
    var frames: [CGRect] { hosts.map(\.frame) }

    private static func online() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        guard CGGetOnlineDisplayList(64, &ids, &count) == .success, count < 64 else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    init() throws {
        let ids = Self.online()
        guard ids.contains(primary) else { throw Failure("No active host display.") }
        hosts = try ids.map { id in
            guard
                CGDisplayVendorNumber(id) != VirtualMonitor.vendor
                    || CGDisplayModelNumber(id) != VirtualMonitor.product
            else { throw Failure("A MoreScreens display is already attached. Disconnect it first.") }
            guard let mode = CGDisplayCopyDisplayMode(id) else { throw Failure("Display mode unavailable.") }
            let host = Host(id: id, frame: CGDisplayBounds(id), mode: mode, rotation: CGDisplayRotation(id))
            guard host.unchanged else { throw Failure("Wake all displays and disable mirroring before connecting.") }
            return host
        }
    }

    func valid(_ monitor: VirtualMonitor) -> Bool {
        guard CGMainDisplayID() == primary, let rect = monitor.bounds,
            Self.online() == Set(hosts.map(\.id)).union([monitor.id]),
            hosts.allSatisfy(\.unchanged)
        else { return false }
        return DisplayBoundary.isExtended(rect, hosts: frames)
    }

    func extend(_ monitor: VirtualMonitor) throws {
        if valid(monitor) { return }
        let id = monitor.id
        guard !hosts.contains(where: { $0.id == id }), Self.online() == Set(hosts.map(\.id)).union([id]),
            let edge = frames.max(by: { $0.maxX < $1.maxX })
        else { throw Failure("The set of connected displays changed.") }

        // Only break mirrors involving the new device. Never write a host
        // origin, change a host mode, or persist a system-wide layout.
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            throw Failure("Display settings are busy.")
        }
        var pending = true
        defer { if pending { CGCancelDisplayConfiguration(config) } }
        for output in hosts.map(\.id) + [id] {
            let source = CGDisplayMirrorsDisplay(output)
            if source != 0 && (source == id || output == id) {
                guard CGConfigureDisplayMirrorOfDisplay(config, output, kCGNullDirectDisplay) == .success else {
                    throw Failure("macOS would not disable mirroring for the new display.")
                }
            }
        }
        guard CGConfigureDisplayOrigin(config, id, Int32(edge.maxX), Int32(edge.minY)) == .success else {
            throw Failure("Could not place the second display.")
        }
        pending = false
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
            throw Failure("macOS would not extend the desktop.")
        }
    }
}

/// Only movement into the extra display is changed. No clicks, key events or
/// pointer warps. Keep callbacks independent of slow Accessibility clients.
final class PointerBoundary {
    private final class Region {
        let rect: CGRect
        let hosts: [CGRect]
        init(_ rect: CGRect, _ hosts: [CGRect]) {
            self.rect = rect
            self.hosts = hosts
        }
    }

    private let port: CFMachPort
    private let source: CFRunLoopSource
    let rect: CGRect
    var active: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

    init(rect: CGRect, layout: HostLayout) throws {
        self.rect = rect
        let region = Region(rect, layout.frames)
        let mask = [CGEventType.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, context in
                    if let context, type != .tapDisabledByTimeout, type != .tapDisabledByUserInput {
                        let region = Unmanaged<Region>.fromOpaque(context).takeUnretainedValue()
                        let p = event.location
                        let bounded = DisplayBoundary.clamp(p, excluding: region.rect, hosts: region.hosts)
                        if bounded != p { event.location = bounded }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(region).toOpaque())
        else { throw Failure("Allow Accessibility for MoreScreens to enable the pointer boundary.") }
        port = tap
        guard let input = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw Failure("Could not start the pointer boundary.")
        }
        source = input
        // The worker retains only the callback context, never the owner.
        // Invalidation wakes the run loop. A bounded wait also covers a
        // disconnect before the thread starts or other sources on this loop.
        let worker = Thread {
            withExtendedLifetime(region) {
                let loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, input, .defaultMode)
                while CFRunLoopSourceIsValid(input) && CFMachPortIsValid(tap) {
                    CFRunLoopRunInMode(.defaultMode, 0.25, false)
                }
                CFRunLoopRemoveSource(loop, input, .defaultMode)
            }
        }
        worker.name = "MoreScreens pointer boundary"
        worker.qualityOfService = .userInteractive
        worker.start()
    }

    func stop() {
        CFMachPortInvalidate(port)
        CFRunLoopSourceInvalidate(source)
    }

    deinit { stop() }
}
