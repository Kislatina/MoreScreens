import AppKit
import Network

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
                ? "test app" : app.bundleIdentifier == "com.google.Chrome" ? "Chrome" : "other app"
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

let native = CommandLine.arguments.contains("--native")
let prefix = native ? "mac_" : "screen_"
let installed = native && CommandLine.arguments.contains("--installed")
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

func request(_ screen: String, _ method: String, _ params: DictionaryJSON) throws -> DictionaryJSON {
    let step = params["name"] as? String ?? method
    host.sample(step)
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = helper
    process.arguments = ["--screen", screen]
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
func call(_ screen: String, _ name: String, _ args: DictionaryJSON = [:]) throws -> String {
    let result = try request(screen, "tools/call", ["name": prefix + name, "arguments": args])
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

func browserCheck() throws {
    // Exercise the packaged bridge. The fixture accepts connections only on IPv4 loopback.
    let page = """
        <!doctype html><meta charset="utf-8"><title>MoreScreens input test</title>
        <style>body{margin:0;height:3000px}input{width:350px;height:60px}</style>
        <input id="field"><main id="state">Ready</main><p id="saved"></p>
        <script>
        saved.textContent = localStorage.getItem('saved') || 'No profile state'
        field.oninput = () => { state.textContent = field.value; localStorage.setItem('saved',field.value) }
        field.onkeydown = e => { if(e.key==='Enter') state.textContent = 'Submitted ' + field.value }
        onscroll = () => state.textContent = 'Scrolled ' + window.scrollY
        </script>
        """
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let queue = DispatchQueue(label: "local-fixture")
    let ready = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
    listener.newConnectionHandler = { connection in
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { _, _, _, _ in
            let header =
                "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(
                content: Data((header + page).utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
    listener.start(queue: queue)
    check(ready.wait(timeout: .now() + 4) == .success, "Could not start the test page.")
    let address = "http://127.0.0.1:\(listener.port!.rawValue)/"
    func expectPage(_ screen: String, _ expected: String) throws {
        for _ in 0..<20 {
            if try call(screen, "read").contains(expected) { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        check(false, "Expected page text '\(expected)'")
    }

    let a = "CheckA"
    let b = "CheckB"
    let initReply = try request(
        a, "initialize",
        [
            "protocolVersion": "2025-11-25", "capabilities": DictionaryJSON(),
            "clientInfo": ["name": "smoke", "version": "1"],
        ])
    check(initReply["protocolVersion"] as? String == "2025-11-25", "Protocol negotiation failed.")
    let tools = try request(a, "tools/list", [:])["tools"] as! [DictionaryJSON]
    check(tools.count == 20, "Unexpected tool count.")
    for name in [a, b] {
        let status = try object(call(name, "status"))
        check(
            (status["windows"] as? [DictionaryJSON])?.isEmpty == true,
            "Start with empty, agent-controlled CheckA and CheckB preview screens.")
    }
    let first = try object(call(a, "open", ["url": address]))["front"] as! Int
    try expectPage(a, "Ready")
    try call(a, "click", ["x": 80, "y": 70])
    try call(a, "type", ["text": "Input 42"])
    try call(a, "key", ["key": "Enter"])
    try expectPage(a, "Submitted Input 42")
    try call(a, "capture")
    let other = try object(call(b, "open", ["url": address]))["front"] as! Int
    try expectPage(b, "No profile state")
    let second = try object(call(a, "open", ["url": address]))["front"] as! Int
    try expectPage(a, "Input 42")
    try call(a, "drag", ["x": 500, "y": 100, "toX": 620, "toY": 180])
    let status = try object(call(a, "status"))
    let bounds = (status["windows"] as! [DictionaryJSON]).last!
    check(bounds["x"] as? Int == 240 && bounds["y"] as? Int == 160, "Drag did not move the window.")
    try call(a, "capture")
    try call(a, "window", ["id": second, "action": "close"])
    try call(a, "move", ["x": 600, "y": 480])
    try call(a, "scroll", ["x": 600, "y": 480, "dy": 280])
    try expectPage(a, "Scrolled")
    try call(a, "window", ["id": first, "action": "close"])
    try call(b, "window", ["id": other, "action": "close"])
    listener.cancel()
}

func nativeCheck() throws {
    let fixture = URL(fileURLWithPath: ".build/DisplayFixture.app").standardizedFileURL
    let id = "app.morescreens.testwindow"
    check(Bundle(url: fixture)?.bundleIdentifier == id, "Build the test window with scripts/fixture.sh.")
    check(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty, "Fixture is already running.")
    let initial = try object(call("Main", "status"))
    check(
        initial["owner"] as? String == "agent" && initial["busy"] as? Bool == false,
        "Release the test display before testing.")
    check(
        initial["accessibility"] as? Bool == true && initial["screenRecording"] as? Bool == true,
        "Grant Accessibility and Screen Recording to MoreScreens first.")
    check((initial["windows"] as? [DictionaryJSON] ?? []).isEmpty, "Use an empty test display.")
    let opened = try object(call("Main", "open", ["app": fixture.path]))
    let windows = opened["windows"] as! [DictionaryJSON]
    check(windows.count == 1 && windows.first?["app"] as? String == "DisplayFixture", "Unexpected native window.")
    let window = windows[0]["id"] as! Int
    let placed = try object(call("Main", "move", ["id": window, "x": 110, "y": 120]))
    guard let moved = (placed["windows"] as? [DictionaryJSON])?.first(where: { $0["id"] as? Int == window }) else {
        check(false, "Window disappeared during placement.")
        return
    }
    check(moved["x"] as? Int == 110 && moved["y"] as? Int == 120, "Window did not move.")
    func controls() throws -> [DictionaryJSON] {
        try object(call("Main", "read", ["id": window]))["controls"] as! [DictionaryJSON]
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
            "Main", "tools/call",
            ["name": "mac_set_text", "arguments": point(target).merging(["text": "No"]) { _, v in v }])
        check(rejected["isError"] as? Bool == true, "Unsupported input was accepted.")
    }
    var args = point(field)
    args["text"] = "Hello"
    try call("Main", "set_text", args)
    try call("Main", "press", point(apply))
    host.settle("Apply")
    let result = try controls()
    check(result.contains { $0["value"] as? String == "Received Hello" }, "Apply did not update the label.")
    try call("Main", "capture")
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

if native { try nativeCheck() } else { try browserCheck() }
host.verify()
print(
    native
        ? "PASS: native launch, move, AX read, input, rejection, press and display pixels."
        : "PASS: browser input, screenshots, windows, drag, scroll and profile isolation.")
print("No observed foreground, primary display, pointer, click or key-down changes.")
