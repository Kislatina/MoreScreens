import CoreGraphics

/// A display number is a stable workspace address. In shared mode it never
/// changes the monitor's size, origin or identity, even when Display 1 closes.
public enum DisplayLayout: String, Sendable {
    case shared
    case separate

    private var columns: Int { self == .shared ? 4 : 1 }

    public var monitorSize: CGSize {
        let rows = self == .shared ? (Screen.slots.count + columns - 1) / columns : 1
        return CGSize(width: Screen.width * columns, height: Screen.height * rows)
    }

    public func monitor(for number: Int) -> Int {
        self == .shared ? 1 : number
    }

    /// The same local rectangle drives both capture and global AX coordinates.
    public func sourceRect(for number: Int) throws -> CGRect {
        guard Screen.slots.contains(number) else { throw Failure("Unknown display.") }
        let index = self == .shared ? number - Screen.slots.lowerBound : 0
        return CGRect(
            x: (index % columns) * Screen.width, y: (index / columns) * Screen.height,
            width: Screen.width, height: Screen.height)
    }

    public func bounds(for number: Int, on monitor: CGRect) throws -> CGRect {
        guard monitor.size == monitorSize else { throw Failure("The virtual monitor changed size.") }
        return try sourceRect(for: number).offsetBy(dx: monitor.minX, dy: monitor.minY)
    }
}
