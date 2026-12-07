import Foundation
import AEFoundation
#if os(macOS)
import AppKit
#endif

#if os(macOS)
import AudioToolbox
import CoreAudio
#endif
#if os(iOS) || os(tvOS)
import AVFoundation
#endif

// MARK: - Device information

/// A snapshot of one Core Audio output device.
public struct AudioDeviceInfo: Sendable, Hashable, Identifiable {
    public var id: UInt32
    public var name: String
    public var uid: String
    public var transport: AEHardwareRoute.Transport
    public var nominalSampleRate: Double
    public var availableSampleRates: [Double]
    public var channelCount: Int
    public var isAlive: Bool
    public var supportsHardwareVolume: Bool

    public init(
        id: UInt32,
        name: String,
        uid: String,
        transport: AEHardwareRoute.Transport,
        nominalSampleRate: Double,
        availableSampleRates: [Double] = [],
        channelCount: Int = 2,
        isAlive: Bool = true,
        supportsHardwareVolume: Bool = false
    ) {
        self.id = id
        self.name = name
        self.uid = uid
        self.transport = transport
        self.nominalSampleRate = nominalSampleRate
        self.availableSampleRates = availableSampleRates
        self.channelCount = channelCount
        self.isAlive = isAlive
        self.supportsHardwareVolume = supportsHardwareVolume
    }

    public var route: AEHardwareRoute {
        AEHardwareRoute(
            id: uid.isEmpty ? String(id) : uid,
            name: name,
            transport: transport,
            nominalSampleRate: nominalSampleRate,
            availableSampleRates: availableSampleRates,
            channelCount: channelCount,
            supportsHardwareVolume: supportsHardwareVolume
        )
    }
}

// MARK: - Controller

/// Output-device inspection and control.
///
/// On macOS this drives the Core Audio HAL directly. On iOS the platform owns the output route, so
/// the controller reports the `AVAudioSession` route and refuses rate/exclusive control. On other
/// platforms it reports no hardware.
public final class AudioDeviceController: @unchecked Sendable {
    public init() {}

    // MARK: Cross-platform route

    public func currentRoute() -> AEHardwareRoute? {
        #if os(macOS)
        guard let device = Self.defaultOutputDeviceID() else { return nil }
        return route(for: device)
        #elseif os(iOS) || os(tvOS)
        return Self.sessionRoute()
        #else
        return nil
        #endif
    }

    public func availableRoutes() -> [AEHardwareRoute] {
        #if os(macOS)
        return outputDevices().filter(\.isAlive).map(\.route)
        #elseif os(iOS) || os(tvOS)
        return currentRoute().map { [$0] } ?? []
        #else
        return []
        #endif
    }

    // MARK: Rate matching

    /// Requests the device's nominal sample rate and verifies that it took effect.
    @discardableResult
    public func requestSampleRate(_ sampleRate: Double) throws(AEError) -> Double {
        #if os(macOS)
        guard sampleRate >= 8_000, sampleRate <= 768_000 else {
            throw .invalid("Unsupported sample rate \(sampleRate).")
        }
        guard let device = Self.defaultOutputDeviceID() else {
            throw .capability("No default output device is available.")
        }
        return try setNominalSampleRate(sampleRate, on: device)
        #else
        throw .capability("iOS manages the output sample rate; an app cannot change it per track.")
        #endif
    }

    // MARK: Exclusive access

    public func setExclusiveAccess(_ enabled: Bool) throws(AEError) {
        #if os(macOS)
        if enabled {
            guard let device = Self.defaultOutputDeviceID() else {
                throw .capability("No default output device is available.")
            }
            try hogMode.acquire(on: device)
        } else {
            hogMode.release()
        }
        #else
        throw .capability("Exclusive device access is only available on macOS.")
        #endif
    }

    public var isExclusiveAccessHeld: Bool {
        #if os(macOS)
        return hogMode.isHeld
        #else
        return false
        #endif
    }

    /// Releases exclusive access. Safe to call repeatedly and from any teardown path.
    public func releaseExclusiveAccess() {
        #if os(macOS)
        hogMode.release()
        #endif
    }

    #if os(macOS)
    public let hogMode = HogModeManager()

    // MARK: Device enumeration

