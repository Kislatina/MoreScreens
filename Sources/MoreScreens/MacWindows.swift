import AppKit
import ApplicationServices
import ScreenCore

extension AXUIElement {
    fileprivate func get(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value
    }

    fileprivate var frame: CGRect? {
        guard let pos = get(kAXPositionAttribute), let size = get(kAXSizeAttribute),
            CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else {
            return nil
        }
        return CGRect(origin: p, size: s)
    }

    fileprivate func assign(_ key: String, _ value: CFTypeRef) throws {
        guard AXUIElementSetAttributeValue(self, key as CFString, value) == .success else {
            throw Failure("The app did not accept a change to \(key).")
        }
    }

    fileprivate var actions: [String] {
        var values: CFArray?
        AXUIElementCopyActionNames(self, &values)
        return values as? [String] ?? []
    }

    fileprivate var parent: AXUIElement? {
        guard let value = get(kAXParentAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

struct MacWindow: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let app: String
    let title: String
    let frame: CGRect

    static func visible() -> [MacWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [Object] ?? []
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? UInt32,
                let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
                entry[kCGWindowLayer as String] as? Int == 0,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 30, frame.height > 20,
                let app = entry[kCGWindowOwnerName as String] as? String
            else { return nil }
            return MacWindow(
                id: id, pid: pid, app: app, title: entry[kCGWindowName as String] as? String ?? "", frame: frame)
        }
    }

    func info(in display: CGRect) -> Object {
        [
            "id": id, "app": app, "title": title, "x": frame.minX - display.minX, "y": frame.minY - display.minY,
            "width": frame.width, "height": frame.height,
        ]
    }

    func agrees(with other: CGRect) -> Bool {
        abs(other.minX - frame.minX) < 2 && abs(other.minY - frame.minY) < 2
            && abs(other.width - frame.width) < 2 && abs(other.height - frame.height) < 2
    }

    private func match() throws -> AXUIElement {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.6)
        let windows = application.get(kAXWindowsAttribute) as? [AXUIElement] ?? []
        let matches = windows.filter {
            guard let f = $0.frame else { return false }
            return agrees(with: f)
        }
        guard matches.count == 1, let window = matches.first else {
            throw Failure("Could not uniquely identify this window. Check Accessibility and refresh the window list.")
        }
        return window
    }

    @discardableResult
    func move(to rect: CGRect, point: CGPoint? = nil, validate: () throws -> Void = {}) throws -> CGRect {
        let window = try match()
        try verify()
        try validate()
        let safe = rect.insetBy(dx: 12, dy: 40)
        var size = CGSize(width: min(frame.width, safe.width), height: min(frame.height, safe.height))
        if size != frame.size { try window.assign(kAXSizeAttribute, AXValueCreate(.cgSize, &size)!) }
        let desired = point ?? CGPoint(x: safe.midX - size.width / 2, y: safe.midY - size.height / 2)
        var p = CGPoint(
            x: max(safe.minX, min(desired.x, safe.maxX - size.width)).rounded(),
            y: max(safe.minY, min(desired.y, safe.maxY - size.height)).rounded())
        try validate()
        try window.assign(kAXPositionAttribute, AXValueCreate(.cgPoint, &p)!)
        guard let actual = window.frame, rect.contains(actual) else {
            throw Failure("The app could not fit its window on this display.")
        }
        guard point == nil || (abs(actual.minX - p.x) < 2 && abs(actual.minY - p.y) < 2) else {
            throw Failure("The app constrained the move. Check the actual position with mac_status.")
        }
        return actual
    }

    private func verify(at point: CGPoint? = nil) throws {
        let front = Self.visible().first { candidate in
            if let point { return candidate.frame.contains(point) }
            return candidate.id == id
        }
        guard let front, front.id == id, front.pid == pid, front.frame == frame else {
            throw Failure("The window moved, closed or is obscured. Refresh the window list.")
        }
    }

