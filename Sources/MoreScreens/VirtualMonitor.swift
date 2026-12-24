import AppKit
import ScreenCore

// CoreGraphics exports these Objective-C classes on macOS, but the SDK does not
// publish their interfaces. Keep the private ABI and runtime checks in this file.
@objc private protocol MonitorDescriptor: NSObjectProtocol {
    init()
    var name: String { get set }
    var vendorID: UInt32 { get set }
    var productID: UInt32 { get set }
    var serialNumber: UInt32 { get set }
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
    private(set) var size: CGSize

    static func checkedClass(_ name: String, _ selectors: [String]) throws -> AnyClass {
        guard let cls = NSClassFromString(name),
            selectors.allSatisfy({ class_getInstanceMethod(cls, NSSelectorFromString($0)) != nil })
        else {
            throw Failure("This macOS build does not provide a compatible virtual display interface.")
        }
        return cls
    }

    init(number: Int, initialSize: CGSize, targetSize: CGSize) throws {
        let descriptorClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplayDescriptor",
            [
                "init", "setName:", "setVendorID:", "setProductID:", "setSerialNum:", "setQueue:",
                "setMaxPixelsWide:", "setMaxPixelsHigh:", "setSizeInMillimeters:",
            ])
        let deviceClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplay", ["initWithDescriptor:", "applySettings:", "displayID"])
        let settings = try Self.settings(for: initialSize)
        guard let width = UInt32(exactly: max(initialSize.width, targetSize.width)),
            let height = UInt32(exactly: max(initialSize.height, targetSize.height))
        else { throw Failure("Invalid virtual display dimensions.") }
        let descriptor = unsafeBitCast(descriptorClass, to: MonitorDescriptor.Type.self).init()
        descriptor.queue = .main
        descriptor.name = "MoreScreens \(number)"
        descriptor.vendorID = Self.vendor
        descriptor.productID = Self.product + UInt32(number - 1)
        descriptor.serialNum = UInt32(number)
        if descriptor.responds(to: NSSelectorFromString("setSerialNumber:")) {
            descriptor.serialNumber = UInt32(number)
        }
        descriptor.maxPixelsWide = width
        descriptor.maxPixelsHigh = height
        // Preserve the original physical scale (336 × 210 mm per workspace).
        descriptor.sizeInMillimeters = CGSize(
            width: 336 * targetSize.width / Screen.size.width, height: 210 * targetSize.height / Screen.size.height)
        guard let display = unsafeBitCast(deviceClass, to: MonitorDevice.Type.self).init(descriptor: descriptor),
            display.apply(settings), display.displayID != 0
        else {
            throw Failure("macOS declined the virtual display.")
        }
        device = display
        id = display.displayID
        size = initialSize
    }

    private static func settings(for size: CGSize) throws -> MonitorSettings {
        guard let width = UInt32(exactly: size.width), let height = UInt32(exactly: size.height),
            width > 0, height > 0
        else { throw Failure("Invalid virtual display mode.") }
        let modeClass: AnyClass = try Self.checkedClass("CGVirtualDisplayMode", ["initWithWidth:height:refreshRate:"])
        let settingsClass: AnyClass = try Self.checkedClass(
            "CGVirtualDisplaySettings", ["init", "setModes:", "setHiDPI:"])
        let settings = unsafeBitCast(settingsClass, to: MonitorSettings.Type.self).init()
        settings.hiDPI = 0
        guard
            let mode = unsafeBitCast(modeClass, to: MonitorMode.Type.self).init(
                width: width, height: height, refreshRate: 60)
        else {
            throw Failure("Could not configure the display mode.")
        }
        settings.modes = [mode]
        return settings
    }

    /// Only call after verifying the host and the independently extended device.
    func resize(to target: CGSize) throws {
        guard bounds != nil, device.apply(try Self.settings(for: target)) else {
            throw Failure("macOS declined the virtual workspace size.")
        }
        size = target
    }

    var bounds: CGRect? {
        guard CGDisplayIsActive(id) != 0, CGDisplayIsMain(id) == 0, CGDisplayIsInMirrorSet(id) == 0,
            CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay, CGDisplayIsAsleep(id) == 0
        else {
            return nil
        }
        let rect = CGDisplayBounds(id)
        guard rect.size == size else { return nil }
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
    let primarySize: CGSize
    var frames: [CGRect] { hosts.map(\.frame) }
    var ids: [CGDirectDisplayID] { hosts.map(\.id) }

    private static func online() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        guard CGGetOnlineDisplayList(64, &ids, &count) == .success, count < 64 else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    init() throws {
        let ids = Self.online()
        guard ids.contains(primary) else { throw Failure("No active host display.") }
        primarySize = CGDisplayBounds(primary).size
        hosts = try ids.map { id in
            guard
                CGDisplayVendorNumber(id) != VirtualMonitor.vendor
                    || !(VirtualMonitor.product..<(VirtualMonitor.product + UInt32(Screen.slots.count))).contains(
                        CGDisplayModelNumber(id))
            else { throw Failure("A MoreScreens display is already attached. Disconnect it first.") }
            guard let mode = CGDisplayCopyDisplayMode(id) else { throw Failure("Display mode unavailable.") }
            let host = Host(id: id, frame: CGDisplayBounds(id), mode: mode, rotation: CGDisplayRotation(id))
            guard host.unchanged else { throw Failure("Wake all displays and disable mirroring before connecting.") }
            return host
        }
    }

    func valid(_ devices: [Int: VirtualMonitor], positions: [Int: CGRect]) -> Bool {
        guard CGMainDisplayID() == primary, hosts.allSatisfy(\.unchanged),
            devices.count == positions.count, Self.online() == Set(ids + devices.values.map(\.id))
        else { return false }
        return devices.allSatisfy { number, device in
            guard let frame = device.bounds, positions[number] == frame else { return false }
            return DisplayBoundary.isExtended(frame, hosts: frames, size: device.size)
        }
    }

    /// Accept automatic placement during startup, before the final corner is known.
    func independentlyExtended(_ devices: [Int: VirtualMonitor]) -> Bool {
        valid(devices, positions: devices.compactMapValues(\.bounds))
    }

    func mirroring(_ devices: [Int: VirtualMonitor]) -> Bool {
        devices.values.contains { CGDisplayIsInMirrorSet($0.id) != 0 }
    }

    /// Configure only the owned devices in a single session transaction.
    /// WindowServer sometimes mirrors a host *from* a newly attached device.
    func arrange(_ devices: [Int: VirtualMonitor], positions: [Int: CGRect]) throws {
        if valid(devices, positions: positions) { return }
        let owned = Set(devices.values.map(\.id))
        let all = Set(ids).union(owned)
        guard owned.count == devices.count, owned.isDisjoint(with: ids), Self.online() == all else {
            throw Failure("Waiting for the display configuration to settle.")
        }
        guard mirroring(devices) || (CGMainDisplayID() == primary && hosts.allSatisfy(\.unchanged)) else {
            throw Failure("The host changed during connection.")
        }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            throw Failure("Display settings are busy.")
        }
        var pending = true
        defer { if pending { CGCancelDisplayConfiguration(config) } }
        for output in all {
            let source = CGDisplayMirrorsDisplay(output)
            if source != 0 && (owned.contains(source) || owned.contains(output)) {
                guard CGConfigureDisplayMirrorOfDisplay(config, output, kCGNullDirectDisplay) == .success else {
                    throw Failure("macOS would not disable mirroring for the new display.")
                }
            }
        }
        for (number, device) in devices {
            guard let frame = positions[number], let x = Int32(exactly: frame.minX),
                let y = Int32(exactly: frame.minY),
                CGConfigureDisplayOrigin(config, device.id, x, y) == .success
            else { throw Failure("Could not place Display \(number) at the corner.") }
        }
        pending = false
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
            throw Failure("macOS would not extend the desktop.")
        }
    }
}
