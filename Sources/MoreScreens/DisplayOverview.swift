import SwiftUI

struct DisplayOverview: View {
    let group: DisplayGroup

    var body: some View {
        GeometryReader { proxy in
            let screens = group.visible
            let columns = screens.count <= 4 ? 2 : 3
            let rows = max(1, (screens.count + columns - 1) / columns)
            let gap = CGFloat(16)
            let width = max(1, (proxy.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
            let height = max(1, (proxy.size.height - gap * CGFloat(rows - 1)) / CGFloat(rows) - 30)
            let tile = min(width, height * 1.6)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: gap), count: columns), spacing: gap) {
                ForEach(screens, id: \.number) { screen in
                    Button {
                        group.select(screen)
                    } label: {
                        VStack(spacing: 8) {
                            DisplayThumbnail(screen: screen)
                                .frame(width: tile, height: tile / 1.6)
                                .clipShape(.rect(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.13)) }
                            HStack {
                                Text(screen.session.name).fontWeight(.medium)
                                Spacer()
                                if screen.session.control.owner == .waiting {
                                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                                }
                                Text(screen.status).foregroundStyle(.secondary)
                            }.lineLimit(1).padding(.horizontal, 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show \(screen.session.name)")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
    }
}

private struct DisplayThumbnail: View {
    let screen: MacDisplay

    var body: some View {
        ZStack {
            if let image = screen.image {
                Image(decorative: image, scale: 1).resizable()
            } else {
                Wallpaper()
                VStack(spacing: 8) {
                    Image(systemName: "display").font(.title)
                    Text(
                        screen.captureError != nil
                            ? "Preview unavailable" : (screen.waitingForWindow ? "No windows" : screen.status))
                }
            }
        }
        .task(id: screen.connected) { await screen.watch(thumbnail: true) }
        .onDisappear { screen.image = nil }
    }
}
