import ScreenCore
import SwiftUI

/// Only exists while the user owns this screen. No event tap or system event injection.
struct ViewerInput: NSViewRepresentable {
    let screen: Desktop
    func makeNSView(context: Context) -> InputSurface { InputSurface(screen: screen) }
    func updateNSView(_ view: InputSurface, context: Context) {}
}

final class InputSurface: NSView {
    let screen: Desktop
    private var tracking: NSTrackingArea?
    private var nextHover = 0.0
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(screen: Desktop) {
        self.screen = screen
        super.init(frame: .zero)
        setAccessibilityLabel("Interactive screen")
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(
            x: max(0, min(1439, p.x * 1440 / max(1, bounds.width))),
            y: max(0, min(899, p.y * 900 / max(1, bounds.height))))
    }

    private func press(_ event: NSEvent, button: String) {
        window?.makeFirstResponder(self)
        let p = point(event)
        let count = event.clickCount
        screen.human { try await $0.down(p, button: button, count: count, revision: $1) }
    }
    override func mouseDown(with event: NSEvent) { press(event, button: "left") }
    override func rightMouseDown(with event: NSEvent) { press(event, button: "right") }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        guard event.timestamp >= nextHover else { return }
        nextHover = event.timestamp + 0.012
        let p = point(event)
        screen.human { try await $0.move(p, revision: $1) }
    }
    override func rightMouseUp(with event: NSEvent) { mouseUp(with: event) }
    override func mouseUp(with event: NSEvent) {
        let p = point(event)
        screen.human { screen, _ in try await screen.up(p) }
    }
    override func scrollWheel(with event: NSEvent) {
        let p = point(event)
        let scale = event.hasPreciseScrollingDeltas ? -1.0 : -35.0
        let dx = event.scrollingDeltaX * scale
        let dy = event.scrollingDeltaY * scale
        screen.human { screen, _ in
            if let page = screen.pageAt(p), page.box.hit(p) == .page {
                try await page.mouse("mouseWheel", at: p, dx: dx, dy: dy)
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v":
            // Paste is an explicit viewer gesture. There is no MCP equivalent.
            if let text = NSPasteboard.general.string(forType: .string) { insert(text) }
        case "a": key("Meta+a")
        case "z": key(event.modifierFlags.contains(.shift) ? "Meta+Shift+z" : "Meta+z")
        case "r": screen.human { screen, _ in try await screen.front?.send("Page.reload") }
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        let special: [UInt16: String] = [
            36: "Enter", 76: "Enter", 48: "Tab", 51: "Backspace", 53: "Escape", 117: "Delete",
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
            115: "Home", 119: "End", 116: "PageUp", 121: "PageDown", 49: "Space",
        ]
        if let keyName = special[event.keyCode] {
            var chord = ""
            if event.modifierFlags.contains(.shift) { chord += "Shift+" }
            if event.modifierFlags.contains(.option) { chord += "Alt+" }
            if event.modifierFlags.contains(.command) { chord += "Meta+" }
            key(chord + keyName)
        } else if let value = event.characters, !value.isEmpty,
            event.modifierFlags.intersection([.command, .control]).isEmpty
        {
            insert(value)
        }
    }
    private func insert(_ value: String) {
        screen.human { screen, _ in try await screen.front?.send("Input.insertText", ["text": value]) }
    }
    private func key(_ value: String) {
        screen.human { screen, _ in try await screen.front?.key(value) }
    }
}
