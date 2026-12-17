import Combine
import Darwin
import Foundation
import MetricKit
import OpenTuneCore
import SwiftUI
import UIKit

struct AppCrashRecord: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case exception
        case signal
        case metricKit
        case hang
        case cpuException
        case diskWriteException
        case unexpectedTermination

        var title: String {
            switch self {
            case .exception: return "Uncaught exception"
            case .signal: return "Crash"
            case .metricKit: return "Crash (MetricKit)"
            case .hang: return "App hang"
            case .cpuException: return "CPU exception"
            case .diskWriteException: return "Disk write exception"
            case .unexpectedTermination: return "Closed unexpectedly"
            }
        }
    }

    let id: UUID
    let date: Date
    let kind: Kind
    let summary: String
    let detail: String?
    let appVersion: String
    let osVersion: String
    let logFileName: String?
    var alertPresented: Bool
    var stackFrames: [String]

    /// Only hard terminations raise the "Listenify has Crashed" alert — hangs
    /// and resource exceptions are recorded but don't claim a crash.
    var isConfirmedCrash: Bool {
        switch kind {
        case .exception, .signal, .metricKit: return true
        default: return false
        }
    }

    var feedbackTitle: String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return String("Crash: \(trimmed.isEmpty ? kind.title : trimmed)".prefix(90))
    }

    var feedbackDescription: String {
        var lines = [
            "What I was doing when it crashed:",
            "",
            "",
            "Crash details:",
            "- When: \(date.formatted(date: .abbreviated, time: .standard))",
            "- Type: \(kind.title)",
            "- Summary: \(summary)",
        ]
        if let detail, !detail.isEmpty {
            lines.append("- Detail: \(detail)")
        }
        lines.append("- App version: \(appVersion)")
        lines.append("- OS: \(osVersion)")
        if let logFileName {
            lines.append("- Crash log: \(logFileName) (attached to this issue)")
        }
        return lines.joined(separator: "\n")
    }
}

extension AppCrashRecord {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        kind = try container.decode(Kind.self, forKey: .kind)
        summary = try container.decode(String.self, forKey: .summary)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        appVersion = try container.decode(String.self, forKey: .appVersion)
        osVersion = try container.decode(String.self, forKey: .osVersion)
        logFileName = try container.decodeIfPresent(String.self, forKey: .logFileName)
        alertPresented = try container.decodeIfPresent(Bool.self, forKey: .alertPresented) ?? false
        stackFrames = try container.decodeIfPresent([String].self, forKey: .stackFrames) ?? []
    }
}

private struct AppCrashSessionMarker: Codable, Sendable {
    let startedAt: Date
    let appVersion: String
    let osVersion: String
}

private struct AppCrashExceptionMarker: Codable, Sendable {
    let date: Date
    let name: String
    let reason: String?
    let callStackSymbols: [String]
    let appVersion: String
    let osVersion: String
}

private struct AppCrashMetricReport: Sendable {
    let periodBegin: Date
    let periodEnd: Date
    let kind: AppCrashRecord.Kind
    let summary: String
    let detail: String?
    let stackFrames: [String]
    let body: Data
}

private nonisolated(unsafe) var appCrashPreviousExceptionHandler: NSUncaughtExceptionHandler?
private nonisolated(unsafe) var appCrashExceptionMarkerPath: String?
private nonisolated(unsafe) var appCrashMarkerAppVersion = ""
private nonisolated(unsafe) var appCrashMarkerOSVersion = ""
private nonisolated(unsafe) var appCrashSignalMarkerFD: Int32 = -1

