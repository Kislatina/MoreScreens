import AppKit
import ScreenCore
import SwiftUI
import UserNotifications

final class ViewerWindow: NSWindow {
    // WindowServer can demote an accessory window when it adds a monitor.
    // Only guard an explicit user connection. An MCP launch must never raise the viewer.
    func prepareForDisplayChange() async throws {
        guard isKeyWindow, NSApp.isActive, level == .normal else { return }
        let start = ProcessInfo.processInfo.systemUptime
        level = .floating
        Task { @MainActor [weak self] in
            // Let AppKit finish processing the display and activation notifications.
            try? await Task.sleep(for: .milliseconds(750))
            guard let self else { return }
            self.level = .normal
            guard self.isVisible, !self.isMiniaturized, !NSApp.isHidden, !NSApp.isActive else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            // A subsequent click or keyboard switch takes priority.
            guard
                ![CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains(where: {
                    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < elapsed
                })
            else { return }
            self.makeKeyAndOrderFront(nil)
            self.orderFrontRegardless()
            NSApp.activate()
        }
        // Commit the window level before synchronous display configuration blocks AppKit.
        try await Task.sleep(for: .milliseconds(32))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        guard event.charactersIgnoringModifiers == "w" else { return super.performKeyEquivalent(with: event) }
        performClose(nil)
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
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        do { try service.start() } catch is Channel.AlreadyServing {
            // The first instance may still be binding its socket.
            exit(EXIT_SUCCESS)
        } catch { service.error = error.localizedDescription }
        AppUpdates.shared.start()
        UNUserNotificationCenter.current().delegate = self
        Task { await service.registerInstalledAppOnce() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(layoutChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !login && !CommandLine.arguments.contains("--background") {
            Task { @MainActor in self.show() }
        }
    }

    @objc private func layoutChanged() {
        service.group.validate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func show() {
        if window == nil {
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
        if !NSApp.isActive { window?.orderFrontRegardless() }
        NSApp.activate()
        Task {
            await service.permissions()
        }
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
        // An accessory app can otherwise remain the keyboard owner with no UI.
        if NSApp.isActive { NSApp.hide(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        service.group.shutdown()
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
        let id = response.notification.request.identifier
        await MainActor.run {
            if let screen = service.group.screens.first(where: { $0.session.name == id }) {
                service.group.select(screen)
            }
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
