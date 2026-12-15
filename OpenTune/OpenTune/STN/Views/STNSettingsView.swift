import SwiftUI
import UserNotifications

enum STNNotificationManager {
    static let identifier = "STN.daily"
    static let preference = "STN.notifications"
    static let last = "STN.lastNotification"
    static let previous = "STN.lastSong"

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    static func offer(_ pick: STNRecommendation?) {
        guard let pick else { cancel(); return }
        guard UserDefaults.standard.bool(forKey: preference) else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) { schedule(pick) }
        }
    }

    private static func schedule(_ pick: STNRecommendation) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: preference), FeatureFlags.isEnabled(FeatureFlags.songToNote),
              defaults.string(forKey: previous) != pick.id,
              Date.now.timeIntervalSince1970 - defaults.double(forKey: last) >= 86400,
              (pick.confidence ?? 0) >= 0.6 else { return }
        let content = UNMutableNotificationContent()
        content.title = STNStrategy.daily.title
        content.body = pick.song.title + " · " + pick.song.artist
        let request = UNNotificationRequest(identifier: identifier, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false))
        defaults.set(Date.now.timeIntervalSince1970, forKey: last)
        defaults.set(pick.id, forKey: previous)
        UNUserNotificationCenter.current().add(request) { error in
            if error != nil {
                UserDefaults.standard.removeObject(forKey: last)
                UserDefaults.standard.removeObject(forKey: previous)
            }
            if !FeatureFlags.isEnabled(FeatureFlags.songToNote) || !UserDefaults.standard.bool(forKey: preference) { cancel() }
        }
    }
}

struct STNSettingsView: View {
    @EnvironmentObject private var library: Library
    @AppStorage(STNNotificationManager.preference) private var notifications = false
    @State private var denied = false
    @State private var clear = false
    @State private var reset = false

    var body: some View {
        DisclosureGroup {
            Toggle("Daily Note notifications", isOn: Binding(get: { notifications }, set: { value in
                if value {
                    Task {
                        let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                        notifications = allowed == true && FeatureFlags.isEnabled(FeatureFlags.songToNote)
                        denied = !notifications
                        if notifications { STNNotificationManager.offer(STNCoordinator.shared.daily.first) }
                    }
                } else {
                    notifications = false
                    STNNotificationManager.cancel()
                }
            }))
            if denied { Text("Allow notifications in Settings.").font(.footnote) }
            Button("Clear Note history", role: .destructive) { clear = true }
                .buttonStyle(.borderless)
                .confirmationDialog("Clear Note history?", isPresented: $clear) {
                    Button("Clear Note history", role: .destructive) {
                        STNCoordinator.shared.mutate(.clear, store: library.intelligenceStore)
                    }
                }
            Button("Reset Note preferences", role: .destructive) { reset = true }
                .buttonStyle(.borderless)
                .confirmationDialog("Reset Note preferences?", isPresented: $reset) {
                    Button("Reset Note preferences", role: .destructive) {
                        STNCoordinator.shared.mutate(.reset, store: library.intelligenceStore)
                    }
                }
        } label: { Label("Song to Note", systemImage: "text.bubble") }
    }
}
