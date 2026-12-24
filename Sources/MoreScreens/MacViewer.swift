import ApplicationServices
import ScreenCore
import SwiftUI
import UniformTypeIdentifiers

struct MacViewer: View {
    let mac: MacDisplay
    @State private var pendingClick: CGPoint?
    @State private var editPoint: CGPoint?
    @State private var field: AXUIElement?
    @State private var input = ""

    var body: some View {
        Group {
            if mac.connected {
                ZStack {
                    if mac.waitingForWindow { setup } else { viewer }
                }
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

    private var instructions: String {
        if mac.connected {
            if mac.session.control.owner != .agent { return "Agent paused. Open an app or move a window here." }
            return "Your agent can open Mac apps here.\nTo share an existing window, choose Move Window."
        }
        if !mac.accessibility || !mac.capture {
            return "Allow window control and screen recording\nto use virtual displays."
        }
        if mac.group.mode == .shared {
            if !mac.group.connectedNumbers.isEmpty {
                return "Add this workspace to the connected monitor.\nYour Mac’s display layout stays the same."
            }
            return
                "Connecting one virtual monitor may briefly refresh your screen.\nUse + for up to eight workspaces without reconnecting."
        }
        if mac.number != 1 {
            return "Connect this display to use it with your agent.\nmacOS may briefly resize your main screen."
        }
        if !mac.autoConnect {
            return "Automatic connection is off.\nConnect this display to enable it again."
        }
        return "The display connects when your agent opens a Mac app.\nConnect now to move a window yourself."
    }

    var setup: some View {
        ZStack {
            Wallpaper().ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: mac.connected ? "display" : "display.2")
                    .font(.system(size: 54, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .overlay(alignment: .bottomTrailing) {
                        if mac.connected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 24, weight: .medium))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color(red: 0.03, green: 0.37, blue: 0.32))
                                .offset(x: 7, y: 1)
                        }
                    }
                    .accessibilityHidden(true).padding(.bottom, 5)
                Text(mac.connected ? "\(mac.session.name) connected" : "Virtual display")
                    .font(.system(size: 30, weight: .semibold))
                Text(instructions)
                    .multilineTextAlignment(.center).font(.system(size: 15))
                if mac.connected {
                    Button("Open App…", systemImage: "macwindow.badge.plus") { mac.chooseApp() }
                        .buttonStyle(.glassProminent).tint(Color(red: 0.03, green: 0.37, blue: 0.32))
                        .controlSize(.large).padding(.top, 8)
                } else if mac.connecting {
                    ProgressView("Connecting display…").padding(.top, 8)
                } else if mac.accessibility && mac.capture {
                    Button("Connect Display", systemImage: "display") {
                        Task {
                            do { try await mac.connect(fromViewer: true) } catch {
                                mac.session.error = error.localizedDescription
                            }
                        }
                    }.accessibilityLabel("Connect Display").buttonStyle(.glassProminent).tint(
                        Color(red: 0.03, green: 0.37, blue: 0.32)
                    )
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
            let scale = min(proxy.size.width / Screen.size.width, proxy.size.height / Screen.size.height)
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
            .frame(width: Screen.size.width * scale, height: Screen.size.height * scale)
            .clipShape(.rect(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard mac.session.control.owner == .human, mac.image != nil else { return }
                pendingClick = CGPoint(x: location.x / scale, y: location.y / scale)
            }
            .task(id: pendingClick) {
                guard let point = pendingClick else { return }
                defer { if !Task.isCancelled { pendingClick = nil } }
                do {
                    if let target = try await mac.viewerClick(point) {
                        input = ""
                        field = target
                        editPoint = point
                    }
                } catch is CancellationError {
                    return
                } catch { mac.session.error = error.localizedDescription }
            }
            .onDisappear { pendingClick = nil }
            .onChange(of: mac.session.control.revision) { pendingClick = nil }
            .overlay(alignment: .bottomTrailing) {
                if pendingClick != nil {
                    ProgressView().controlSize(.small).padding(8).glassEffect().padding(10)
                        .accessibilityLabel("Waiting for app controls").allowsHitTesting(false)
                }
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
                    Button("Open App…", systemImage: "macwindow.badge.plus") {
                        showing = false
                        mac.chooseApp()
                    }.buttonStyle(.glass)
                    List {
                        if !shared.isEmpty {
                            Section("Bring back to this Mac") {
                                ForEach(shared) { window in row(window, back: true) }
                            }
                        }
                        Section("Move to \(mac.session.name)") {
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

extension MacDisplay {
    fileprivate func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.begin { if $0 == .OK, let url = panel.url { self.launchForUser(url) } }
    }
}
