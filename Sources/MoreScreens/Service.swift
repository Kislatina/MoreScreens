import ScreenCore
import ServiceManagement
import SwiftUI
import UserNotifications

@Observable @MainActor
final class Service {
    let group = DisplayGroup()
    var mac: MacDisplay { group.current }
    var error: String?
    var connected = false
    var loginStatus = Service.login.status
    var notifications = UNAuthorizationStatus.notDetermined
    static let login = SMAppService.mainApp

    func start() throws {
        try Channel.start { [weak self] request, reply in
            Task { @MainActor in
                do {
                    guard let self, let tool = request["tool"] as? String,
                        let args = request["arguments"] as? Object
                    else { throw Failure("Invalid request.") }
                    try Tool.validate(tool, args)
                    let activity = ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiatedAllowingIdleSystemSleep], reason: "Run a screen action")
                    defer { ProcessInfo.processInfo.endActivity(activity) }
                    let number = args["display"] as? Int ?? 1
                    reply(try await self.group.screens[number - 1].call(tool, args))
                } catch { reply(Reply.text(error.localizedDescription, error: true)) }
            }
        }
        connected = true
    }

    func registerInstalledAppOnce() async {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier == "app.morescreens.desktop",
            Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications",
            !defaults.bool(forKey: "checkedMainLogin")
        else { return }

        // Version 1 used a LaunchAgent. Keep its plist only to retire that
        // registration. Never turn a disabled login preference back on.
        let previous = SMAppService.agent(plistName: "app.morescreens.login.plist")
        let migrate = previous.status == .enabled
        if Self.login.status == .notRegistered && (migrate || !defaults.bool(forKey: "checkedLogin")) {
            await setLogin(true)
            guard Self.login.status == .enabled || Self.login.status == .requiresApproval else { return }
        }
        if migrate {
            do { try await previous.unregister() } catch {
                self.error = error.localizedDescription
                return
            }
        }
        defaults.set(true, forKey: "checkedMainLogin")
    }

    func setLogin(_ enabled: Bool) async {
        do {
            if enabled { try Self.login.register() } else { try await Self.login.unregister() }
            UserDefaults.standard.set(true, forKey: "checkedLogin")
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
