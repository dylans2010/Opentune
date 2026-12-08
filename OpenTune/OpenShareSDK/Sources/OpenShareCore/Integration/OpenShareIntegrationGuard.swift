import Foundation

/// Enforces Open Share's integration policy: an application with a user interface presents the
/// SDK's own screens, and never drives a transfer from screens of its own.
///
/// The interactive screens run transfers through package-internal engines that applications
/// cannot reach. The public headless entry points (`OpenShareClient.transfer`, `startTransfer`,
/// `resumeTransfer`, `transferNextBatch`) exist for command-line tools, automation, tests and
/// platforms without SwiftUI; inside an application bundle they refuse to run, so a custom
/// transfer interface cannot be built on top of them.
public enum OpenShareIntegrationGuard {
    public enum Environment: String, Sendable {
        case application
        case appExtension
        case commandLine
        case tests
    }

    public static var environment: Environment {
        let info = ProcessInfo.processInfo
        if info.environment["XCTestConfigurationFilePath"] != nil || info.environment["XCTestSessionIdentifier"] != nil
            || info.arguments.contains(where: { $0.hasSuffix(".xctest") || $0.contains("swiftpm-testing-helper") })
            || NSClassFromString("XCTestCase") != nil {
            return .tests
        }
        let bundle = Bundle.main.bundleURL.pathExtension.lowercased()
        if bundle == "appex" { return .appExtension }
        if bundle == "app" { return .application }
        return .commandLine
    }

    /// `true` where headless transfers are allowed.
    public static var allowsHeadlessTransfers: Bool {
        switch environment {
        case .commandLine, .tests: return true
        case .application, .appExtension: return false
        }
    }

    public static let policyMessage =
        "Open Share transfers in apps run through Open Share's own interface. Present OpenShareTransferView (or use OpenShareManager) instead of starting transfers from your own screens."

    package static func requireHeadlessContext(_ operation: String) throws {
        guard allowsHeadlessTransfers else {
            throw OpenShareError.unsupportedOperation("\(operation) isn't available in apps. \(policyMessage)")
        }
    }
}