/// Marker format: one signal-number byte followed by UTF-8 backtrace symbol
/// lines, so the next launch can report where the crash actually happened.
private func appCrashSignalHandler(_ signalNumber: Int32) {
    let fd = appCrashSignalMarkerFD
    if fd >= 0 {
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 160)
        let depth = backtrace(&frames, Int32(frames.count))
        let frameCount = Int(depth)
        if frameCount > 0, let symbols = backtrace_symbols(&frames, depth) {
            var lines: [String] = []
            lines.reserveCapacity(frameCount)
            for index in 0..<frameCount {
                if let cString = symbols[index] {
                    lines.append(String(cString: cString))
                }
            }
            var payload = [UInt8(truncatingIfNeeded: signalNumber)]
            payload.append(contentsOf: lines.joined(separator: "\n").utf8)
            payload.withUnsafeBytes { pointer in
                _ = write(fd, pointer.baseAddress, pointer.count)
            }
        } else {
            var byte = UInt8(truncatingIfNeeded: signalNumber)
            _ = write(fd, &byte, 1)
        }
        _ = fsync(fd)
    }
    signal(signalNumber, SIG_DFL)
    raise(signalNumber)
    _exit(128 + signalNumber)
}

@MainActor
final class AppCrashController: NSObject, ObservableObject {
    static let shared = AppCrashController()

    @Published private(set) var records: [AppCrashRecord] = []
    @Published private(set) var pendingAlertRecord: AppCrashRecord?

    private var started = false
    private var observers: [NSObjectProtocol] = []

    private static var directoryURL: URL {
        OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("CrashReports", isDirectory: true)
    }

    private var recordsURL: URL { Self.directoryURL.appendingPathComponent("records.json") }
    private var sessionMarkerURL: URL { Self.directoryURL.appendingPathComponent("session.json") }
    private var exceptionMarkerURL: URL { Self.directoryURL.appendingPathComponent("exception-marker.json") }
    private var signalMarkerURL: URL { Self.directoryURL.appendingPathComponent("signal-marker.bin") }

    private override init() {
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        loadRecords()
        consumePreviousSessionMarkers()
        installExceptionHandler()
        installSignalHandlers()
        MXMetricManager.shared.add(self)
        observeLifecycle()
        if UIApplication.shared.applicationState != .background {
            writeSessionMarker()
        }
        updatePendingAlert()
    }

    func record(id: String) -> AppCrashRecord? {
        records.first { $0.id.uuidString == id }
    }