    private func target(at point: CGPoint, display: CGRect) throws -> AXUIElement {
        guard display.contains(frame), frame.contains(point),
            Self.visible().first(where: { $0.frame.contains(point) })?.id == id
        else {
            throw Failure("Choose an unobscured control on the selected display.")
        }
        let window = try match()
        var hit: AXUIElement?
        guard
            AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(point.x), Float(point.y), &hit)
                == .success,
            let hit
        else { throw Failure("This app does not expose a control at that point.") }
        var node: AXUIElement? = hit
        for _ in 0..<32 {
            guard let current = node else { break }
            if CFEqual(current, window) {
                guard let area = hit.frame, display.contains(area), area.contains(point) else {
                    throw Failure("The app did not expose a control inside the selected display.")
                }
                return hit
            }
            node = current.parent
        }
        throw Failure("This control is outside the selected window.")
    }

    @MainActor
    func viewerClick(
        at point: CGPoint, display: CGRect, accessibility: ManualAccessibility, validate: () throws -> Void
    ) async throws -> AXUIElement? {
        let (item, role) = try await accessibility.resolve(pid) {
            try validate()
            let hit = try target(at: point, display: display)
            return (hit, hit.get(kAXRoleAttribute) as? String)
        }
        if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role ?? "") {
            guard item.get(kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else {
                throw Failure("Use Move Window to bring the window back to this Mac for private input.")
            }
            return item
        }
        try perform(kAXPressAction, on: item, at: point, display: display, text: nil, validate: validate)
        return nil
    }

    func act(
        at point: CGPoint, display: CGRect, text: String? = nil, action: String, expected: AXUIElement?,
        validate: () throws -> Void
    ) throws {
        let item = try target(at: point, display: display)
        if let expected, !CFEqual(expected, item) { throw Failure("The selected text field changed.") }
        try perform(action, on: item, at: point, display: display, text: text, validate: validate)
    }

    private func perform(
        _ action: String, on target: AXUIElement, at point: CGPoint, display: CGRect, text: String?,
        validate: () throws -> Void
    ) throws {
        var item = target
        func checkTarget() throws {
            guard let area = item.frame, display.contains(area), area.contains(point),
                item.get(kAXEnabledAttribute) as? Bool != false
            else { throw Failure("The control moved or is disabled.") }
            try verify(at: point)
            try validate()
        }
        for _ in 0..<8 {
            let role = item.get(kAXRoleAttribute) as? String ?? ""
            guard role != kAXWindowRole, role != kAXApplicationRole else { break }
            if let text {
                if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) {
                    guard item.get(kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else {
                        throw Failure("Use Move Window to bring the window back to this Mac for private input.")
                    }
                    var writable = DarwinBoolean(false)
                    guard AXUIElementIsAttributeSettable(item, kAXValueAttribute as CFString, &writable) == .success,
                        writable.boolValue
                    else { throw Failure("This field does not support background editing.") }
                    try checkTarget()
                    try item.assign(kAXValueAttribute, text as CFString)
                    return
                }
            } else if item.actions.contains(action) {
                try checkTarget()
                guard AXUIElementPerformAction(item, action as CFString) == .success else {
                    throw Failure("The control declined this action.")
                }
                return
            }
            guard let parent = item.parent else { break }
            item = parent
        }
        throw Failure("The control does not expose this Accessibility action. No system input was sent.")
    }

    func controls(in display: CGRect) throws -> [Object] {
        guard display.contains(frame) else { throw Failure("Window is outside the selected display.") }
        let window = try match()
        var result: [Object] = []
        var visited = 0
        let cutoff = ContinuousClock.now.advanced(by: .milliseconds(1500))
        func visit(_ item: AXUIElement, _ depth: Int) {
            guard !Task.isCancelled, depth < 16, visited < 350, result.count < 120, ContinuousClock.now < cutoff
            else { return }
            visited += 1
            if let rect = item.frame, !rect.isEmpty, display.contains(rect),
                frame.contains(CGPoint(x: rect.midX, y: rect.midY)),
                let role = item.get(kAXRoleAttribute) as? String
            {
                var info: Object = [
                    "role": role, "x": Int(rect.midX - display.minX), "y": Int(rect.midY - display.minY),
                ]
                let label = (item.get(kAXTitleAttribute) as? String) ?? (item.get(kAXDescriptionAttribute) as? String)
                if let label { info["label"] = String(label.prefix(250)) }
                if item.get(kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
                    info["secure"] = true
                } else if let value = item.get(kAXValueAttribute) as? String {
                    info["value"] = String(value.prefix(300))
                }
                let actions = item.actions.filter(Tool.nativeActions.contains)
                if !actions.isEmpty { info["actions"] = actions }
                if role != kAXGroupRole || info.count > 3 { result.append(info) }
            }
            for child in (item.get(kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(100) {
                visit(child, depth + 1)
            }
        }
        visit(window, 0)
        try Task.checkCancellation()
        return result
    }
}