    public static func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        )
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    public func outputDevices() -> [AudioDeviceInfo] {
        var address = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var identifiers = [AudioDeviceID](repeating: 0, count: count)
        let status = identifiers.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else { return [] }
        return identifiers.compactMap { info(for: $0) }
    }

    public func info(for device: AudioDeviceID) -> AudioDeviceInfo? {
        guard Self.isAlive(device) else { return nil }
        let channels = Self.outputChannelCount(device)
        guard channels > 0 else { return nil }
        let transportRaw = Self.uint32Property(kAudioDevicePropertyTransportType, device: device) ?? 0
        return AudioDeviceInfo(
            id: device,
            name: Self.stringProperty(kAudioObjectPropertyName, device: device) ?? "Audio Device",
            uid: Self.stringProperty(kAudioDevicePropertyDeviceUID, device: device) ?? "",
            transport: Self.transport(transportRaw),
            nominalSampleRate: Self.nominalSampleRate(of: device) ?? 0,
            availableSampleRates: Self.availableSampleRates(device),
            channelCount: channels,
            isAlive: true,
            supportsHardwareVolume: Self.supportsHardwareVolume(device)
        )
    }

    public func route(for device: AudioDeviceID) -> AEHardwareRoute? {
        info(for: device)?.route
    }

    public func nominalSampleRate(of device: AudioDeviceID) -> Double? {
        Self.nominalSampleRate(of: device)
    }

    @discardableResult
    public func setNominalSampleRate(_ sampleRate: Double, on device: AudioDeviceID) throws(AEError) -> Double {
        guard Self.isAlive(device) else {
            throw .capability("The output device is no longer available.")
        }
        var address = Self.address(kAudioDevicePropertyNominalSampleRate)
        var value = Float64(sampleRate)
        let status = AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value
        )
        guard status == noErr else {
            throw AEError(
                code: .capabilityUnavailable,
                message: "Core Audio rejected the sample-rate change (status \(status))."
            )
        }
        guard let readBack = Self.nominalSampleRate(of: device), abs(readBack - sampleRate) < 0.5 else {
            throw AEError(
                code: .verificationFailed,
                message: "The device did not accept \(Int(sampleRate)) Hz; it reports \(Int(Self.nominalSampleRate(of: device) ?? 0)) Hz."
            )
        }
        return readBack
    }

    // MARK: HAL helpers

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func isAlive(_ device: AudioDeviceID) -> Bool {
        (uint32Property(kAudioDevicePropertyDeviceIsAlive, device: device) ?? 0) != 0
    }

    static func uint32Property(_ selector: AudioObjectPropertySelector, device: AudioDeviceID) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value
    }

    static func nominalSampleRate(of device: AudioDeviceID) -> Double? {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var value: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value
    }

    static func availableSampleRates(_ device: AudioDeviceID) -> [Double] {
        var address = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
        let status = ranges.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else { return [] }
        var rates: [Double] = []
        for range in ranges where range.mMaximum > 0 {
            if abs(range.mMaximum - range.mMinimum) < 0.5 {
                rates.append(range.mMinimum)
            } else {
                rates.append(range.mMinimum)
                rates.append(range.mMaximum)
            }
        }
        return Array(Set(rates)).sorted()
    }

    static func outputChannelCount(_ device: AudioDeviceID) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func supportsHardwareVolume(_ device: AudioDeviceID) -> Bool {
        var address = address(
            kAudioDevicePropertyVolumeScalar,
            scope: kAudioDevicePropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    static func stringProperty(_ selector: AudioObjectPropertySelector, device: AudioDeviceID) -> String? {
        var address = address(selector)
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr else { return nil }
        return value as String
    }

    static func transport(_ raw: UInt32) -> AEHardwareRoute.Transport {
        switch raw {
        case kAudioDeviceTransportTypeBuiltIn: .builtInSpeaker
        case kAudioDeviceTransportTypeUSB: .usbDAC
        case kAudioDeviceTransportTypeThunderbolt: .thunderbolt
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeAirPlay: .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .hdmi
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: .aggregate
        case kAudioDeviceTransportTypeVirtual: .aggregate
        default: .unknown
        }
    }

    #else

    // MARK: Non-macOS stubs

    public func outputDevices() -> [AudioDeviceInfo] { [] }
    public func info(for device: UInt32) -> AudioDeviceInfo? { nil }
    public func route(for device: UInt32) -> AEHardwareRoute? { nil }
    public func nominalSampleRate(of device: UInt32) -> Double? { nil }

    @discardableResult
    public func setNominalSampleRate(_ sampleRate: Double, on device: UInt32) throws(AEError) -> Double {
        throw .capability("Direct device sample-rate control requires macOS.")
    }

    #endif

    #if os(iOS) || os(tvOS)
    static func sessionRoute() -> AEHardwareRoute? {
        let session = AVAudioSession.sharedInstance()
        guard let port = session.currentRoute.outputs.first else { return nil }
        let transport: AEHardwareRoute.Transport
        switch port.portType {
        case .builtInSpeaker: transport = .builtInSpeaker
        case .builtInReceiver: transport = .builtInReceiver
        case .headphones, .headsetMic: transport = .wiredHeadphones
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: transport = .bluetooth
        case .airPlay: transport = .airPlay
        case .carAudio: transport = .carAudio
        case .usbAudio: transport = .usbDAC
        case .HDMI, .displayPort: transport = .hdmi
        case .thunderbolt: transport = .thunderbolt
        default: transport = .unknown
        }
        let channels = port.channels?.count ?? 2
        return AEHardwareRoute(
            id: port.uid,
            name: port.portName,
            transport: transport,
            nominalSampleRate: session.sampleRate,
            availableSampleRates: [session.sampleRate],
            channelCount: channels,
            isExclusive: false,
            supportsHardwareVolume: false
        )
    }
    #endif
}

// MARK: - Hog mode

#if os(macOS)
/// Safe exclusive (hog) access for an external DAC.
///
/// The process PID is written to `kAudioDevicePropertyHogMode` and verified. Release is attempted
/// on deactivate, deinit, sleep and termination so the device is never left locked.
public final class HogModeManager: @unchecked Sendable {
    private let lock = NSLock()
    private var deviceID: AudioDeviceID?
    private var observers: [NSObjectProtocol] = []
    private var registered = false

    public init() {}

    deinit {
        release()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    public var isHeld: Bool {
        lock.lock(); defer { lock.unlock() }
        return deviceID != nil
    }

    @discardableResult
    public func acquire(on device: AudioDeviceID) throws(AEError) -> Bool {
        registerObserversIfNeeded()
        var address = AudioDeviceController.address(kAudioDevicePropertyHogMode)
        var pid = pid_t(getpid())
        let status = AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<pid_t>.size), &pid
        )
        guard status == noErr else {
            throw AEError(
                code: .capabilityUnavailable,
                message: "Exclusive access was refused by the device or the system (status \(status))."
            )
        }
        var readBack = pid_t(0)
        var size = UInt32(MemoryLayout<pid_t>.size)
        let readStatus = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &readBack)
        guard readStatus == noErr, readBack == pid else {
            throw AEError(
                code: .verificationFailed,
                message: "The device did not confirm exclusive access."
            )
        }
        lock.lock()
        deviceID = device
        lock.unlock()
        return true
    }

    public func release() {
        lock.lock()
        let device = deviceID
        deviceID = nil
        lock.unlock()
        guard let device else { return }
        var address = AudioDeviceController.address(kAudioDevicePropertyHogMode)
        var pid = pid_t(0)
        _ = AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<pid_t>.size), &pid
        )
    }

    private func registerObserversIfNeeded() {
        lock.lock()
        if registered {
            lock.unlock()
            return
        }
        registered = true
        lock.unlock()

        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                self?.release()
            }
        )
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(
            workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
                self?.release()
            }
        )
        observers.append(
            workspaceCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil) { [weak self] _ in
                self?.release()
            }
        )
    }
}
#else
/// Exclusive device access is a macOS capability. On other platforms every call reports that.
public final class HogModeManager: @unchecked Sendable {
    public init() {}
    public var isHeld: Bool { false }
    @discardableResult
    public func acquire(on device: UInt32) throws(AEError) -> Bool {
        throw .capability("Exclusive device access is only available on macOS.")
    }
    public func release() {}
}
#endif