    func logFileURL(for record: AppCrashRecord) -> URL? {
        guard let logFileName = record.logFileName else { return nil }
        let url = Self.directoryURL.appendingPathComponent(logFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func dismissPendingAlert() {
        guard let pending = pendingAlertRecord else { return }
        pendingAlertRecord = nil
        if let index = records.firstIndex(where: { $0.id == pending.id }) {
            records[index].alertPresented = true
            persistRecords()
        }
    }

    func deleteRecords(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where records.indices.contains(index) {
            removeLogFile(for: records[index])
            records.remove(at: index)
        }
        persistRecords()
        updatePendingAlert()
    }

    func clearAllRecords() {
        for record in records {
            removeLogFile(for: record)
        }
        records = []
        pendingAlertRecord = nil
        persistRecords()
    }

    private func observeLifecycle() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppCrashController.shared.writeSessionMarker() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppCrashController.shared.removeSessionMarker() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppCrashController.shared.removeSessionMarker() }
        })
    }

    private func writeSessionMarker() {
        let marker = AppCrashSessionMarker(
            startedAt: Date(),
            appVersion: AppVersionInfo.current.displayString,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString
        )
        if let data = try? JSONEncoder().encode(marker) {
            try? data.write(to: sessionMarkerURL, options: .atomic)
        }
    }

    private func removeSessionMarker() {
        try? FileManager.default.removeItem(at: sessionMarkerURL)
    }

    private func consumePreviousSessionMarkers() {
        let fileManager = FileManager.default
        let session = (try? Data(contentsOf: sessionMarkerURL))
            .flatMap { try? JSONDecoder().decode(AppCrashSessionMarker.self, from: $0) }
        var consumedConfirmedCrash = false

        if let data = try? Data(contentsOf: exceptionMarkerURL),
           let marker = try? JSONDecoder().decode(AppCrashExceptionMarker.self, from: data) {
            let summary = marker.reason.map { "\(marker.name): \($0)" } ?? marker.name
            appendRecord(
                date: marker.date,
                kind: .exception,
                summary: summary,
                detail: marker.callStackSymbols.first,
                appVersion: marker.appVersion,
                osVersion: marker.osVersion,
                stackFrames: marker.callStackSymbols,
                body: Self.localLogBody(
                    kind: .exception,
                    date: marker.date,
                    summary: summary,
                    detail: marker.reason,
                    appVersion: marker.appVersion,
                    osVersion: marker.osVersion,
                    callStackSymbols: marker.callStackSymbols
                )
            )
            consumedConfirmedCrash = true
        }
        try? fileManager.removeItem(at: exceptionMarkerURL)

        if let data = try? Data(contentsOf: signalMarkerURL), let byte = data.first {
            if !consumedConfirmedCrash {
                let signalNumber = Int32(byte)
                let date = modificationDate(of: signalMarkerURL) ?? session?.startedAt ?? Date()
                let summary = Self.signalSummary(signalNumber)
                let stackText = String(data: data.dropFirst(), encoding: .utf8) ?? ""
                let stackFrames = stackText
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                appendRecord(
                    date: date,
                    kind: .signal,
                    summary: summary,
                    detail: stackFrames.isEmpty
                        ? "Signal \(signalNumber) terminated the previous session."
                        : "Signal \(signalNumber) terminated the previous session.\n\n\(stackFrames.prefix(12).joined(separator: "\n"))",
                    appVersion: session?.appVersion ?? AppVersionInfo.current.displayString,
                    osVersion: session?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
                    stackFrames: Array(stackFrames.prefix(24)),
                    body: Self.localLogBody(
                        kind: .signal,
                        date: date,
                        summary: summary,
                        detail: "Signal \(signalNumber)",
                        appVersion: session?.appVersion ?? AppVersionInfo.current.displayString,
                        osVersion: session?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
                        callStackSymbols: stackFrames
                    )
                )
                consumedConfirmedCrash = true
            }
        }
        try? fileManager.removeItem(at: signalMarkerURL)

        if let session, !consumedConfirmedCrash {
            let date = modificationDate(of: sessionMarkerURL) ?? session.startedAt
            let summary = "Listenify closed unexpectedly"
            appendRecord(
                date: date,
                kind: .unexpectedTermination,
                summary: summary,
                detail: "The previous session ended without a clean background or termination. This can be a crash, a force-quit, or the system killing the app.",
                appVersion: session.appVersion,
                osVersion: session.osVersion,
                body: Self.localLogBody(
                    kind: .unexpectedTermination,
                    date: date,
                    summary: summary,
                    detail: "Session started \(session.startedAt.formatted(date: .abbreviated, time: .standard)) and never reached a clean background or termination.",
                    appVersion: session.appVersion,
                    osVersion: session.osVersion,
                    callStackSymbols: []
                ),
                alertPresented: true
            )
        }
        removeSessionMarker()
        persistRecords()
    }

    private func installExceptionHandler() {
        appCrashExceptionMarkerPath = exceptionMarkerURL.path
        appCrashMarkerAppVersion = AppVersionInfo.current.displayString
        appCrashMarkerOSVersion = ProcessInfo.processInfo.operatingSystemVersionString
        appCrashPreviousExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler { exception in
            if let path = appCrashExceptionMarkerPath {
                let marker = AppCrashExceptionMarker(
                    date: Date(),
                    name: exception.name.rawValue,
                    reason: exception.reason,
                    callStackSymbols: exception.callStackSymbols,
                    appVersion: appCrashMarkerAppVersion,
                    osVersion: appCrashMarkerOSVersion
                )
                if let data = try? JSONEncoder().encode(marker) {
                    try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
                }
            }
            appCrashPreviousExceptionHandler?(exception)
        }
    }

    private func installSignalHandlers() {
        appCrashSignalMarkerFD = open(signalMarkerURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        for signalNumber in [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGSYS, SIGTRAP] {
            signal(signalNumber, appCrashSignalHandler)
        }
    }

    private func ingestMetricReports(_ reports: [AppCrashMetricReport]) {
        guard !reports.isEmpty else { return }
        let existing = records
        var processedByPeriod: [TimeInterval: Int] = [:]
        for report in reports {
            let windowStart = report.periodBegin.addingTimeInterval(-3600)
            let windowEnd = report.periodEnd.addingTimeInterval(3600)
            let alreadyRecordedCount = existing.filter {
                if report.kind == .metricKit {
                    // A local marker record already describes this crash better.
                    return $0.isConfirmedCrash && $0.date >= windowStart && $0.date <= windowEnd
                }
                return $0.kind == report.kind && $0.date >= windowStart && $0.date <= windowEnd
            }.count
            let processed = processedByPeriod[report.periodEnd.timeIntervalSince1970, default: 0]
            processedByPeriod[report.periodEnd.timeIntervalSince1970] = processed + 1
            guard processed >= alreadyRecordedCount else { continue }
            appendRecord(
                date: report.periodEnd,
                kind: report.kind,
                summary: report.summary,
                detail: report.detail,
                appVersion: AppVersionInfo.current.displayString,
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                stackFrames: report.stackFrames,
                body: report.body
            )
        }
        persistRecords()
        updatePendingAlert()
    }

    private func appendRecord(
        date: Date,
        kind: AppCrashRecord.Kind,
        summary: String,
        detail: String?,
        appVersion: String,
        osVersion: String,
        stackFrames: [String] = [],
        body: Data,
        alertPresented: Bool = false
    ) {
        let id = UUID()
        let logFileName = writeLogFile(id: id, date: date, appVersion: appVersion, osVersion: osVersion, body: body)
        let record = AppCrashRecord(
            id: id,
            date: date,
            kind: kind,
            summary: summary,
            detail: detail,
            appVersion: appVersion,
            osVersion: osVersion,
            logFileName: logFileName,
            alertPresented: alertPresented,
            stackFrames: stackFrames
        )
        records.insert(record, at: 0)
        records.sort { $0.date > $1.date }
        if records.count > 20 {
            for trimmed in records[20...] {
                removeLogFile(for: trimmed)
            }
            records = Array(records.prefix(20))
        }
        OpenTuneLog.diagnostics.notice("Recorded app failure: \(kind.rawValue, privacy: .public)")
    }

    private func writeLogFile(id: UUID, date: Date, appVersion: String, osVersion: String, body: Data) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        var fileName = "Listenify-\(formatter.string(from: date)).ips"
        if FileManager.default.fileExists(atPath: Self.directoryURL.appendingPathComponent(fileName).path) {
            fileName = "Listenify-\(formatter.string(from: date))-\(id.uuidString.prefix(8)).ips"
        }
        let header: [String: Any] = [
            "app_name": "Listenify",
            "timestamp": ISO8601DateFormatter().string(from: date),
            "app_version": appVersion,
            "bundleID": Bundle.main.bundleIdentifier ?? "com.opentune.ios",
            "platform": 2,
            "os_version": osVersion,
            "bug_type": "309",
            "incident_id": id.uuidString,
            "name": "Listenify",
            "share_with_app_devs": 1,
            "is_first_party": 0,
        ]
        guard let headerData = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]) else {
            return nil
        }
        var contents = headerData
        contents.append(Data("\n".utf8))
        contents.append(body)
        do {
            try contents.write(to: Self.directoryURL.appendingPathComponent(fileName), options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    private static func localLogBody(
        kind: AppCrashRecord.Kind,
        date: Date,
        summary: String,
        detail: String?,
        appVersion: String,
        osVersion: String,
        callStackSymbols: [String]
    ) -> Data {
        let payload: [String: Any] = [
            "source": "Listenify AppCrashController",
            "note": "iOS does not expose the system .ips crash report to sandboxed apps. This log is generated on device from the crash marker Listenify recorded before terminating; MetricKit diagnostics are attached as their own records when iOS delivers them.",
            "kind": kind.rawValue,
            "date": ISO8601DateFormatter().string(from: date),
            "summary": summary,
            "detail": detail ?? "",
            "appVersion": appVersion,
            "osVersion": osVersion,
            "callStackSymbols": callStackSymbols,
        ]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func signalSummary(_ signalNumber: Int32) -> String {
        let name: String
        switch signalNumber {
        case SIGABRT: name = "SIGABRT"
        case SIGBUS: name = "SIGBUS"
        case SIGFPE: name = "SIGFPE"
        case SIGILL: name = "SIGILL"
        case SIGSEGV: name = "SIGSEGV"
        case SIGSYS: name = "SIGSYS"
        case SIGTRAP: name = "SIGTRAP"
        default: name = "Signal \(signalNumber)"
        }
        return "Crashed with \(name)"
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func removeLogFile(for record: AppCrashRecord) {
        guard let logFileName = record.logFileName else { return }
        try? FileManager.default.removeItem(at: Self.directoryURL.appendingPathComponent(logFileName))
    }

    private func loadRecords() {
        guard let data = try? Data(contentsOf: recordsURL),
              let decoded = try? JSONDecoder().decode([AppCrashRecord].self, from: data) else {
            records = []
            return
        }
        records = decoded.sorted { $0.date > $1.date }
    }

    private func persistRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: recordsURL, options: .atomic)
    }

    private func updatePendingAlert() {
        pendingAlertRecord = records.first { $0.isConfirmedCrash && !$0.alertPresented }
    }

    func presentCrashAlertIfNeeded(
        from presenter: UIViewController,
        onReportIssue: @escaping (AppCrashRecord) -> Void
    ) {
        guard let record = pendingAlertRecord, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: "Listenify has Crashed",
            message: Self.alertMessage(for: record),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Report Issue", style: .default) { _ in
            MainActor.assumeIsolated {
                AppCrashController.shared.dismissPendingAlert()
                onReportIssue(record)
            }
        })
        alert.addAction(UIAlertAction(title: "Not Now", style: .cancel) { _ in
            MainActor.assumeIsolated {
                AppCrashController.shared.dismissPendingAlert()
            }
        })
        presenter.present(alert, animated: true)
    }

    static func alertMessage(for record: AppCrashRecord) -> String {
        "Listenify closed unexpectedly on \(record.date.formatted(date: .abbreviated, time: .shortened)). Reporting this takes you to Diagnostics, where the crash log can be sent to the developer on GitHub so it can be fixed."
    }
}

