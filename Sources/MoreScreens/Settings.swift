import ScreenCore
import ServiceManagement
import SwiftUI

struct Preferences: View {
    @Bindable var service: Service
    @Environment(\.dismiss) var dismiss
    @Environment(\.controlActiveState) var state
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .horizontal], 22)
            Form {
                Section {
                    Toggle(
                        "Start at login",
                        isOn: Binding(
                            get: { [.enabled, .requiresApproval].contains(service.loginStatus) },
                            set: { enabled in Task { await service.setLogin(enabled) } }
                        )
                    ).disabled(Bundle.main.bundleIdentifier == "app.morescreens.preview")
                    if service.loginStatus == .requiresApproval {
                        Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    LabeledContent("Help notifications") {
                        switch service.notifications {
                        case .notDetermined:
                            Button("Enable…") { Task { await service.enableNotifications() } }
                        case .denied:
                            Button("Open Settings…") {
                                if let url = URL(
                                    string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id="
                                        + (Bundle.main.bundleIdentifier ?? ""))
                                {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        default: Text("Enabled")
                        }
                    }
                } footer: {
                    Text(
                        "Closing the viewer keeps your displays connected. Reopen MoreScreens from Applications or Spotlight."
                    )
                }
                Section {
                    Picker(
                        "Display layout",
                        selection: Binding(
                            get: { service.group.mode }, set: { service.group.chooseLayout($0) }
                        )
                    ) {
                        Text("One shared monitor").tag(DisplayLayout.shared)
                        Text("Separate monitors").tag(DisplayLayout.separate)
                    }
                    .disabled(!service.group.canChangeMode)
                } footer: {
                    Text(
                        service.group.mode == .shared
                            ? "Connect once in the viewer. Adding another workspace leaves the Mac’s display layout unchanged."
                            : "Each display connects a new monitor. macOS may briefly resize or flash the main screen."
                    )
                    if !service.group.canChangeMode { Text("Disconnect all displays to change this setting.") }
                }
                if AppUpdates.shared.enabled { UpdateSettings() }
                Section("On this Mac") {
                    LabeledContent("MCP service", value: service.connected ? "Running" : "Unavailable")
                    LabeledContent("Connected displays", value: String(service.group.connectedNumbers.count))
                    LabeledContent("Resolution", value: "\(Screen.width) × \(Screen.height)")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 460, height: 660)
        .task { await service.permissions() }
        .onChange(of: state) { Task { await service.permissions() } }
    }
}
