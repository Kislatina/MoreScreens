import ScreenCore
import ServiceManagement
import SwiftUI

struct Connection: View {
    let service: Service
    let name: String
    @Environment(\.dismiss) var dismiss
    @State private var copied = false
    @State private var format = 0

    var config: String {
        let path = Bundle.main.bundleURL.appending(path: "Contents/Helpers/morescreens-mcp").path
        if format == 0 {
            let quoted = path.replacingOccurrences(of: "'", with: "'\\''")
            return "codex mcp add morescreens-\(name.lowercased()) -- '\(quoted)' --screen \(name)"
        }
        let entry: Object = ["command": path, "args": ["--screen", name]]
        let json = ["mcpServers": ["morescreens-\(name.lowercased())": entry]]
        let data = try? JSONSerialization.data(
            withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect to \(name)").font(.title2.weight(.semibold))
            Picker("Client", selection: $format) {
                Text("Codex CLI").tag(0)
                Text("MCP JSON").tag(1)
            }
            .labelsHidden().pickerStyle(.segmented)
            .onChange(of: format) { copied = false }
            Text(
                format == 0
                    ? "Run this command in Terminal, then open a new Codex session."
                    : "Merge this entry into your client’s MCP configuration and reconnect."
            )
            .fixedSize(horizontal: false, vertical: true)
            Text(config).font(.system(.body, design: .monospaced))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(.quaternary, in: .rect(cornerRadius: 12))
            Text(
                "Clients can access this browser and the shared Mac display under agent control. Only connect trusted clients."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if service.notifications == .notDetermined {
                Button("Enable help notifications…", systemImage: "bell") {
                    Task { await service.enableNotifications() }
                }.buttonStyle(.link)
            }
            HStack {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(
                    copied ? "Copied" : format == 0 ? "Copy Command" : "Copy JSON",
                    systemImage: copied ? "checkmark" : "doc.on.doc"
                ) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(config, forType: .string)
                }.buttonStyle(.glassProminent)
            }
        }
        .padding(24).frame(width: 490)
    }
}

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
                        "Closing the viewer leaves your screens running. Reopen MoreScreens from Applications or Spotlight."
                    )
                }
                if AppUpdates.shared.enabled { UpdateSettings() }
                Section("On this Mac") {
                    LabeledContent("MCP service", value: service.connected ? "Running" : "Unavailable")
                    LabeledContent(
                        "Browser", value: ChromePipe.executable == nil ? "Install Chrome or Chromium" : "Available")
                    LabeledContent("Screen size", value: "1440 × 900")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 450, height: 540)
        .task { await service.permissions() }
        .onChange(of: state) { Task { await service.permissions() } }
    }
}

struct EntrySheet: View {
    let isName: Bool
    let submit: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) var dismiss
    @FocusState private var focused: Bool
    var value: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalized: String {
        if isName || value.contains("://") { return value }
        if value.hasPrefix("localhost") || value.hasPrefix("127.0.0.1") { return "http://" + value }
        return "https://" + value
    }
    var valid: Bool { isName ? Screen.validName(value) : !value.isEmpty && (try? Screen.webURL(normalized)) != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isName ? "New Screen" : "Open Link").font(.title2.weight(.semibold))
            TextField(isName ? "Screen name" : "Web address", text: $text)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
            if !value.isEmpty && !valid {
                Text(
                    isName
                        ? "Start with a letter or digit. Use up to 32 letters, digits, hyphens or underscores."
                        : "Enter a valid HTTP or HTTPS address."
                ).foregroundStyle(.red)
            } else {
                Text(
                    isName
                        ? "Each screen has a separate browser profile."
                        : "You’ll take control. Return the screen when it’s ready for your agent."
                )
                .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isName ? "Create" : "Open") {
                    submit(normalized)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(24).frame(width: 410).onAppear { focused = true }
    }
}
