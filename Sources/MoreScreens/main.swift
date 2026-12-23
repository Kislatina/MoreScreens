import AppKit
import ScreenCore
import SwiftUI
import UserNotifications

extension Notification.Name {
    static let openScreenLink = Notification.Name("OpenScreenLink")
}

final class ViewerWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "w": performClose(nil)
        case "l": NotificationCenter.default.post(name: .openScreenLink, object: nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let service = Service()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let edit = NSMenu(title: "Edit")
        let root = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        root.submenu = edit
        menu.addItem(root)
        for (title, action, key) in [
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = menu
        signal(SIGPIPE, SIG_IGN)
        do { try service.start() } catch is Channel.AlreadyServing {
            // The first instance may still be binding its socket.
            exit(EXIT_SUCCESS)
        } catch { service.error = error.localizedDescription }
        UNUserNotificationCenter.current().delegate = self
        Task { await service.registerInstalledAppOnce() }
        if !CommandLine.arguments.contains("--background") { show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func show() {
        if window == nil {
            if let paused = service.screens.first(where: { $0.control.owner == .waiting }),
                service.current.control.owner != .waiting
            {
                service.current = paused
            }
            let view = Viewer(service: service)
            let controller = NSHostingController(rootView: view)
            let panel = ViewerWindow(contentViewController: controller)
            panel.title = "MoreScreens"
            panel.styleMask = [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView]
            panel.titlebarAppearsTransparent = true
            panel.toolbarStyle = .unified
            panel.isReleasedWhenClosed = false
            panel.setContentSize(NSSize(width: 1120, height: 740))
            panel.center()
            panel.setFrameAutosaveName("MoreScreens Viewer")
            panel.delegate = self
            window = panel
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Task {
            await service.permissions()
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        service.current.monitoring = window?.occlusionState.contains(.visible) == true
    }

    func windowWillClose(_ notification: Notification) {
        service.screens.forEach { $0.monitoring = false }
        window?.contentViewController = nil
        window = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        service.screens.forEach { $0.browser?.closeBrowser() }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let name = response.notification.request.identifier
        await MainActor.run {
            if let screen = service.screens.first(where: { $0.name == name }) { service.current = screen }
            show()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
