import SwiftUI
import Sparkle

/// Keep the updater alive even while this accessory app has no visible windows.
@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate,
    @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = AppUpdates()
    @Published private(set) var available: String?
    @Published private(set) var canCheck = false
    private var controller: SPUStandardUpdaterController?
    private var observation: NSKeyValueObservation?

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.bundleIdentifier == "app.morescreens.desktop" else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [weak self] _, change in
            let enabled = change.newValue == true
            Task { @MainActor in self?.canCheck = enabled }
        }
        controller.startUpdater()
    }

    func check() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var enabled: Bool { controller != nil }

    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    var downloads: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    // Sparkle continues staging the signed update for installation on normal quit.
    // The banner gives people an earlier opportunity to review it and restart.
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        available = item.displayVersionString
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        available = nil
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        available = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() {
        available = nil
    }
}

struct UpdateBanner: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        if let version = updates.available {
            HStack {
                Label("Version \(version) available", systemImage: "arrow.down.circle.fill")
                    .font(.callout.weight(.medium))
                Spacer()
                if updates.canCheck {
                    Button("Update…") { updates.check() }.buttonStyle(.glassProminent)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(10)
            .background(.tint.opacity(0.1), in: .rect(cornerRadius: 14))
        }
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        Section("Software Updates") {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            Toggle("Check every two hours", isOn: $updates.automatic)
            Toggle("Download and install on quit", isOn: $updates.downloads)
                .disabled(!updates.automatic)
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        }
    }
}
