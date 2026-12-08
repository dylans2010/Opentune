#if canImport(SwiftUI)
import Foundation
import OpenShareCore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Tells the user a transfer finished while the app was in the background, with a local
/// notification. It asks for permission only when a transfer actually finishes in the background,
/// and stays silent if the user said no.
@MainActor
enum OSCompletionNotifier {
    static func transferFinished(_ result: OpenShareTransferResult) {
        #if canImport(UIKit) && canImport(UserNotifications) && !os(watchOS)
        guard UIApplication.shared.applicationState != .active else { return }
        let title = result.destinationPlaylistName ?? "Your playlist"
        let body: String
        switch result.outcome {
        case .completed:
            body = "\(result.transferredTracks.count) of \(result.totalTracks) songs are in “\(title)”."
        case .completedWithErrors:
            body = "\(result.transferredTracks.count) of \(result.totalTracks) songs are in “\(title)”. Open it to review the rest."
        default:
            body = result.failureMessage ?? "The transfer of “\(title)” stopped."
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            case .denied:
                return
            default:
                break
            }
            let content = UNMutableNotificationContent()
            content.title = "Open Share"
            content.body = body
            content.threadIdentifier = "openshare.transfers"
            try? await center.add(UNNotificationRequest(identifier: "openshare.\(result.transferID)", content: content, trigger: nil))
        }
        #endif
    }
}
#endif
