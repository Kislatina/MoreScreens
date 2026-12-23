import ScreenCore
import ServiceManagement
import SwiftUI
import UserNotifications

@Observable @MainActor
final class Service {
    var screens: [Desktop] = []
    var current: Desktop
    var error: String?
    var connected = false
    var loginStatus = Service.login.status
    var notifications = UNAuthorizationStatus.notDetermined
    static let login = SMAppService.agent(plistName: "app.morescreens.login.plist")

    init() {
        let names = UserDefaults.standard.stringArray(forKey: "screens") ?? ["Main"]
        let saved = names.filter(Screen.validName).prefix(8).map { Desktop($0) }
        let main = saved.first ?? Desktop("Main")
        current = main
        screens = saved.isEmpty ? [main] : saved
    }

    func screen(_ name: String) throws -> Desktop {
        guard Screen.validName(name) else {
            throw Failure("Use 1–32 letters, digits, hyphens or underscores. Start with a letter or digit.")
        }
        if let existing = screens.first(where: { $0.name.lowercased() == name.lowercased() }) { return existing }
        guard screens.count < 8 else { throw Failure("Remove a screen first (limit 8).") }
        let screen = Desktop(name)
        screens.append(screen)
        save()
        return screen
    }

    func save() { UserDefaults.standard.set(screens.map(\.name), forKey: "screens") }

    func remove(_ screen: Desktop) {
        guard screens.count > 1 else { return }
        screen.take()
        screen.browser?.closeBrowser()
        screens.removeAll { $0 === screen }
        if current === screen { current = screens[0] }
        save()
    }

    func start() throws {
        try Channel.start { [weak self] request, reply in
            Task { @MainActor in
                do {
                    guard let self, let name = request["screen"] as? String, let tool = request["tool"] as? String,
                        let args = request["arguments"] as? Object
                    else { throw Failure("Invalid request.") }
                    try Tool.validate(tool, args)
                    let screen = try self.screen(name)
                    let activity = ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiatedAllowingIdleSystemSleep], reason: "Run a screen action")
                    defer { ProcessInfo.processInfo.endActivity(activity) }
                    reply(try await screen.call(tool, args))
                } catch { reply(Reply.text(error.localizedDescription, error: true)) }
            }
        }
        connected = true
    }

    func registerInstalledAppOnce() async {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier == "app.morescreens.desktop",
            Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications",
            !defaults.bool(forKey: "checkedLogin")
        else { return }
        defaults.set(true, forKey: "checkedLogin")
        guard Self.login.status == .notRegistered else { return }
        await setLogin(true)
    }

    func setLogin(_ enabled: Bool) async {
        do {
            if enabled { try Self.login.register() } else { try await Self.login.unregister() }
        } catch { self.error = error.localizedDescription }
        loginStatus = Self.login.status
    }

    func permissions() async {
        loginStatus = Self.login.status
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func enableNotifications() async {
        do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } catch
        { self.error = error.localizedDescription }
        await permissions()
    }
}
