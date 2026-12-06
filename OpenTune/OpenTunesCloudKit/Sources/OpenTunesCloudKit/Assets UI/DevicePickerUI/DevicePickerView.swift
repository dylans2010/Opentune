#if canImport(SwiftUI)
import SwiftUI

/// One selectable playback device, built only from registered and live data.
public struct PlaybackDeviceOption: Identifiable, Hashable, Sendable {
    public var id: DeviceID
    public var name: String
    public var platform: String
    public var isCurrent: Bool
    public var isPlaying: Bool
    public var isAvailable: Bool
    public var trackTitle: String?

    public init(
        id: DeviceID,
        name: String,
        platform: String,
        isCurrent: Bool,
        isPlaying: Bool,
        isAvailable: Bool,
        trackTitle: String? = nil
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.isAvailable = isAvailable
        self.trackTitle = trackTitle
    }
}

/// Builds device options from the account's registered devices and live
/// playback snapshots. No synthetic or hardcoded devices are ever listed.
public enum PlaybackDeviceOptions {
    public static func make(
        devices: [RegisteredDevice],
        snapshots: [PlaybackSnapshot],
        currentDeviceID: DeviceID,
        now: Date = Date()
    ) -> [PlaybackDeviceOption] {
        let playbackByDevice = Dictionary(
            snapshots.map { ($0.deviceID, $0) },
            uniquingKeysWith: { lhs, rhs in lhs.updatedAt >= rhs.updatedAt ? lhs : rhs }
        )
        return devices
            .filter(\.isActive)
            .map { device in
                let snapshot = playbackByDevice[device.id]
                let isAvailable = (snapshot.map { !$0.isStale(at: now) } ?? false) || device.id == currentDeviceID
                return PlaybackDeviceOption(
                    id: device.id,
                    name: device.resolvedName,
                    platform: device.platform,
                    isCurrent: device.id == currentDeviceID,
                    isPlaying: snapshot?.isPlaying == true,
                    isAvailable: isAvailable,
                    trackTitle: snapshot?.track?.title
                )
            }
            .sorted { lhs, rhs in
                if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
                if lhs.isPlaying != rhs.isPlaying { return lhs.isPlaying }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }
}

/// Compact native destination picker for Now Playing.
public struct PlaybackDevicePicker: View {
    public let options: [PlaybackDeviceOption]
    public let onSelect: @Sendable (DeviceID) -> Void
    public let onTransfer: @Sendable (DeviceID) -> Void

    public init(
        options: [PlaybackDeviceOption],
        onSelect: @escaping @Sendable (DeviceID) -> Void,
        onTransfer: @escaping @Sendable (DeviceID) -> Void
    ) {
        self.options = options
        self.onSelect = onSelect
        self.onTransfer = onTransfer
    }

    public var body: some View {
        Menu {
            if options.isEmpty {
                Text("No other devices are signed in.")
            } else {
                ForEach(options) { option in
                    if option.isCurrent {
                        Label("\(option.name) (This Device)", systemImage: "checkmark")
                    } else {
                        Button {
                            onSelect(option.id)
                        } label: {
                            Label(
                                option.trackTitle.map { "\(option.name) · \($0)" } ?? option.name,
                                systemImage: option.platform == "macOS" ? "laptopcomputer" : "iphone"
                            )
                        }
                        Button("Send Playback to \(option.name)") {
                            onTransfer(option.id)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "airplayaudio")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Choose Playback Device")
    }
}
#endif
