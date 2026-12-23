import AppKit
import Network

typealias DictionaryJSON = [String: Any]

func check(_ expression: @autoclosure () -> Bool, _ message: String) {
    if !expression() {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        exit(1)
    }
}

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
let helper = URL(fileURLWithPath: "dist/MoreScreensPreview.app/Contents/Helpers/morescreens-mcp")

func request(_ screen: String, _ method: String, _ params: DictionaryJSON) throws -> DictionaryJSON {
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
    let reply = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    check(process.terminationStatus == 0, "Bridge exited abnormally.")
    let object = try JSONSerialization.jsonObject(with: reply) as! DictionaryJSON
    check(object["id"] as? Int == 1, "Response id changed.")
    return object["result"] as! DictionaryJSON
}

@discardableResult
func call(_ screen: String, _ name: String, _ args: DictionaryJSON = [:]) throws -> String {
    let result = try request(screen, "tools/call", ["name": "screen_" + name, "arguments": args])
    let content = (result["content"] as! [DictionaryJSON])[0]
    let text = content["text"] as? String ?? ""
    check(result["isError"] as? Bool != true, "\(name): \(text)")
    if name == "capture" {
        let data = Data(base64Encoded: content["data"] as! String)!
        let image = NSBitmapImageRep(data: data)
        check(image?.pixelsWide == 1440 && image?.pixelsHigh == 900, "Unexpected capture dimensions.")
    }
    return text
}

func object(_ text: String) throws -> DictionaryJSON {
    try JSONSerialization.jsonObject(with: Data(text.utf8)) as! DictionaryJSON
}

func expectPage(_ screen: String, _ expected: String) throws {
    for _ in 0..<20 {
        if try call(screen, "read").contains(expected) { return }
        Thread.sleep(forTimeInterval: 0.1)
    }
    check(false, "Expected page text '\(expected)'")
}

let a = "CheckA"
let b = "CheckB"
let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
let cursor = NSEvent.mouseLocation
let initReply = try request(
    a, "initialize",
    [
        "protocolVersion": "2025-11-25", "capabilities": DictionaryJSON(),
        "clientInfo": ["name": "smoke", "version": "1"],
    ])
check(initReply["protocolVersion"] as? String == "2025-11-25", "Protocol negotiation failed.")
let tools = try request(a, "tools/list", [:])["tools"] as! [DictionaryJSON]
check(tools.count == 12, "Unexpected tool count.")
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
print("PASS: stdio, page interaction, screenshots, windows, drag, scroll, and profile isolation.")
print(
    "Same foreground application at start and finish:",
    front == NSWorkspace.shared.frontmostApplication?.processIdentifier)
print("Same system pointer at start and finish:", cursor == NSEvent.mouseLocation)
