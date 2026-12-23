import ApplicationServices
import ScreenCore
import SwiftUI
import UniformTypeIdentifiers

struct MacViewer: View {
    let mac: MacDisplay
    @State private var editPoint: CGPoint?
    @State private var field: AXUIElement?
    @State private var input = ""

    var body: some View {
        Group {
            if mac.connected {
                viewer
                    .task { await mac.watch() }
                    .onDisappear { mac.image = nil }
            } else {
                setup
                    .task {
                        while !Task.isCancelled {
                            mac.permissions()
                            try? await Task.sleep(for: .seconds(1))
                        }
                    }
            }
        }
        .alert(
            "Set Field Value", isPresented: Binding(get: { editPoint != nil }, set: { if !$0 { editPoint = nil } })
        ) {
            TextField("Text", text: $input)
            Button("Cancel", role: .cancel) {
                input = ""
                field = nil
            }
            Button("Set") {
                defer {
                    input = ""
                    field = nil
                }
                guard let editPoint, let field, mac.session.control.owner == .human else { return }
                do { try mac.action(editPoint, text: input, expected: field) } catch {
                    mac.session.error = error.localizedDescription
                }
            }
        }
    }

    var setup: some View {
        ZStack {
            Wallpaper().ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "display.2").font(.system(size: 54, weight: .light)).symbolRenderingMode(
                    .hierarchical
                )
                .accessibilityHidden(true).padding(.bottom, 5)
                Text("Second display").font(.system(size: 30, weight: .semibold))
                Text("Run Mac apps on a separate monitor.\nBoth displays share your Mac’s keyboard focus.")
                    .multilineTextAlignment(.center).font(.system(size: 15))
                if mac.connecting {
                    ProgressView("Connecting display…").padding(.top, 8)
                } else if mac.accessibility && mac.capture {
                    Button("Connect Display", systemImage: "display") {
                        Task {
                            do { try await mac.connect() } catch { mac.session.error = error.localizedDescription }
                        }
                    }.buttonStyle(.glassProminent).tint(Color(red: 0.03, green: 0.37, blue: 0.32))
                        .controlSize(.large).padding(.top, 8)
                } else {
                    HStack {
                        if !mac.accessibility {
                            Button("Allow Accessibility", systemImage: "accessibility") {
                                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                                settings("Accessibility")
                            }
                        }
                        if !mac.capture {
                            Button("Allow Screen Recording", systemImage: "record.circle") {
                                if !CGRequestScreenCaptureAccess() { settings("ScreenCapture") }
                            }
                        }
                    }.buttonStyle(.glass).controlSize(.large).padding(.top, 8)
                    Text("If macOS asks, quit and reopen MoreScreens.").font(.callout)
                }
            }.padding(.bottom, 60)
        }
    }

    func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    var viewer: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 1440, proxy.size.height / 900)
            ZStack(alignment: .topLeading) {
                if let image = mac.image {
                    Image(image, scale: 1, label: Text("Live Mac Display")).resizable()
                    if let p = mac.pointer, mac.session.control.owner == .agent {
                        Image(systemName: "cursorarrow").foregroundStyle(.white).shadow(radius: 2)
                            .offset(x: p.x * scale, y: p.y * scale)
                    }
                } else if let reason = mac.captureError {
                    ContentUnavailableView(
                        "No live image", systemImage: "display.trianglebadge.exclamationmark",
                        description: Text(reason))
                } else {
                    ProgressView("Connecting to Mac Display…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 1440 * scale, height: 900 * scale)
            .clipShape(.rect(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard mac.session.control.owner == .human, mac.image != nil else { return }
                let point = CGPoint(x: location.x / scale, y: location.y / scale)
                do {
                    if let target = try mac.editableField(point) {
                        input = ""
                        field = target
                        editPoint = point
                    } else {
                        try mac.action(point)
                    }
                } catch { mac.session.error = error.localizedDescription }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding([.horizontal, .bottom], 12)
    }
}

struct WindowPicker: View {
    let mac: MacDisplay
    @State private var showing = false
    @State private var available: [MacWindow] = []
    @State private var shared: [MacWindow] = []

    var body: some View {
        Button("Move Window", systemImage: "rectangle.on.rectangle") {
            shared = mac.windows()
            let ids = Set(shared.map(\.id))
            available = MacWindow.visible().filter { !ids.contains($0.id) }
            showing = true
        }.accessibilityLabel("Move Window").labelStyle(.titleAndIcon).disabled(!mac.connected)
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Open App…", systemImage: "app.badge.plus") {
                        showing = false
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.applicationBundle]
                        panel.directoryURL = URL(fileURLWithPath: "/Applications")
                        panel.canChooseDirectories = false
                        panel.begin { if $0 == .OK, let url = panel.url { mac.launchForUser(url) } }
                    }.buttonStyle(.glass)
                    List {
                        if !shared.isEmpty {
                            Section("Bring back to this Mac") {
                                ForEach(shared) { window in row(window, back: true) }
                            }
                        }
                        Section("Move to Mac Display") {
                            if available.isEmpty { Text("No movable windows").foregroundStyle(.secondary) }
                            ForEach(available) { window in row(window, back: false) }
                        }
                    }.listStyle(.inset)
                }.padding(14).frame(width: 350, height: 350)
            }
    }

    func row(_ window: MacWindow, back: Bool) -> some View {
        Button {
            showing = false
            do {
                if mac.session.control.owner != .human { mac.session.take() }
                try mac.transfer(window, back: back)
            } catch { mac.session.error = error.localizedDescription }
        } label: {
            HStack {
                if let icon = NSRunningApplication(processIdentifier: window.pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                }
                VStack(alignment: .leading) {
                    Text(window.app).fontWeight(.medium)
                    if !window.title.isEmpty {
                        Text(window.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel((back ? "Bring back " : "Move ") + window.app + " " + window.title)
    }
}
