import CoreGraphics
import Foundation

public struct WindowBox: Equatable {
    public static let desktop = CGRect(x: 0, y: 0, width: Screen.width, height: Screen.height)
    public private(set) var restored: CGRect
    public var maximized: Bool
    public var frame: CGRect { maximized ? Self.desktop : restored }
    public var viewport: CGRect {
        let bar = CGFloat(Screen.titleHeight)
        return CGRect(x: frame.minX, y: frame.minY + bar, width: frame.width, height: frame.height - bar)
    }

    public init(index: Int) {
        let offset = CGFloat(index % 5) * 32
        restored = CGRect(x: 88 + offset, y: 48 + offset, width: 1120, height: 700)
        maximized = index == 0
    }

    public mutating func move(to point: CGPoint) {
        maximized = false
        restored.origin = CGPoint(
            x: min(max(0, point.x.rounded()), Self.desktop.width - restored.width),
            y: min(max(0, point.y.rounded()), Self.desktop.height - restored.height))
    }

    public func local(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(point.x - viewport.minX, viewport.width - 1)),
            y: max(0, min(point.y - viewport.minY, viewport.height - 1)))
    }

    public enum Hit: Equatable { case close, zoom, back, forward, reload, title, page, outside }
    public func hit(_ p: CGPoint) -> Hit {
        guard frame.contains(p) else { return .outside }
        if viewport.contains(p) { return .page }
        let x = p.x - frame.minX
        let y = p.y - frame.minY
        guard (7...35).contains(y) else { return .title }
        switch x {
        case 8..<32: return .close
        case 32..<56: return .zoom
        case 66..<96: return .back
        case 96..<126: return .forward
        case 126..<156: return .reload
        default: return .title
        }
    }
}

public struct KeyStroke {
    public let key: String
    public let code: String
    public let virtual: Int
    public let modifiers: Int

    public init(_ chord: String) throws {
        var parts = chord.components(separatedBy: "+")
        let name = parts.removeLast()
        var flags = 0
        for modifier in parts {
            guard let bit = ["Alt": 1, "Control": 2, "Meta": 4, "Shift": 8][modifier] else {
                throw Failure("Unknown modifier.")
            }
            flags |= bit
        }
        let keys = [
            "Enter": 13, "Tab": 9, "Backspace": 8, "Escape": 27, "Space": 32, "Delete": 46,
            "ArrowLeft": 37, "ArrowUp": 38, "ArrowRight": 39, "ArrowDown": 40, "Home": 36,
            "End": 35, "PageUp": 33, "PageDown": 34,
        ]
        if let n = keys[name] {
            key = name == "Space" ? " " : name
            code = name
            virtual = n
        } else if name.utf8.count == 1, let ascii = name.uppercased().utf8.first,
            (48...57).contains(ascii) || (65...90).contains(ascii)
        {
            key = (flags & 8 == 8) ? name.uppercased() : name.lowercased()
            code = (ascii < 65 ? "Digit" : "Key") + name.uppercased()
            virtual = Int(ascii)
        } else {
            throw Failure("Unsupported key. Use screen_type for text.")
        }
        if flags & 6 != 0 && ["c", "x", "v"].contains(key.lowercased()) {
            throw Failure("Clipboard shortcuts are unavailable on the simulated screen.")
        }
        modifiers = flags
    }

    public var parameters: Object {
        var p: Object = ["key": key, "code": code, "windowsVirtualKeyCode": virtual, "modifiers": modifiers]
        if modifiers & 7 == 0 && (key == "Enter" || key.count == 1) { p["text"] = key == "Enter" ? "\r" : key }
        if key == "a" && modifiers & 6 != 0 { p["commands"] = ["selectAll"] }
        return p
    }
}