extension AppCrashController: MXMetricManagerSubscriber {
    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {}

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var reports: [AppCrashMetricReport] = []
        for payload in payloads {
            for diagnostic in payload.crashDiagnostics ?? [] {
                reports.append(AppCrashMetricReport(
                    periodBegin: payload.timeStampBegin,
                    periodEnd: payload.timeStampEnd,
                    kind: .metricKit,
                    summary: Self.metricSummary(for: diagnostic),
                    detail: diagnostic.terminationReason ?? diagnostic.virtualMemoryRegionInfo,
                    stackFrames: Self.metricFrames(from: diagnostic.callStackTree),
                    body: diagnostic.jsonRepresentation()
                ))
            }
            for diagnostic in payload.hangDiagnostics ?? [] {
                reports.append(AppCrashMetricReport(
                    periodBegin: payload.timeStampBegin,
                    periodEnd: payload.timeStampEnd,
                    kind: .hang,
                    summary: Self.hangSummary(for: diagnostic),
                    detail: Self.metricFrames(from: diagnostic.callStackTree).first.map {
                        "Hang while running: \($0)"
                    },
                    stackFrames: Self.metricFrames(from: diagnostic.callStackTree),
                    body: diagnostic.jsonRepresentation()
                ))
            }
            for diagnostic in payload.cpuExceptionDiagnostics ?? [] {
                reports.append(AppCrashMetricReport(
                    periodBegin: payload.timeStampBegin,
                    periodEnd: payload.timeStampEnd,
                    kind: .cpuException,
                    summary: "CPU exception: app exceeded its CPU limit",
                    detail: nil,
                    stackFrames: [],
                    body: diagnostic.jsonRepresentation()
                ))
            }
            for diagnostic in payload.diskWriteExceptionDiagnostics ?? [] {
                reports.append(AppCrashMetricReport(
                    periodBegin: payload.timeStampBegin,
                    periodEnd: payload.timeStampEnd,
                    kind: .diskWriteException,
                    summary: "Disk write exception: excessive disk writes",
                    detail: nil,
                    stackFrames: Self.metricFrames(from: diagnostic.callStackTree),
                    body: diagnostic.jsonRepresentation()
                ))
            }
        }
        guard !reports.isEmpty else { return }
        Task { @MainActor in
            AppCrashController.shared.ingestMetricReports(reports)
        }
    }

    private nonisolated static func hangSummary(for diagnostic: MXHangDiagnostic) -> String {
        let seconds = diagnostic.hangDuration.converted(to: .seconds).value
        if seconds >= 60 {
            return String(format: "App hung for %.1f min", seconds / 60)
        }
        return String(format: "App hung for %.1f s", seconds)
    }

    /// MXCallStackTree only exposes a JSON representation; walk it to recover
    /// "binary+offset" frames, resolving binary UUIDs through the tree's own
    /// binary info table.
    private nonisolated static func metricFrames(from tree: MXCallStackTree) -> [String] {
        let data = tree.jsonRepresentation()
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var binaryNames: [String: String] = [:]
        collectBinaryNames(json, into: &binaryNames)
        var frames: [String] = []
        // Walk the stack MetricKit attributed the hang/crash to first — the
        // remaining per-thread stacks follow so the record still shows context.
        if let root = json as? [String: Any], let stacks = root["callStacks"] as? [Any] {
            var attributed: [Any] = []
            var others: [Any] = []
            for stack in stacks {
                if let dict = stack as? [String: Any], dict["threadAttributed"] as? Bool == true {
                    attributed.append(stack)
                } else {
                    others.append(stack)
                }
            }
            for stack in attributed + others {
                collectMetricFrames(stack, binaryNames: binaryNames, into: &frames)
                if frames.count >= 24 { break }
            }
        } else {
            collectMetricFrames(json, binaryNames: binaryNames, into: &frames)
        }
        return Array(frames.prefix(24))
    }

    private nonisolated static func collectBinaryNames(_ node: Any, into names: inout [String: String]) {
        if let dict = node as? [String: Any] {
            if let uuid = dict["uuid"] as? String, let name = dict["name"] as? String {
                names[uuid] = name
            }
            for value in dict.values { collectBinaryNames(value, into: &names) }
        } else if let array = node as? [Any] {
            for value in array { collectBinaryNames(value, into: &names) }
        }
    }

    private nonisolated static func collectMetricFrames(_ node: Any, binaryNames: [String: String], into frames: inout [String]) {
        guard frames.count < 24 else { return }
        if let dict = node as? [String: Any] {
            let isFrame = dict["subFrames"] != nil || dict["offsetIntoBinaryTextSegment"] != nil
            if isFrame {
                let uuid = dict["binaryUUID"] as? String
                let name = (dict["binaryName"] as? String)
                    ?? (dict["symbolName"] as? String)
                    ?? (dict["symbol"] as? String)
                    ?? uuid.flatMap { binaryNames[$0] }
                let offset = (dict["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value
                if let name {
                    frames.append(offset.map { "\(name)+0x\(String($0, radix: 16))" } ?? name)
                } else if let address = (dict["address"] as? NSNumber)?.uint64Value {
                    frames.append("0x\(String(address, radix: 16))")
                }
            }
            for key in dict.keys.sorted() {
                collectMetricFrames(dict[key]!, binaryNames: binaryNames, into: &frames)
            }
        } else if let array = node as? [Any] {
            for value in array { collectMetricFrames(value, binaryNames: binaryNames, into: &frames) }
        }
    }

    private nonisolated static func metricSummary(for diagnostic: MXCrashDiagnostic) -> String {
        if let terminationReason = diagnostic.terminationReason, !terminationReason.isEmpty {
            return terminationReason
        }
        var parts: [String] = []
        if let exceptionType = diagnostic.exceptionType {
            parts.append(exceptionName(exceptionType.intValue))
        }
        if let signal = diagnostic.signal {
            parts.append(signalName(signal.intValue))
        }
        return parts.isEmpty ? "Crash reported by MetricKit" : "Crashed with \(parts.joined(separator: " / "))"
    }

    private nonisolated static func exceptionName(_ value: Int) -> String {
        switch value {
        case 1: return "EXC_BAD_ACCESS"
        case 2: return "EXC_BAD_INSTRUCTION"
        case 3: return "EXC_ARITHMETIC"
        case 4: return "EXC_EMULATION"
        case 5: return "EXC_SOFTWARE"
        case 6: return "EXC_BREAKPOINT"
        case 7: return "EXC_SYSCALL"
        case 8: return "EXC_MACH_SYSCALL"
        case 9: return "EXC_RPC_ALERT"
        case 10: return "EXC_CRASH"
        case 11: return "EXC_RESOURCE"
        case 12: return "EXC_GUARD"
        case 13: return "EXC_CORPSE_NOTIFY"
        default: return "Exception \(value)"
        }
    }

    private nonisolated static func signalName(_ value: Int) -> String {
        switch value {
        case Int(SIGABRT): return "SIGABRT"
        case Int(SIGBUS): return "SIGBUS"
        case Int(SIGFPE): return "SIGFPE"
        case Int(SIGILL): return "SIGILL"
        case Int(SIGSEGV): return "SIGSEGV"
        case Int(SIGSYS): return "SIGSYS"
        case Int(SIGTRAP): return "SIGTRAP"
        default: return "Signal \(value)"
        }
    }
}

struct AppCrashAlertModifier: ViewModifier {
    @ObservedObject private var controller = AppCrashController.shared
    let onReportIssue: (AppCrashRecord) -> Void

    func body(content: Content) -> some View {
        content.alert(
            "Listenify has Crashed",
            isPresented: Binding(
                get: { controller.pendingAlertRecord != nil },
                set: { if !$0 { controller.dismissPendingAlert() } }
            ),
            presenting: controller.pendingAlertRecord
        ) { record in
            Button("Report Issue") {
                controller.dismissPendingAlert()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    onReportIssue(record)
                }
            }
            Button("Not Now", role: .cancel) {
                controller.dismissPendingAlert()
            }
        } message: { record in
            Text(AppCrashController.alertMessage(for: record))
        }
    }
}

