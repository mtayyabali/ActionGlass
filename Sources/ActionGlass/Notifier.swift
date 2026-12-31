import ActionGlassCore
import AppKit
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let settings: Settings
    private var center: UNUserNotificationCenter { .current() }

    init(settings: Settings) {
        self.settings = settings
        super.init()
        center.delegate = self
    }

    func requestPermission() {
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    func handle(_ run: WorkflowRun, _ phase: RunPhase) {
        let p = settings.prefs
        let verb: String
        switch phase {
        case .running where p.notifyStart: verb = "started"
        case .success where p.notifySuccess: verb = "succeeded"
        case .failure where p.notifyFailure: verb = "failed"
        default: return
        }
        let content = UNMutableNotificationContent()
        content.title = "\(run.workflow) \(verb)"
        content.subtitle = run.repo
        content.body = phase == .running ? run.title : "\(run.title) · \(Format.duration(run.duration(at: Date())))"
        content.sound = p.notifySound ? .default : nil
        content.userInfo = ["url": run.htmlUrl]
        center.add(UNNotificationRequest(identifier: run.attemptKey, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: text) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
}
