import ApplicationServices
import Foundation

/// Electron initially exposes its content as a single AXScrollArea. Each write
/// to AXManualAccessibility restarts its two-second activation timer, including
/// writes for other windows of the same process.
@MainActor
final class ManualAccessibility {
    private var pending: [pid_t: ContinuousClock.Instant] = [:]
    private let enable: (pid_t) -> Bool

    init(enable: @escaping (pid_t) -> Bool = request) {
        self.enable = enable
    }

    nonisolated private static func request(_ pid: pid_t) -> Bool {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.5)
        let key = "AXManualAccessibility" as CFString
        var current: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, key, &current) == .success,
            current as? Bool == false
        else { return false }
        return AXUIElementSetAttributeValue(application, key, kCFBooleanTrue) == .success
    }

    @discardableResult
    func prepare(_ pid: pid_t) -> ContinuousClock.Instant? {
        let now = ContinuousClock.now
        pending = pending.filter { $0.value > now }
        if let deadline = pending[pid] { return deadline }
        guard enable(pid) else { return nil }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        pending[pid] = deadline
        return deadline
    }

    /// Only retry the hit test. A press may already have taken effect even
    /// when the receiving application returns an error.
    func resolve<Element>(
        _ pid: pid_t, hitTest: () throws -> (element: Element, role: String?)
    ) async throws -> (element: Element, role: String?) {
        try Task.checkCancellation()
        var hit = try hitTest()
        guard hit.role == kAXScrollAreaRole, let deadline = prepare(pid) else { return hit }
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
            try Task.checkCancellation()
            hit = try hitTest()
            if hit.role != kAXScrollAreaRole { break }
        }
        return hit
    }
}
