import AppKit
import Observation
import ScreenCore
import UserNotifications

@Observable @MainActor
final class Desktop: Identifiable {
    let name: String
    nonisolated var id: String { name }
    var control = Control()
    var pages: [Page] = []
    var pointer = CGPoint(x: 720, y: 450)
    var pressed: Press?
    var error: String?
    var busy = false
    var monitoring = false
    var lastActivity = Date()
    var notice: String?
    var browser: ChromePipe?
    @ObservationIgnored var cancelObservation: (() -> Void)?
    @ObservationIgnored var humanQueue: Task<Void, Never>?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var lastRequest: Date?
    @ObservationIgnored private var targets: [String: Object] = [:]
    @ObservationIgnored private var createsInFlight = 0
    @ObservationIgnored private var attaching = Set<String>()

    private var lockKey: String { "manual." + name.lowercased() }
    init(_ name: String) {
        self.name = name
        if UserDefaults.standard.bool(forKey: lockKey) { control.take() }
    }

    var front: Page? { pages.last }
    var status: String {
        switch control.owner {
        case .agent: return busy ? "Working" : pages.isEmpty ? "Ready" : "Agent control"
        case .waiting: return "Needs help"
        case .human: return "Your control"
        }
    }
    var visiblePages: [Page] {
        let start = pages.lastIndex { $0.box.maximized } ?? 0
        return Array(pages.dropFirst(start))
    }
    var info: Object {
        var result: Object = [
            "screen": name, "width": Screen.width, "height": Screen.height,
            "owner": control.owner.rawValue, "busy": busy,
        ]
        if control.owner == .agent {
            result["windows"] = pages.map(\.description)
            result["front"] = front?.id
            result["cursor"] = ["x": Int(pointer.x), "y": Int(pointer.y)]
        }
        return result
    }

    func take() {
        control.take()
        cancelObservation?()
        UserDefaults.standard.set(true, forKey: lockKey)
        resetInput()
    }

