import CoreGraphics
import Foundation
import Testing

@testable import ScreenCore

@Test func profileNamesCannotBePaths() {
    for name in ["Main", "qa_02", "Project-A", String(repeating: "A", count: 32)] {
        #expect(Screen.validName(name))
    }
    for name in ["", "..", "../abc", "A/B", "A\n", "A B", "_x", "-flag", String(repeating: "x", count: 33)] {
        #expect(!Screen.validName(name))
    }
}

@Test func webAddressesOnly() throws {
    #expect(try Screen.webURL("https://example.com/a?b=c").host == "example.com")
    #expect(try Screen.webURL("http://127.0.0.1:8000").port == 8000)
    for value in [
        "file:///tmp", "javascript:void(0)", "chrome://settings", "https://name@example.com", "data:,hi", "https://",
    ] {
        #expect(throws: Failure.self) { try Screen.webURL(value) }
    }
}

@Test func privateHandoffInvalidatesOldInput() throws {
    var control = Control()
    let old = control.revision
    try control.check(old)
    control.take()
    #expect(throws: Failure.self) { try control.check(old) }
    #expect(throws: Failure.self) { try control.check(control.revision) }
    control.giveBack()
    #expect(throws: Failure.self) { try control.check(old) }
    try control.check(control.revision)
}

@Test func helpWaitsForExplicitRelease() throws {
    var state = Control()
    #expect(throws: Failure.self) { try state.request(" ") }
    try state.request("Review the form")
    #expect(state.owner == .waiting)
    #expect(throws: Failure.self) { try state.request("Again") }
    state.take()
    #expect(state.message == "Review the form")
    state.giveBack()
    #expect(state.owner == .agent)
    #expect(state.message == nil)
}

@Test func windowHitTestingAndDrag() {
    var box = WindowBox(index: 0)
    #expect(box.frame.size == CGSize(width: 1440, height: 900))
    #expect(box.hit(CGPoint(x: 20, y: 20)) == .close)
    #expect(box.hit(CGPoint(x: 44, y: 20)) == .zoom)
    #expect(box.hit(CGPoint(x: 500, y: 20)) == .title)
    #expect(box.hit(CGPoint(x: 500, y: 42)) == .page)
    #expect(box.local(CGPoint(x: 110, y: 98)) == CGPoint(x: 110, y: 56))
    box.move(to: CGPoint(x: 1440, y: 900))
    #expect(!box.maximized)
    #expect(box.frame.maxX == 1440)
    #expect(box.frame.maxY == 900)
    #expect(box.hit(CGPoint(x: 0, y: 0)) == .outside)
    #expect(box.local(box.viewport.origin) == .zero)
    box.move(to: CGPoint(x: -100, y: -100))
    #expect(box.frame.origin == .zero)
}

@Test func validatesJSONNumbersAndTypes() throws {
    let bad = try JSONSerialization.jsonObject(with: Data(#"{"x":true,"y":0}"#.utf8)) as! Object
    try Tool.validate("screen_click", ["x": 1439, "y": 899])
    for args: Object in [
        bad, ["x": 1440, "y": 0], ["x": 0.1, "y": 2], ["x": 0], ["x": 0, "y": 0, "button": "other"],
    ] {
        #expect(throws: Failure.self) { try Tool.validate("screen_click", args) }
    }
    #expect(throws: Failure.self) { try Tool.validate("screen_window", ["id": 1, "action": "move"]) }
    #expect(throws: Failure.self) { try Tool.validate("screen_capture", ["path": "/tmp"]) }
    #expect(throws: Failure.self) { try Tool.validate("other", [:]) }
}

@Test func keyboardDoesNotOfferClipboardCommands() throws {
    #expect(try KeyStroke("Shift+Tab").virtual == 9)
    #expect(try KeyStroke("Enter").parameters["text"] as? String == "\r")
    #expect(try KeyStroke("Meta+a").modifiers == 4)
    for chord in ["Meta+v", "Control+c", "Meta+Shift+x", "Unknown", "Alt+Foo"] {
        #expect(throws: Failure.self) { try KeyStroke(chord) }
    }
}

@Test func toolSchemaAndFraming() throws {
    let names = Tool.all.map(\.name)
    #expect(Set(names).count == names.count)
    #expect(JSONSerialization.isValidJSONObject(Tool.all.map(\.definition)))
    var fds: [Int32] = [-1, -1]
    #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    defer {
        close(fds[0])
        close(fds[1])
    }
    try Channel.write(["text": "line\none"], to: fds[0])
    try Channel.write(["text": "two"], to: fds[0])
    #expect(try Channel.read(fds[1])["text"] as? String == "line\none")
    #expect(try Channel.read(fds[1])["text"] as? String == "two")
    try Channel.write(["text": "too long"], to: fds[0])
    #expect(throws: Failure.self) { try Channel.read(fds[1], limit: 1) }
}

@Test func pointerBoundaryPreservesAllPhysicalScreens() {
    let displays = [
        CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -1200, y: -250, width: 1200, height: 900),
    ]
    let virtual = CGRect(x: 1512, y: 0, width: 1440, height: 900)
    for p in [CGPoint(x: -55, y: 224), CGPoint(x: 3, y: 9), CGPoint(x: 1511, y: 899)] {
        #expect(DisplayBoundary.clamp(p, excluding: virtual, hosts: displays) == p)
    }
    #expect(
        DisplayBoundary.clamp(CGPoint(x: 1512, y: 250), excluding: virtual, hosts: displays)
            == CGPoint(x: 1511, y: 250))
    #expect(
        DisplayBoundary.clamp(CGPoint(x: 1900, y: 105), excluding: virtual, hosts: displays)
            == CGPoint(x: 1511, y: 105))
}

