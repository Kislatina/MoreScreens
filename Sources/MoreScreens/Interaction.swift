import Foundation
import ScreenCore

extension Desktop {
    struct Press {
        let page: Page
        let hit: WindowBox.Hit
        let button: String
        let count: Int
        let offset: CGPoint
    }

    func pageAt(_ point: CGPoint) -> Page? {
        pages.last { $0.box.frame.contains(point) }
    }

    func down(_ point: CGPoint, button: String, count: Int, revision: UInt64) async throws {
        pointer = point
        guard let page = pageAt(point) else { return }
        let hit = page.box.hit(point)
        try await focus(page)
        try check(revision)
        let frame = page.box.frame
        let offset = CGPoint(
            x: (point.x - frame.minX) * page.box.restored.width / frame.width,
            y: point.y - frame.minY)
        pressed = Press(page: page, hit: hit, button: button, count: count, offset: offset)
        switch hit {
        case .page: try await page.mouse("mousePressed", at: point, button: button, count: count)
        case .close: try await manage(page, action: "close", at: point, revision: revision)
        case .zoom,
            .title where count == 2:
            try await manage(page, action: page.box.maximized ? "restore" : "maximize", at: point, revision: revision)
        case .back: try await manage(page, action: "back", at: point, revision: revision)
        case .forward: try await manage(page, action: "forward", at: point, revision: revision)
        case .reload: try await manage(page, action: "reload", at: point, revision: revision)
        default: break
        }
    }

    func move(_ point: CGPoint, revision: UInt64) async throws {
        pointer = point
        if let press = pressed {
            switch press.hit {
            case .title:
                try await manage(
                    press.page, action: "move",
                    at: CGPoint(x: point.x - press.offset.x, y: point.y - press.offset.y), revision: revision)
            case .page: try await press.page.mouse("mouseMoved", at: point, button: press.button)
            default: break
            }
        } else if let page = pageAt(point), page.box.hit(point) == .page {
            try await page.mouse("mouseMoved", at: point)
        }
    }

    func up(_ point: CGPoint) async throws {
        pointer = point
        let press = pressed
        pressed = nil
        if let press, press.hit == .page {
            try await press.page.mouse("mouseReleased", at: point, button: press.button, count: press.count)
        }
    }

    /// Serialize input from the local viewer and invalidate queued events on a handoff.
    func human(_ operation: @escaping @MainActor (Desktop, UInt64) async throws -> Void) {
        guard control.owner == .human else { return }
        let revision = control.revision
        let last = humanQueue
        humanQueue = Task { [weak self] in
            await last?.value
            guard let self, self.control.revision == revision else { return }
            do { try await operation(self, revision) } catch {
                if self.control.revision == revision { self.error = error.localizedDescription }
            }
        }
    }
}
