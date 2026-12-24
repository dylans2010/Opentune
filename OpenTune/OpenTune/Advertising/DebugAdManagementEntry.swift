#if DEBUG
import AdKit
import SwiftUI
import UIKit

/// DEBUG-only SwiftUI bridge that presents the UIKit
/// `AKShowsAdsOnAppManangeController` inside a navigation controller. This
/// entire file is excluded from release builds.
struct AKAdvertisementManagementRepresentable: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = AKShowsAdsOnAppManangeController()
        let dismissAction = dismiss
        controller.onDismissRequest = {
            dismissAction()
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .formSheet
        context.coordinator.navigation = navigation
        return navigation
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator: NSObject {
        weak var navigation: UINavigationController?
    }
}
#endif