@Test func nativeActionsStayWithinTheDisplay() throws {
    try Tool.validate("mac_open", ["app": "com.apple.calculator"])
    try Tool.validate("mac_press", ["x": 1439, "y": 899])
    #expect(throws: Failure.self) { try Tool.validate("mac_press", ["x": 1440, "y": 10]) }
    #expect(throws: Failure.self) { try Tool.validate("mac_press", ["x": 0, "y": 0, "action": "AXRaise"]) }
    #expect(throws: Failure.self) { try Tool.validate("mac_read", ["id": 0]) }
    #expect(throws: Failure.self) { try Tool.validate("mac_open", ["app": "Test", "arguments": "--flag"]) }
    #expect(throws: Failure.self) { try Tool.validate("mac_capture", ["displayID": 1]) }
}

@Test func extensionCannotOverlapAnyHost() {
    let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let upper = CGRect(x: -600, y: -1080, width: 1920, height: 1080)
    let right = CGRect(x: 1512, y: 0, width: 1440, height: 900)
    #expect(DisplayBoundary.isExtended(right, hosts: [primary, upper]))
    #expect(!DisplayBoundary.isExtended(right.offsetBy(dx: -1, dy: 0), hosts: [primary, upper]))
    #expect(!DisplayBoundary.isExtended(right.offsetBy(dx: -1512, dy: -900), hosts: [primary, upper]))
    #expect(!DisplayBoundary.isExtended(primary, hosts: [primary]))
    #expect(!DisplayBoundary.isExtended(right, hosts: []))
    #expect(!DisplayBoundary.isExtended(right.insetBy(dx: 1, dy: 1), hosts: [primary]))
}

@Test func disconnectRevokesOutstandingRequestsWithoutChangingOwnership() throws {
    var control = Control()
    let ticket = control.revision
    control.invalidate()
    #expect(throws: Failure.self) { try control.check(ticket) }
    try control.check(control.revision)
    try control.request("Check this window")
    control.invalidate()
    #expect(control.owner == .waiting)
    #expect(control.message == "Check this window")
    control.take()
    control.invalidate()
    #expect(control.owner == .human)
    #expect(throws: Failure.self) { try control.check(control.revision) }
}

@Test func nativeToolsCannotSelectAnArbitraryTargetOrSupplyInputEvents() throws {
    try Tool.validate("mac_read", ["id": Int(UInt32.max)])
    try Tool.validate("mac_set_text", ["x": 0, "y": 0, "text": "Test"])
    for (name, args): (String, Object) in [
        ("mac_status", ["private": true]), ("mac_move", ["id": 8, "x": -1, "y": 0]),
        ("mac_read", ["id": Int(UInt32.max) + 1]), ("mac_capture", ["window": 2]),
        ("mac_press", ["x": 10, "y": 10, "pid": 42]), ("mac_key", ["key": "Enter"]),
        ("mac_set_text", ["x": 1, "y": 1, "text": "Text", "paste": true]),
        ("mac_help", ["message": String(repeating: "A", count: 241)]),
    ] {
        #expect(throws: Failure.self) { try Tool.validate(name, args) }
    }
}
