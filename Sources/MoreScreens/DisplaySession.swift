import AppKit
import Observation
import ScreenCore
import UserNotifications

@Observable @MainActor
final class DisplaySession {
    let name: String
    private let lockKey: String
    var control = Control()
    var error: String?
    var busy = false
    var notice: String?
    @ObservationIgnored var cancelObservation: (() -> Void)?
    @ObservationIgnored private var lastRequest: Date?

    init(number: Int) {
        name = "Display \(number)"
        lockKey = number == 1 ? "manual.mac display" : "manual.display.\(number)"
        if UserDefaults.standard.bool(forKey: lockKey) { control.take() }
    }

    func check(_ revision: UInt64) throws {
        guard control.revision == revision else { throw Failure("Control changed. Check screen ownership.") }
    }

    func take() {
        control.take()
        cancelObservation?()
        UserDefaults.standard.set(true, forKey: lockKey)
    }

    func release() {
        control.giveBack()
        UserDefaults.standard.removeObject(forKey: lockKey)
        notice = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [name])
    }

    func requestHelp(_ reason: String) async throws -> Object {
        if let lastRequest, Date().timeIntervalSince(lastRequest) < 30 {
            throw Failure("Wait 30 seconds between help requests.")
        }
        try control.request(reason)
        UserDefaults.standard.set(true, forKey: lockKey)
        lastRequest = Date()
        let revision = control.revision
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard revision == control.revision else { return Reply.text("Control changed. Poll mac_status.") }
        if [.authorized, .provisional].contains(settings.authorizationStatus) {
            let message = UNMutableNotificationContent()
            message.title = "\(name) needs your help"
            message.body = reason
            message.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: name, content: message, trigger: nil))
                guard revision == control.revision else {
                    if control.owner == .agent { center.removeDeliveredNotifications(withIdentifiers: [name]) }
                    return Reply.text("Control changed. Poll mac_status.")
                }
                return Reply.text("Paused. Notification requested. Poll mac_status.")
            } catch { notice = "Notification delivery failed." }
        } else {
            notice = "Notifications are off."
        }
        return Reply.text("Paused. Open MoreScreens to help. Notifications are unavailable. Poll mac_status.")
    }
}
