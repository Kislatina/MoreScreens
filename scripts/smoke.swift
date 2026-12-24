import AppKit

typealias DictionaryJSON = [String: Any]

func check(_ expression: @autoclosure () -> Bool, _ message: String) {
    if !expression() {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        exit(1)
    }
}

// Keep the main run loop moving while a helper is working. Notifications
// catch brief activations. Sample pointer position and event counters as well.
// Never collect key values, window titles, or the user's display contents.
final class HostProbe {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let cursor = CGEvent(source: nil)?.location
    let primary = CGMainDisplayID()
    let frame = CGDisplayBounds(CGMainDisplayID())
    let events = counters()
    let hid = counters(.hidSystemState)
    var changes: [String: String] = [:]
    var step = "start"
    var samples = 0

    static func counters(_ state: CGEventSourceStateID = .combinedSessionState) -> [UInt32] {
        [CGEventType.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown].map {
            CGEventSource.counterForEventType(state, eventType: $0)
        }
    }

    init() {
        check(front != nil && cursor != nil, "Host observations unavailable.")
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc func activated(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.processIdentifier != front
        {
            let category =
                app.bundleIdentifier?.hasPrefix("app.morescreens.") == true
                ? "test app" : "other app"
            record("activated " + category)
        }
    }

    func record(_ key: String) {
        if changes[key] == nil { changes[key] = step }
    }

    func sample(_ name: String) {
        step = name
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        samples += 1
        if front != NSWorkspace.shared.frontmostApplication?.processIdentifier { record("foreground") }
        if cursor != CGEvent(source: nil)?.location { record("pointer") }
        if primary != CGMainDisplayID() || frame != CGDisplayBounds(primary) || CGDisplayIsInMirrorSet(primary) != 0 {
            record("primary display")
        }
        let now = Self.counters()
        let hardware = Self.counters(.hidSystemState)
        for (index, label) in ["motion", "left click", "right click", "key down"].enumerated() {
            if now[index] != events[index] { record(label) }
            if hardware[index] != hid[index] { record("HID " + label) }
        }
    }

    func settle(_ name: String, seconds: TimeInterval = 0.2) {
        let until = Date().addingTimeInterval(seconds)
        repeat {
            sample(name)
            Thread.sleep(forTimeInterval: 0.005)
        } while Date() < until
    }

    func verify() {
        settle("finish")
        print("Host samples:", samples)
        for key in changes.keys.sorted() { print("Changed:", key, "during", changes[key]!) }
        check(changes.isEmpty, "Host activity detected. Repeat with the Mac idle to distinguish outside input.")
    }
}

let installed = CommandLine.arguments.contains("--installed")
let bundle = installed ? "/Applications/MoreScreens.app" : "dist/MoreScreensPreview.app"
let helper = URL(fileURLWithPath: bundle + "/Contents/Helpers/morescreens-mcp")
var lastImage: NSBitmapImageRep?
if CommandLine.arguments.contains("--wait-for-idle") {
    let deadline = Date().addingTimeInterval(60)
    while [CGEventType.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown].contains(where: {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < 3
    }) {
        check(Date() < deadline, "No idle interval available.")
        Thread.sleep(forTimeInterval: 0.25)
    }
}
let host = HostProbe()
host.settle("baseline")
if CommandLine.arguments.contains("--baseline") {
    host.settle("no MCP activity", seconds: 4)
    host.verify()
    print("PASS: idle baseline.")
    exit(0)
}

func request(_ method: String, _ params: DictionaryJSON) throws -> DictionaryJSON {
    let step = params["name"] as? String ?? method
    host.sample(step)
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = helper
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    var data = try JSONSerialization.data(
        withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as DictionaryJSON)
    data.append(10)
    try input.fileHandleForWriting.write(contentsOf: data)
    try input.fileHandleForWriting.close()
    var reply = Data()
    let handle = output.fileHandleForReading
    var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
    while true {
        host.sample(step)
        let count = poll(&fd, 1, 5)
        if count < 0 && errno == EINTR { continue }
        check(count >= 0, "Bridge pipe failed.")
        if count == 0 { continue }
        let chunk = handle.availableData
        if chunk.isEmpty { break }
        reply.append(chunk)
    }
    process.waitUntilExit()
    check(process.terminationStatus == 0, "Bridge exited abnormally.")
    let object = try JSONSerialization.jsonObject(with: reply) as! DictionaryJSON
    check(object["id"] as? Int == 1, "Response id changed.")
    return object["result"] as! DictionaryJSON
}

@discardableResult
func call(_ name: String, _ args: DictionaryJSON = [:]) throws -> String {
    let result = try request("tools/call", ["name": "mac_" + name, "arguments": args])
    let content = (result["content"] as! [DictionaryJSON])[0]
    let text = content["text"] as? String ?? ""
    check(result["isError"] as? Bool != true, "\(name): \(text)")
    if name == "capture" {
        let data = Data(base64Encoded: content["data"] as! String)!
        let image = NSBitmapImageRep(data: data)
        check(image?.pixelsWide == 1440 && image?.pixelsHigh == 900, "Unexpected capture dimensions.")
        lastImage = image
    }
    return text
}

func object(_ text: String) throws -> DictionaryJSON {
    try JSONSerialization.jsonObject(with: Data(text.utf8)) as! DictionaryJSON
}

func checkProtocol() throws {
    let initReply = try request(
        "initialize",
        [
            "protocolVersion": "2025-11-25", "capabilities": DictionaryJSON(),
            "clientInfo": ["name": "smoke", "version": "1"],
        ])
    check(initReply["protocolVersion"] as? String == "2025-11-25", "Protocol negotiation failed.")
    let tools = try request("tools/list", [:])["tools"] as! [DictionaryJSON]
    check(
        tools.count == 8 && tools.allSatisfy { ($0["name"] as? String)?.hasPrefix("mac_") == true },
        "Unexpected tools.")
}

func nativeCheck() throws {
    let fixture = URL(fileURLWithPath: ".build/DisplayFixture.app").standardizedFileURL
    let id = "app.morescreens.testwindow"
    check(Bundle(url: fixture)?.bundleIdentifier == id, "Build the test window with scripts/fixture.sh.")
    check(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty, "Fixture is already running.")
    let initial = try object(call("status"))
    check(
        initial["owner"] as? String == "agent" && initial["busy"] as? Bool == false,
        "Release the test display before testing.")
    check(
        initial["accessibility"] as? Bool == true && initial["screenRecording"] as? Bool == true,
        "Grant Accessibility and Screen Recording to MoreScreens first.")
    check((initial["windows"] as? [DictionaryJSON] ?? []).isEmpty, "Use an empty test display.")
    if initial["connected"] as? Bool == false {
        check(initial["autoConnect"] as? Bool == true, "Reconnect the display in MoreScreens first.")
        let missing = try request(
            "tools/call",
            [
                "name": "mac_open", "arguments": ["app": "/missing/MoreScreensTest.app"],
            ])
        check(missing["isError"] as? Bool == true, "An invalid target was accepted.")
        let status = try object(call("status"))
        check(status["connected"] as? Bool == false, "An invalid target attached a display.")
    }
    let opened = try object(call("open", ["app": fixture.path]))
    let windows = opened["windows"] as! [DictionaryJSON]
    check(windows.count == 1 && windows.first?["app"] as? String == "DisplayFixture", "Unexpected native window.")
    let window = windows[0]["id"] as! Int
    let reused = try object(call("open", ["app": id]))
    let current = reused["windows"] as? [DictionaryJSON]
    check(current?.count == 1 && current?.first?["id"] as? Int == window, "Expected the existing display window.")
    let placed = try object(call("move", ["id": window, "x": 110, "y": 120]))
    guard let moved = (placed["windows"] as? [DictionaryJSON])?.first(where: { $0["id"] as? Int == window }) else {
        check(false, "Window disappeared during placement.")
        return
    }
    check(moved["x"] as? Int == 110 && moved["y"] as? Int == 120, "Window did not move.")
    func controls() throws -> [DictionaryJSON] {
        try object(call("read", ["id": window]))["controls"] as! [DictionaryJSON]
    }
    let items = try controls()
    guard let field = items.first(where: { $0["role"] as? String == "AXTextField" && $0["secure"] == nil }),
        let secure = items.first(where: { $0["secure"] as? Bool == true }),
        let apply = items.first(where: { $0["label"] as? String == "Apply" })
    else {
        check(false, "Missing accessible controls.")
        return
    }
    func point(_ item: DictionaryJSON) -> DictionaryJSON { ["x": item["x"]!, "y": item["y"]!] }
    check(secure["value"] == nil, "Secure field exposed a value.")
    for target in [apply, secure] {
        let rejected = try request(
            "tools/call",
            ["name": "mac_set_text", "arguments": point(target).merging(["text": "No"]) { _, v in v }])
        check(rejected["isError"] as? Bool == true, "Unsupported input was accepted.")
    }
    var args = point(field)
    args["text"] = "Hello"
    try call("set_text", args)
    try call("press", point(apply))
    host.settle("Apply")
    let result = try controls()
    check(result.contains { $0["value"] as? String == "Received Hello" }, "Apply did not update the label.")
    try call("capture")
    let height = moved["height"] as! Int
    let marker = lastImage?.colorAt(x: 110 + 405, y: 120 + height - 35)?.usingColorSpace(.deviceRGB)
    check(
        (marker?.greenComponent ?? 0) > 0.8 && (marker?.redComponent ?? 1) < 0.2,
        "Capture does not contain the fixture's result marker.")
    if !CommandLine.arguments.contains("--keep") {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
        where app.bundleURL?.path == fixture.path {
            _ = app.terminate()
        }
    }
}

try checkProtocol()
try nativeCheck()
host.verify()
print("PASS: native launch, move, AX read, input, rejection, press and display pixels.")
print("No observed foreground, primary display, pointer, click or key-down changes.")
