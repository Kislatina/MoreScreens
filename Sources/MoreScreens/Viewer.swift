import ScreenCore
import SwiftUI

struct Viewer: View {
    let service: Service
    @State private var settings = false
    @State private var copies = 0
    @State private var copied = false
    @State private var targeted = false
    @State private var adding = false
    private var group: DisplayGroup { service.group }

    private var mac: MacDisplay { service.mac }
    private var session: DisplaySession { mac.session }

    var body: some View {
        Group {
            if group.overview {
                DisplayOverview(group: group)
            } else {
                MacViewer(mac: mac).id(mac.number)
            }
        }
        .overlay {
            if targeted {
                Text("Open Mac app").font(.headline).padding().glassEffect()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.regularMaterial.opacity(0.82))
            }
        }
        .dropDestination(for: URL.self) { items, _ in
            guard let url = items.first, url.isFileURL, url.pathExtension.lowercased() == "app",
                !group.overview, !group.changing, !mac.connecting
            else { return false }
            if group.mode == .shared && group.connectedNumbers.isEmpty {
                service.error = "Choose Connect Display before dropping an app here."
                return false
            }
            mac.launchForUser(url)
            return true
        } isTargeted: {
            targeted = $0 && !group.overview
        }
        .overlay(alignment: .bottom) {
            if copied {
                Label("Prompt copied. Paste it to your agent.", systemImage: "checkmark")
                    .font(.headline).padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect().padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .animation(.default, value: copied)
        .task(id: copies) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { copied = false }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !group.overview, let message = session.control.message { helpBanner(message) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            UpdateBanner().padding(.horizontal, 12)
        }
        .navigationTitle("MoreScreens")
        .navigationSubtitle(group.overview ? "All Displays" : "\(mac.session.name) · \(mac.status)")
        .toolbar { controls }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: $settings) { Preferences(service: service) }
        .confirmationDialog("Add another display?", isPresented: $adding, titleVisibility: .visible) {
            if let screen = group.next {
                Button("Connect \(screen.session.name)") { add(screen) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS may briefly resize or flash the main screen while connecting a monitor.")
        }
        .alert(
            "MoreScreens",
            isPresented: Binding(
                get: { service.error != nil || session.error != nil },
                set: {
                    if !$0 {
                        service.error = nil
                        session.error = nil
                    }
                })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(service.error ?? session.error ?? "")
        }
    }

    private func copyPrompt() {
        do {
            let prompt = try AgentPrompt.text(app: Bundle.main.bundleURL, display: mac.number)
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(prompt, forType: .string) else {
                throw Failure("Could not copy the prompt. Try again.")
            }
            copied = true
            copies += 1
            AccessibilityNotification.Announcement("Prompt copied. Paste it to your agent.").post()
        } catch { service.error = error.localizedDescription }
    }

    private func add(_ screen: MacDisplay) {
        Task {
            do {
                try await screen.connect(fromViewer: true)
                group.select(screen)
            } catch { service.error = error.localizedDescription }
        }
    }

    @ToolbarContentBuilder var controls: some ToolbarContent {
        if group.visible.count > 1 {
            ToolbarItem(placement: .navigation) {
                Menu {
                    ForEach(group.visible, id: \.number) { screen in
                        Button {
                            group.select(screen)
                        } label: {
                            Label(
                                "\(screen.session.name) · \(screen.status)",
                                systemImage: screen === mac && !group.overview ? "checkmark" : "display")
                        }
                    }
                } label: {
                    Label("Switch Display", systemImage: "display.2")
                }
                .help("Switch display")
            }
            ToolbarItem(placement: .navigation) {
                Button(
                    group.overview ? "Single Display" : "All Displays",
                    systemImage: group.overview ? "rectangle" : "square.grid.2x2"
                ) {
                    group.overview.toggle()
                }
                .help(group.overview ? "Show selected display" : "View all displays")
            }
        }
        if !group.connectedNumbers.isEmpty && group.next != nil {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Display", systemImage: "plus") {
                    if group.mode == .shared {
                        if let screen = group.next { add(screen) }
                    } else {
                        adding = true
                    }
                }
                .disabled(group.changing)
                .help(group.mode == .shared ? "Add a workspace on the connected monitor" : "Connect another monitor")
                .accessibilityLabel("Add Display")
            }
        }
        if !group.overview {
            if mac.connected {
                ToolbarItem(placement: .primaryAction) {
                    WindowPicker(mac: mac).id(mac.number).disabled(group.changing)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if session.control.owner == .human {
                    Button("Return to Agent", systemImage: "arrow.uturn.backward") { session.release() }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.glassProminent)
                        .tint(Color(red: 0.03, green: 0.37, blue: 0.32))
                } else if mac.connected || session.control.owner == .waiting {
                    Button("Take Control", systemImage: "cursorarrow.click") { session.take() }
                        .labelStyle(.titleAndIcon)
                        .help("Pause agent input and hide this display from the agent")
                } else {
                    Button("Copy Agent Prompt", systemImage: "doc.on.doc", action: copyPrompt)
                        .labelStyle(.titleAndIcon)
                        .help("Copy setup instructions to paste to an agent you trust")
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Button("Copy Agent Prompt", systemImage: "doc.on.doc", action: copyPrompt)
                if mac.connected && !group.overview {
                    Button("Disconnect \(session.name)", systemImage: "display.trianglebadge.exclamationmark") {
                        Task { [mac] in await group.disconnect(mac) }
                    }.disabled(group.changing)
                }
                Button("Settings…", systemImage: "gearshape") { settings = true }
                Divider()
                Button("Close Viewer", systemImage: "xmark") { NSApp.keyWindow?.performClose(nil) }
                Button("Quit MoreScreens", systemImage: "power") { NSApp.terminate(nil) }
            }
            .accessibilityLabel("More")
            .help("More options")
        }
    }

    func helpBanner(_ reason: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Agent paused").font(.headline)
                if let notice = session.notice { Text(notice).font(.caption) }
                Text(reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if session.control.owner == .waiting {
                Button("Return to Agent") { session.release() }.buttonStyle(.glass)
                Button("Help Now") { session.take() }.buttonStyle(.glassProminent)
            }
        }
        .padding(16).glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding([.horizontal, .bottom], 12)
    }
}