extension View {
    func appCrashAlert(onReportIssue: @escaping (AppCrashRecord) -> Void) -> some View {
        modifier(AppCrashAlertModifier(onReportIssue: onReportIssue))
    }
}

struct AppFailuresSection: View {
    @ObservedObject private var controller = AppCrashController.shared
    @State private var confirmClear = false

    private var confirmedCount: Int { controller.records.filter(\.isConfirmedCrash).count }

    var body: some View {
        Section {
            if controller.records.isEmpty {
                Text("No app failures recorded. If Listenify crashes, hangs or trips a resource limit, the failure and its diagnostics will appear here on the next launch.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                LabeledContent("Recorded failures") {
                    Text("\(controller.records.count) total · \(confirmedCount) crashes")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }

                ForEach(controller.records) { record in
                    failureRow(record)
                }
                .onDelete { controller.deleteRecords(at: $0) }

                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("Clear App Failures", systemImage: "trash")
                }
            }
        } header: {
            Text("App Failures")
        } footer: {
            Text("iOS doesn't give apps access to the system .ips files in Settings, so Listenify builds each crash log on device from its own crash markers — signal handlers capture a backtrace, Objective-C exceptions capture their call stack, and MetricKit reports hangs and resource exceptions. Nothing is sent anywhere unless you report it on GitHub.")
        }
        .confirmationDialog("Clear all recorded app failures and their crash logs?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear App Failures", role: .destructive) {
                controller.clearAllRecords()
            }
        }
    }

    @ViewBuilder
    private func failureRow(_ record: AppCrashRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: kindIcon(record.kind))
                    .font(.title3)
                    .foregroundStyle(kindTint(record))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.summary)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(3)
                    Text("\(record.kind.title) • \(record.date.formatted(date: .abbreviated, time: .shortened)) • Listenify \(record.appVersion) • iOS \(record.osVersion)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(2)
                    if let detail = record.detail, !detail.isEmpty, record.kind != .signal {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(3)
                    }
                    if !record.stackFrames.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(record.stackFrames.prefix(3), id: \.self) { frame in
                                Text(frame)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                            if record.stackFrames.count > 3 {
                                Text("+\(record.stackFrames.count - 3) more frames")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .padding(.top, 2)
                    }
                    if let logFileName = record.logFileName {
                        Text(logFileName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 14) {
                NavigationLink(value: SettingsDestination.crashFeedback(record.id.uuidString)) {
                    Label("Report on GitHub", systemImage: "ladybug")
                }

                if let logFileURL = controller.logFileURL(for: record) {
                    ShareLink(item: logFileURL) {
                        Label("Share .ips", systemImage: "square.and.arrow.up")
                    }
                }

                NavigationLink(value: SettingsDestination.crashLog(record.id.uuidString)) {
                    Label("View Log", systemImage: "doc.text.magnifyingglass")
                }

                Button {
                    UIPasteboard.general.string = record.feedbackDescription
                    Haptics.selection()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.textAccent)
            }
            .font(.caption.weight(.medium))
        }
        .padding(.vertical, 4)
    }

    private func kindIcon(_ kind: AppCrashRecord.Kind) -> String {
        switch kind {
        case .exception: return "exclamationmark.octagon.fill"
        case .signal: return "exclamationmark.triangle.fill"
        case .metricKit: return "chart.bar.doc.horizontal.fill"
        case .hang: return "hourglass"
        case .cpuException: return "cpu"
        case .diskWriteException: return "internaldrive"
        case .unexpectedTermination: return "questionmark.circle.fill"
        }
    }

    private func kindTint(_ record: AppCrashRecord) -> Color {
        switch record.kind {
        case .exception, .signal, .metricKit: return .red
        case .hang, .cpuException, .diskWriteException: return .orange
        case .unexpectedTermination: return .orange.opacity(0.8)
        }
    }
}

/// Read-only viewer for a recorded failure's .ips diagnostic file.
struct CrashLogView: View {
    @ObservedObject private var controller = AppCrashController.shared
    let recordID: String
    @State private var logText = ""
    @State private var copied = false

    private var record: AppCrashRecord? { controller.record(id: recordID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if let record {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.summary)
                            .font(.headline)
                        Text("\(record.kind.title) • \(record.date.formatted(date: .abbreviated, time: .standard))")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }

                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            UIPasteboard.general.string = logText
                            copied = true
                            Haptics.selection()
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        } label: {
                            Label(copied ? "Copied" : "Copy Log", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)

                        if let url = controller.logFileURL(for: record) {
                            ShareLink(item: url) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if logText.isEmpty {
                    Text("Log file is unavailable or empty.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    Text(logText)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(AppSpacing.sm)
                        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                }
            }
            .padding(AppSpacing.md)
        }
        .navigationTitle("Crash Log")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: recordID) {
            logText = ""
            guard let record, let url = controller.logFileURL(for: record),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            logText = text
        }
    }
}
