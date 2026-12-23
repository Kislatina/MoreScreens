import AppKit
import Observation
import ScreenCore

@Observable @MainActor
final class Page: Identifiable {
    let id: Int
    let target: String
    let session: String
    let browser: ChromePipe
    var box: WindowBox
    var url = ""
    var title = ""
    var image: CGImage?
    var loading = false
    var host: String { URL(string: url)?.host ?? "New window" }

    init(id: Int, index: Int, target: String, session: String, browser: ChromePipe) {
        self.id = id
        self.box = WindowBox(index: index)
        self.target = target
        self.session = session
        self.browser = browser
    }

    var description: Object {
        let f = box.frame
        return [
            "id": id, "url": url, "title": title, "loading": loading, "maximized": box.maximized,
            "x": Int(f.minX), "y": Int(f.minY), "width": Int(f.width), "height": Int(f.height),
            "contentTop": Int(box.viewport.minY),
        ]
    }

    @discardableResult
    func send(_ method: String, _ params: Object = [:]) async throws -> Object {
        try await browser.call(method, params, session: session)
    }

    func resize() async throws {
        let size = box.viewport.size
        try await send(
            "Emulation.setDeviceMetricsOverride",
            [
                "width": Int(size.width), "height": Int(size.height), "deviceScaleFactor": 1, "mobile": false,
            ])
    }

    func navigate(_ address: URL) async throws {
        let result = try await send("Page.navigate", ["url": address.absoluteString])
        if let message = result["errorText"] as? String { throw Failure("Navigation failed: \(message)") }
    }

    func history(_ distance: Int, revisionCheck: () throws -> Void) async throws {
        let info = try await send("Page.getNavigationHistory")
        guard let entries = info["entries"] as? [Object], let index = info["currentIndex"] as? Int,
            entries.indices.contains(index + distance), let id = entries[index + distance]["id"]
        else { return }
        try revisionCheck()
        try await send("Page.navigateToHistoryEntry", ["entryId": id])
    }

    func read(offset: Int) async throws -> String {
        // This fixed expression receives no code from MCP clients.
        let expression = """
            (() => {
              const links = Array.from(document.links).slice(0, 100)
                .map(a => (a.innerText || a.title || '').trim() + ' ' + a.href)
              const text = (document.body?.innerText || '') + '\\n\\nLinks\\n' + links.join('\\n')
              return text.slice(\(offset), \(offset + 12000))
            })()
            """
        let data = try await send(
            "Runtime.evaluate", ["expression": expression, "returnByValue": true, "timeout": 2000])
        guard let value = (data["result"] as? Object)?["value"] as? String else {
            throw Failure("Could not read the page.")
        }
        return value
    }

    func snapshot(preview: Bool) async throws {
        var parameters: Object = [
            "format": preview ? "jpeg" : "png", "fromSurface": true, "captureBeyondViewport": false,
        ]
        if preview { parameters["quality"] = 83 }
        let result = try await send("Page.captureScreenshot", parameters)
        guard let base64 = result["data"] as? String, let data = Data(base64Encoded: base64),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let frame = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Failure("Could not decode the browser frame.") }
        image = frame
    }

    func mouse(
        _ type: String, at point: CGPoint, button: String = "none", count: Int = 0,
        dx: Double = 0, dy: Double = 0, modifiers: Int = 0
    ) async throws {
        let local = box.local(point)
        var params: Object = [
            "type": type, "x": local.x, "y": local.y, "button": button, "clickCount": count, "modifiers": modifiers,
        ]
        if type == "mouseWheel" {
            params["deltaX"] = dx
            params["deltaY"] = dy
        }
        params["buttons"] = type == "mouseReleased" ? 0 : (["left": 1, "right": 2, "middle": 4][button] ?? 0)
        try await send("Input.dispatchMouseEvent", params)
    }

    func key(_ chord: String) async throws {
        var params = try KeyStroke(chord).parameters
        params["type"] = params["text"] == nil ? "rawKeyDown" : "keyDown"
        try await send("Input.dispatchKeyEvent", params)
        params.removeValue(forKey: "text")
        params.removeValue(forKey: "commands")
        params["type"] = "keyUp"
        try await send("Input.dispatchKeyEvent", params)
    }
}
