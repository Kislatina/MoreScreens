import ScreenCore
import ServiceManagement
import SwiftUI

struct Viewer: View {
    @Bindable var service: Service
    @State private var visibility = NavigationSplitViewVisibility.automatic
    @State private var sheet: Sheet?
    @State private var removing: Desktop?
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    enum Sheet: String, Identifiable {
        case connect, settings, add, link
        var id: String { rawValue }
    }
    var screen: Desktop { service.current }
    var isMac: Bool { screen === service.mac.session }
    var selection: Binding<String?> {
        Binding(
            get: { screen.name },
            set: { name in
                if let item = ([service.mac.session] + service.screens).first(where: { $0.name == name }) {
                    service.current = item
                }
            })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 184, ideal: 214, max: 280)
        } detail: {
            ZStack {
                if isMac {
                    MacViewer(mac: service.mac)
                } else if screen.pages.isEmpty {
                    Welcome(screen: screen, sheet: $sheet)
                } else {
                    monitor
                }
                if targeted {
                    Text(isMac ? "Open Mac app" : "Open link in \(screen.name)")
                        .font(.headline)
                        .padding()
                        .glassEffect()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial.opacity(0.82))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openScreenLink)) { _ in
                guard sheet == nil, !isMac else { return }
                sheet = .link
            }
            .dropDestination(for: URL.self) { items, _ in
                guard let url = items.first else { return false }
                if isMac {
                    guard url.isFileURL, url.pathExtension == "app" else { return false }
                    service.mac.launchForUser(url)
                    return true
                }
                open(url.absoluteString)
                return true
            } isTargeted: {
                targeted = $0
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let message = screen.control.message { helpBanner(message) }
            }
            .navigationTitle("MoreScreens")
            .navigationSubtitle("\(screen.name) · \(isMac ? service.mac.status : screen.status)")
            .toolbar { controls }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .onChange(of: screen.name) { old, _ in
                if old == service.mac.session.name { service.mac.session.monitoring = false }
            }
            .task(id: screen.name) { [screen] in
                screen.monitoring = true
                if screen !== service.mac.session {
                    defer { screen.monitoring = false }
                    await screen.refresh()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .safeAreaInset(edge: .top, spacing: 0) {
            UpdateBanner().padding(.horizontal, 12)
        }
        .frame(minWidth: 760, minHeight: 500)
        .sheet(item: $sheet) { kind in
            switch kind {
            case .settings: Preferences(service: service)
            case .connect: Connection(service: service, name: isMac ? "Main" : screen.name)
            case .link: EntrySheet(isName: false) { open($0) }
            case .add:
                EntrySheet(isName: true) { name in
                    do { service.current = try service.screen(name) } catch {
                        service.error = error.localizedDescription
                    }
                }
            }
        }
        .alert(
            "MoreScreens",
            isPresented: Binding(
                get: { service.error != nil || screen.error != nil },
                set: {
                    if !$0 {
                        service.error = nil
                        screen.error = nil
                    }
                })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(service.error ?? screen.error ?? "")
        }
        .confirmationDialog(
            "Close this screen?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { item in
            Button("Close \(item.name)", role: .destructive) { service.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("All its windows will close. The browser profile stays on this Mac.")
        }
    }

    var sidebar: some View {
        List(selection: selection) {
            Section("Displays") {
                HStack(spacing: 10) {
                    Image(systemName: service.mac.session.control.owner == .waiting ? "hand.raised.fill" : "display")
                        .foregroundStyle(service.mac.session.control.owner == .waiting ? Color.orange : .primary)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mac Display").font(.body.weight(.medium))
                        Text(service.mac.status).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 5).tag(service.mac.session.name)
            }
            Section("Browsers") {
                ForEach(service.screens) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.control.owner == .waiting ? "hand.raised.fill" : "display")
                            .font(.title3)
                            .foregroundStyle(item.control.owner == .waiting ? Color.orange : .primary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                            Text(item.status).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if !item.pages.isEmpty {
                            Text("\(item.pages.count)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                    .tag(item.name)
                    .contextMenu {
                        Button("Connect Agent…") {
                            service.current = item
                            sheet = .connect
                        }
                        if service.screens.count > 1 {
                            Button("Close Screen…", role: .destructive) { removing = item }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("MoreScreens")
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("New Browser", systemImage: "plus") { sheet = .add }
                    .disabled(service.screens.count >= 8)
                Spacer()
                Button("Settings", systemImage: "gearshape") { sheet = .settings }
                    .labelStyle(.iconOnly)
                    .help("Settings")
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
            .buttonStyle(.borderless)
        }
    }

    @ToolbarContentBuilder var controls: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Toggle Sidebar", systemImage: "sidebar.left") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    visibility = visibility == .detailOnly ? .all : .detailOnly
                }
            }.help("Toggle sidebar")
        }
        if isMac {
            ToolbarItem(placement: .primaryAction) {
                WindowPicker(mac: service.mac)
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Open Link", systemImage: "plus") { sheet = .link }.help("Open a link in a new window")
                Menu("Windows", systemImage: "rectangle.on.rectangle") {
                    if screen.pages.isEmpty { Text("No windows") }
                    ForEach(screen.pages.reversed()) { page in
                        Button {
                            if screen.control.owner != .human { screen.take() }
                            screen.human { screen, _ in try await screen.focus(page) }
                        } label: {
                            Label(page.host, systemImage: page === screen.front ? "checkmark" : "globe")
                        }
                    }
                }
                .help("Switch windows and take control")
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            if screen.control.owner == .human {
                Button("Return to Agent", systemImage: "arrow.uturn.backward") { screen.release() }
                    .accessibilityLabel("Return to Agent")
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.glassProminent)
                    .tint(Color(red: 0.03, green: 0.37, blue: 0.32))
            } else {
                Button("Take Control", systemImage: "cursorarrow.click") { screen.take() }
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("Take Control")
                    .help("Pause agent input and hide the screen from the agent")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Button("Connect Agent…", systemImage: "cable.connector") { sheet = .connect }
                if isMac && service.mac.connected {
                    Button("Disconnect Display", systemImage: "display.trianglebadge.exclamationmark") {
                        service.mac.disconnect()
                    }
                }
                Button("New Browser…", systemImage: "plus.rectangle") { sheet = .add }
                Button("Settings…", systemImage: "gearshape") { sheet = .settings }
                Divider()
                Button("Close Viewer", systemImage: "xmark") { NSApp.keyWindow?.performClose(nil) }
                Button("Quit MoreScreens", systemImage: "power") { NSApp.terminate(nil) }
            }
            .help("More options")
        }
    }

    var monitor: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 1440, proxy.size.height / 900)
            ZStack {
                DesktopCanvas(screen: screen)
                    .scaleEffect(scale)
                    .frame(width: 1440 * scale, height: 900 * scale)
                    .allowsHitTesting(false)
                if screen.control.owner == .human {
                    ViewerInput(screen: screen).id(screen.id)
                }
            }
            .frame(width: 1440 * scale, height: 900 * scale)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1), lineWidth: 1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding([.horizontal, .bottom], 12)
        .padding(.top, 4)
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    func helpBanner(_ reason: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Agent paused").font(.headline)
                if let notice = screen.notice { Text(notice).font(.caption) }
                Text(reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if screen.control.owner == .waiting {
                Button("Return to Agent") { screen.release() }.buttonStyle(.glass)
                Button("Help Now") { screen.take() }.buttonStyle(.glassProminent)
            }
        }
        .padding(16).glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding([.horizontal, .bottom], 12)
    }

    func open(_ raw: String) {
        do {
            let url = try Screen.webURL(raw)
            if screen.control.owner != .human { screen.take() }
            screen.human { try await $0.open(url, revision: $1) }
        } catch { screen.error = error.localizedDescription }
    }
}

private struct Welcome: View {
    let screen: Desktop
    @Binding var sheet: Viewer.Sheet?
    var body: some View {
        ZStack {
            Wallpaper().ignoresSafeArea()
            VStack(spacing: 0) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 54, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                    .padding(.bottom, 18)
                Text(
                    screen.control.owner == .human
                        ? "You’re in control"
                        : screen.control.owner == .waiting ? "Your agent needs help" : "Screen ready"
                )
                .font(.system(size: 30, weight: .semibold))
                Text(
                    screen.control.owner == .human
                        ? "Drop a link here to open a private window."
                        : "Drop a link here or connect an agent to start."
                )
                .font(.system(size: 15))
                .foregroundStyle(.primary.opacity(0.8))
                .padding(.top, 7)
                HStack(spacing: 12) {
                    Button("Open Link", systemImage: "globe") { sheet = .link }
                        .buttonStyle(.glass)
                    Button("Connect Agent", systemImage: "cable.connector") { sheet = .connect }
                        .buttonStyle(.glassProminent).tint(Color(red: 0.03, green: 0.37, blue: 0.32))
                }
                .controlSize(.large).padding(.top, 23)
            }
            .padding(.bottom, 76)
        }
    }
}
