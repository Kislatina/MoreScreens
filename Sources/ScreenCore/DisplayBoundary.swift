import CoreGraphics

public enum DisplayBoundary {
    /// Keep a physical pointer on the closest host screen. Physical screens
    /// retain their normal shared edges, including negative display origins.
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

extension DisplayBoundary {
    /// A desktop that merely touches a host edge is safe. A single shared
    /// pixel is enough to disqualify it, even with separate display IDs.
    public static func isExtended(_ rect: CGRect, hosts: [CGRect]) -> Bool {
        rect.size == WindowBox.desktop.size && !hosts.isEmpty
            && hosts.allSatisfy { !$0.isEmpty && !$0.intersects(rect) }
    }
}
