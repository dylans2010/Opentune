import Foundation
import WatchFaceKitCore
import Combine

/// Connected Apple Watch identity shared by WatchFaceKit screens.
///
/// The value is fed by the existing Apple Watch pairing stack (Listenify
/// Connect / WSE engine on iPhone, WatchConnectivity on watchOS). WatchFaceKit
/// never queries pairing state on its own and never stores device identifiers
/// beyond the current in-memory profile.
@MainActor
public final class WFKDeviceManager: ObservableObject {
    public static let shared = WFKDeviceManager()

    /// Best known connected Apple Watch, or nil when no watch is paired or the
    /// model cannot be determined through supported APIs.
    @Published public private(set) var connectedWatch: WFKDeviceProfile?
    @Published public private(set) var isReachable: Bool = false

    private init() {}

    public func update(profile: WFKDeviceProfile?, isReachable: Bool = false) {
        if connectedWatch != profile { connectedWatch = profile }
        if self.isReachable != isReachable { self.isReachable = isReachable }
    }

    public func clear() {
        update(profile: nil, isReachable: false)
    }

    /// Compatibility of a template with the currently connected watch, or nil
    /// when no watch is connected. Unknown models are reported as compatibility
    /// issues by the engine instead of being hidden.
    public func compatibility(for template: WFKFaceTemplate) -> WFKCompatibilityResult? {
        guard let connectedWatch else { return nil }
        return WFKCompatibilityEngine.evaluate(template: template, device: connectedWatch)
    }

    public func nativeInstallation(for template: WFKFaceTemplate) -> WFKCompatibilityResult? {
        guard let connectedWatch else { return nil }
        return WFKCompatibilityEngine.evaluateNativeInstallation(template: template, device: connectedWatch)
    }
}