    func release() {
        control.giveBack()
        UserDefaults.standard.removeObject(forKey: lockKey)
        resetInput()
        notice = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [name])
    }

    func resetInput() {
        if let press = pressed, press.hit == .page {
            let at = pointer
            Task { try? await press.page.mouse("mouseReleased", at: at, button: press.button, count: press.count) }
        }
        pressed = nil
    }

    func requestHelp(_ reason: String, statusTool: String = "screen_status") async throws -> Object {
        if let lastRequest, Date().timeIntervalSince(lastRequest) < 30 {
            throw Failure("Wait 30 seconds between help requests.")
        }
        try control.request(reason)
        UserDefaults.standard.set(true, forKey: lockKey)
        lastRequest = Date()
        let revision = control.revision
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard revision == control.revision else { return Reply.text("Control changed. Poll \(statusTool).") }
        if [.authorized, .provisional].contains(settings.authorizationStatus) {
            let message = UNMutableNotificationContent()
            message.title = "\(name) needs your help"
            message.body = reason
            message.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: name, content: message, trigger: nil))
                guard revision == control.revision else {
                    if control.owner == .agent { center.removeDeliveredNotifications(withIdentifiers: [name]) }
                    return Reply.text("Control changed. Poll \(statusTool).")
                }
                return Reply.text("Paused. Notification requested. Poll \(statusTool).")
            } catch { notice = "Notification delivery failed." }
        } else {
            notice = "Notifications are off."
        }
        return Reply.text("Paused. Open MoreScreens to help. Notifications are unavailable. Poll \(statusTool).")
    }

    private func start() async throws -> ChromePipe {
        if let browser { return browser }
        let profile = Channel.home.appending(path: "Profiles").appending(path: name.lowercased())
        let pipe = try ChromePipe(profile: profile)
        browser = pipe
        pipe.onEvent = { [weak self] in self?.event($0, $1, $2) }
        pipe.onExit = { [weak self] in
            self?.pages.removeAll()
            self?.targets.removeAll()
            self?.attaching.removeAll()
            self?.pressed = nil
            self?.browser = nil
        }
        do {
            try await pipe.call("Browser.setDownloadBehavior", ["behavior": "deny"])
            for permission in ["clipboard-read", "clipboard-write", "geolocation", "microphone", "camera"] {
                try await pipe.call(
                    "Browser.setPermission", ["permission": ["name": permission], "setting": "denied"])
            }
            try await pipe.call("Target.setDiscoverTargets", ["discover": true])
        } catch {
            pipe.closeBrowser()
            throw error
        }
        return pipe
    }

    private func event(_ method: String, _ session: String?, _ params: Object) {
        switch method {
        case "Target.targetCreated", "Target.targetInfoChanged":
            guard let info = params["targetInfo"] as? Object, info["type"] as? String == "page",
                let target = info["targetId"] as? String
            else { return }
            targets[target] = info
            if let page = pages.first(where: { $0.target == target }) {
                update(page)
            } else if method == "Target.targetCreated" {
                // A link may have opened a new window. Let explicit creates claim their target first.
                Task {
                    while createsInFlight > 0 {
                        try? await Task.sleep(for: .milliseconds(30))
                    }
                    guard let pipe = browser, targets[target] != nil, !attaching.contains(target),
                        !pages.contains(where: { $0.target == target })
                    else { return }
                    guard pages.count + attaching.count < 8 else {
                        _ = try? await pipe.call("Target.closeTarget", ["targetId": target])
                        return
                    }
                    do { _ = try await attach(target, pipe: pipe) } catch { self.error = error.localizedDescription }
                }
            }
        case "Target.targetDestroyed":
            guard let target = params["targetId"] as? String else { return }
            targets.removeValue(forKey: target)
            pages.removeAll { $0.target == target }
            if targets.isEmpty, let pipe = browser {
                Task { [weak self, weak pipe] in
                    try? await Task.sleep(for: .seconds(2))
                    guard let self, let pipe, self.browser === pipe, self.pages.isEmpty, self.targets.isEmpty,
                        self.attaching.isEmpty, self.createsInFlight == 0, !self.busy
                    else { return }
                    pipe.closeBrowser()
                }
            }
        case "Page.frameNavigated":
            if let frame = params["frame"] as? Object, frame["parentId"] == nil,
                let address = frame["url"] as? String
            {
                pages.first(where: { $0.session == session })?.url = address
            }
        case "Page.frameStartedLoading", "Page.frameStoppedLoading":
            pages.first(where: { $0.session == session })?.loading = method == "Page.frameStartedLoading"
        case "Page.javascriptDialogOpening":
            if let page = pages.first(where: { $0.session == session }) {
                Task { try? await page.send("Page.handleJavaScriptDialog", ["accept": false]) }
            }
        default: break
        }
    }

    private func update(_ page: Page) {
        if let data = targets[page.target] {
            page.title = data["title"] as? String ?? ""
            page.url = data["url"] as? String ?? ""
        }
    }

    private func attach(_ target: String, pipe: ChromePipe) async throws -> Page {
        if let page = pages.first(where: { $0.target == target }) { return page }
        guard attaching.insert(target).inserted else { throw Failure("Window is already opening.") }
        defer { attaching.remove(target) }
        do {
            let reply = try await pipe.call("Target.attachToTarget", ["targetId": target, "flatten": true])
            guard let session = reply["sessionId"] as? String else { throw Failure("Could not attach the window.") }
            let page = Page(id: nextID, index: pages.count, target: target, session: session, browser: pipe)
            nextID += 1
            try await page.send("Page.enable")
            try await page.send("Page.setInterceptFileChooserDialog", ["enabled": true])
            try await page.resize()
            update(page)
            pages.append(page)
            return page
        } catch {
            _ = try? await pipe.call("Target.closeTarget", ["targetId": target])
            throw error
        }
    }

    func check(_ revision: UInt64) throws {
        guard control.revision == revision else { throw Failure("Control changed. Check screen ownership.") }
    }

    func open(_ url: URL, revision: UInt64) async throws {
        guard pages.count + attaching.count < 8 else { throw Failure("Close a window first (limit 8).") }
        let pipe = try await start()
        try check(revision)
        let page = try await createPage(pipe)
        try check(revision)
        try await page.navigate(url)
    }

    private func createPage(_ pipe: ChromePipe) async throws -> Page {
        createsInFlight += 1
        defer { createsInFlight -= 1 }
        let result = try await pipe.call("Target.createTarget", ["url": "about:blank"])
        guard let target = result["targetId"] as? String else { throw Failure("Browser did not return a window.") }
        return try await attach(target, pipe: pipe)
    }

    func focus(_ page: Page) async throws {
        guard page !== front, let i = pages.firstIndex(where: { $0 === page }) else { return }
        pages.remove(at: i)
        pages.append(page)
        try await page.send("Page.bringToFront")
    }

    func manage(_ page: Page, action: String, at point: CGPoint, revision: UInt64) async throws {
        if action == "close" {
            try await page.browser.call("Target.closeTarget", ["targetId": page.target])
            pages.removeAll { $0 === page }
            return
        }
        try await focus(page)
        try check(revision)
        switch action {
        case "back", "forward":
            try await page.history(action == "back" ? -1 : 1) { try self.check(revision) }
        case "reload": try await page.send("Page.reload")
        case "maximize", "restore", "move":
            let previous = page.box
            if action == "move" { page.box.move(to: point) } else { page.box.maximized = action == "maximize" }
            if previous.frame.size != page.box.frame.size {
                do { try await page.resize() } catch {
                    page.box = previous
                    throw error
                }
            }
        default: break
        }
    }

    func refresh() async {
        while !Task.isCancelled {
            if monitoring && !busy {
                for page in visiblePages.reversed() where !Task.isCancelled && !busy {
                    try? await page.snapshot(preview: true)
                }
            }
            let live = control.owner == .human || Date().timeIntervalSince(lastActivity) < 10
            let interval = monitoring && !pages.isEmpty ? (live ? 50 : 200) : 300
            try? await Task.sleep(for: .milliseconds(interval))
        }
    }

    func call(_ name: String, _ args: Object) async throws -> Object {
        try Tool.validate(name, args)
        if name == "screen_status" { return try Reply.json(info) }
        let revision = control.revision
        try control.check(revision)
        guard !busy else { throw Failure("This screen is busy. Retry when screen_status is idle.") }
        busy = true
        lastActivity = Date()
        defer { busy = false }
        let result = try await execute(name, args, revision: revision)
        if name != "screen_help" { try control.check(revision) }
        return result
    }

    private func execute(_ name: String, _ args: Object, revision: UInt64) async throws -> Object {
        let point = CGPoint(x: args["x"] as? Int ?? 0, y: args["y"] as? Int ?? 0)
        let id = args["id"] as? Int
        let selected = id == nil ? front : pages.first { $0.id == id }
        if id != nil && selected == nil { throw Failure("Unknown window id.") }
        switch name {
        case "screen_open":
            let url = try Screen.webURL(args["url"] as! String)
            if let selected, id != nil {
                try await focus(selected)
                try check(revision)
                try await selected.navigate(url)
            } else {
                try await open(url, revision: revision)
            }
        case "screen_capture":
            if let delay = args["delay"] as? Int { try await Task.sleep(for: .milliseconds(delay)) }
            try check(revision)
            for page in visiblePages {
                try await page.snapshot(preview: false)
                try check(revision)
            }
            return try Reply.image(render())
        case "screen_help": return try await requestHelp(args["message"] as! String)
        case "screen_move": try await move(point, revision: revision)
        case "screen_click", "screen_drag":
            let count = args["count"] as? Int ?? 1
            for click in 1...count {
                try check(revision)
                do {
                    try await down(
                        point, button: args["button"] as? String ?? "left", count: click, revision: revision)
                    if name == "screen_drag" {
                        let end = CGPoint(x: args["toX"] as! Int, y: args["toY"] as! Int)
                        for i in 1...18 {
                            try await Task.sleep(for: .milliseconds(12))
                            try check(revision)
                            let t = CGFloat(i) / 18
                            try await move(
                                CGPoint(
                                    x: point.x + (end.x - point.x) * t,
                                    y: point.y + (end.y - point.y) * t), revision: revision)
                        }
                    }
                    try check(revision)
                    try await up(pointer)
                } catch {
                    if control.revision == revision { resetInput() }
                    throw error
                }
            }
        case "screen_scroll":
            pointer = point
            if let page = pageAt(point), page.box.hit(point) == .page {
                try await page.mouse(
                    "mouseWheel", at: point, dx: Double(args["dx"] as? Int ?? 0), dy: Double(args["dy"] as! Int))
            }
        default:
            guard let page = selected else { throw Failure("Open a page first with screen_open.") }
            switch name {
            case "screen_read": return Reply.text(try await page.read(offset: args["offset"] as? Int ?? 0))
            case "screen_window":
                try await manage(page, action: args["action"] as! String, at: point, revision: revision)
            case "screen_key": try await page.key(args["key"] as! String)
            case "screen_type": try await page.send("Input.insertText", ["text": args["text"] as! String])
            default: throw Failure("Unknown tool.")
            }
        }
        return try Reply.json(["ok": true, "front": front?.id ?? 0])
    }
}
