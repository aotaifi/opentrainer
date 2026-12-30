import SwiftUI
import UserNotifications

/// The optional pause between sets. Counts against the clock, so it stays right in the background.
@Observable
final class RestTimer {
    private(set) var end: Date?
    private(set) var total: Double = 0
    @ObservationIgnored private var finish: Task<Void, Never>?

    func start(_ seconds: Int) {
        total = Double(seconds)
        schedule(Date() + total)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    func add(_ seconds: Double) {
        guard let end else { return }
        total += seconds
        schedule(end + seconds)
    }

    func stop() {
        finish?.cancel()
        end = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
    }

    private func schedule(_ date: Date) {
        end = date
        let content = UNMutableNotificationContent()
        content.title = "Pause vorbei"
        content.body = "Nächster Satz."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(date.timeIntervalSinceNow, 1), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))
        finish?.cancel()
        finish = Task { [weak self] in
            try? await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation { self?.end = nil }
        }
    }
}
