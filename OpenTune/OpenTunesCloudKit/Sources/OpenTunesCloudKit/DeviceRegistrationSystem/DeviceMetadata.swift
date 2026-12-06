import Foundation

/// Platform-independent description of the physical installation.
public struct DeviceMetadata: Codable, Hashable, Sendable {
    public enum Platform: String, Codable, Sendable, CaseIterable {
        case iOS
        case macOS
        case visionOS
        case unknown
    }

    public var displayName: String
    public var platform: Platform
    public var model: String
    public var osVersion: String
    public var appVersion: String
    public var appBuild: String

    public init(
        displayName: String,
        platform: Platform,
        model: String,
        osVersion: String,
        appVersion: String,
        appBuild: String
    ) {
        self.displayName = displayName
        self.platform = platform
        self.model = model
        self.osVersion = osVersion
        self.appVersion = appVersion
        self.appBuild = appBuild
    }
}

public protocol DeviceMetadataProviding: Sendable {
    func currentMetadata() async -> DeviceMetadata
}

/// Real metadata from the running process and bundle. No device fingerprinting:
/// this is descriptive registration information, not an identity source.
public struct DefaultDeviceMetadataProvider: DeviceMetadataProviding {
    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    public func currentMetadata() async -> DeviceMetadata {
        let info = ProcessInfo.processInfo
        #if os(macOS)
        let platform = DeviceMetadata.Platform.macOS
        #elseif os(visionOS)
        let platform = DeviceMetadata.Platform.visionOS
        #elseif os(iOS)
        let platform = DeviceMetadata.Platform.iOS
        #else
        let platform = DeviceMetadata.Platform.unknown
        #endif

        let localizedName = Self.hostName(info)
        let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        let build = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        let model = info.machineModel ?? platform.rawValue

        return DeviceMetadata(
            displayName: localizedName,
            platform: platform,
            model: model,
            osVersion: info.operatingSystemVersionString,
            appVersion: version,
            appBuild: build
        )
    }

    private static func hostName(_ info: ProcessInfo) -> String {
        let name = info.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "OpenTunes Device" : name
    }
}

private extension ProcessInfo {
    var machineModel: String? {
        #if os(iOS)
        // `utsname` is a stable, descriptive model family, not a hardware identifier.
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
        #else
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
        #endif
    }
}
