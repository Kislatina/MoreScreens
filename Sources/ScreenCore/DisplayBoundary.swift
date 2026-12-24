import CoreGraphics

public enum DisplayBoundary {
    /// Prefer the outer right and left corners. A second row continues along
    /// the same diagonal, without relying on a particular primary display.
    public static func placement(for numbers: [Int], hosts: [CGRect], size: CGSize = Screen.size) throws -> [Int:
        CGRect]
    {
        guard let left = hosts.map(\.minX).min(), let right = hosts.map(\.maxX).max(),
            hosts.allSatisfy({ !$0.isEmpty && !$0.isInfinite }),
            Set(numbers).count == numbers.count, numbers.allSatisfy(Screen.slots.contains)
        else { throw Failure("Cannot determine the display corners.") }

        var frames: [Int: CGRect] = [:]
        for number in numbers.sorted() {
            let onRight = (number - 1) % 2 == 0
            let above = (number - 1) % 4 < 2
            let edge = hosts.filter { onRight ? $0.maxX == right : $0.minX == left }
            guard let top = edge.map(\.minY).min(), let bottom = edge.map(\.maxY).max() else {
                throw Failure("The host display edge is missing.")
            }
            var point = CGPoint(x: onRight ? right : left - size.width, y: above ? top - size.height : bottom)
            while frames.values.contains(where: { $0.origin == point }) {
                point.x += onRight ? size.width : -size.width
                point.y += above ? -size.height : size.height
            }
            let frame = CGRect(origin: point, size: size)
            guard Int32(exactly: point.x) != nil, Int32(exactly: point.y) != nil,
                isExtended(frame, hosts: hosts + frames.values, size: size)
            else { throw Failure("There is no free corner for this display.") }
            frames[number] = frame
        }
        return frames
    }

    public static func isExtended(_ rect: CGRect, hosts: [CGRect], size: CGSize = Screen.size) -> Bool {
        !rect.isEmpty && rect.size == size && !hosts.isEmpty
            && hosts.allSatisfy { !$0.isEmpty && !$0.intersects(rect) }
    }

    public static func clamp(_ point: CGPoint, excluding monitor: CGRect, hosts: [CGRect]) -> CGPoint {
        guard monitor.contains(point), !hosts.contains(where: { $0.contains(point) }) else { return point }
        var best = point
        var distance = CGFloat.infinity
        for rect in hosts where rect.width > 0 && rect.height > 0 {
            let p = CGPoint(
                x: min(max(point.x, rect.minX), rect.maxX - 1), y: min(max(point.y, rect.minY), rect.maxY - 1))
            let d = hypot(point.x - p.x, point.y - p.y)
            if d < distance {
                best = p
                distance = d
            }
        }
        return best
    }
}

/// Used only on the pointer thread. Button pairs rejected on a virtual
/// monitor must stay rejected even after the pointer has returned.
public struct PointerFence {
    public enum Input: Equatable {
        case motion
        case down(Int)
        case up(Int)
        case drag(Int)
        case scroll, sample
    }
    public struct Decision: Equatable {
        public let destination: CGPoint?
        public let suppress: Bool
    }
    private var lastHostPoint: CGPoint?
    private var suppressed = Set<Int>()
    private var pressed = Set<Int>()
    public init() {}

    public mutating func route(_ input: Input, at point: CGPoint, hosts: [CGRect], virtual: [CGRect]) -> Decision {
        let onHost = hosts.contains { $0.contains(point) }
        let target = onHost ? nil : virtual.first { $0.contains(point) }
        var destination: CGPoint?
        if onHost {
            lastHostPoint = point
        } else if let target {
            let previous = lastHostPoint.flatMap { p in hosts.contains { $0.contains(p) } ? p : nil }
            let fallback = DisplayBoundary.clamp(point, excluding: target, hosts: hosts)
            let safe = previous ?? fallback
            if let host = hosts.first(where: { $0.contains(safe) }) {
                // Step inside the host at the seam to avoid retriggering a hot corner.
                let inset = host.insetBy(dx: min(12, host.width / 4), dy: min(12, host.height / 4))
                destination = CGPoint(
                    x: min(max(safe.x, inset.minX), inset.maxX),
                    y: min(max(safe.y, inset.minY), inset.maxY))
                lastHostPoint = destination
            }
        }

        let blocked = target != nil
        let suppress: Bool
        switch input {
        case .down(let button):
            if blocked {
                suppressed.insert(button)
                pressed.remove(button)
            } else {
                pressed.insert(button)
                suppressed.remove(button)
            }
            suppress = blocked
        case .drag(let button):
            suppress = suppressed.contains(button) || (blocked && !pressed.contains(button))
        case .up(let button):
            let startedOnHost = pressed.remove(button) != nil
            suppress = suppressed.remove(button) != nil || (blocked && !startedOnHost)
        case .scroll: suppress = blocked
        case .motion, .sample: suppress = false
        }
        return Decision(destination: destination, suppress: suppress)
    }
}
