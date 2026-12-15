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
        case unexpectedTermination

        var title: String {
            switch self {
            case .exception: return "Uncaught exception"
            case .signal: return "Crash"
            case .metricKit: return "Crash (MetricKit)"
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

    var isConfirmedCrash: Bool {
        kind != .unexpectedTermination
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
    let summary: String
    let detail: String?
    let body: Data
}

private nonisolated(unsafe) var appCrashPreviousExceptionHandler: NSUncaughtExceptionHandler?
private nonisolated(unsafe) var appCrashExceptionMarkerPath: String?
private nonisolated(unsafe) var appCrashMarkerAppVersion = ""
private nonisolated(unsafe) var appCrashMarkerOSVersion = ""
private nonisolated(unsafe) var appCrashSignalMarkerFD: Int32 = -1

private func appCrashSignalHandler(_ signalNumber: Int32) {
    if appCrashSignalMarkerFD >= 0 {
        var byte = UInt8(truncatingIfNeeded: signalNumber)
        _ = write(appCrashSignalMarkerFD, &byte, 1)
        _ = fsync(appCrashSignalMarkerFD)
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
                appendRecord(
                    date: date,
                    kind: .signal,
                    summary: summary,
                    detail: "Signal \(signalNumber) terminated the previous session.",
                    appVersion: session?.appVersion ?? AppVersionInfo.current.displayString,
                    osVersion: session?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
                    body: Self.localLogBody(
                        kind: .signal,
                        date: date,
                        summary: summary,
                        detail: "Signal \(signalNumber)",
                        appVersion: session?.appVersion ?? AppVersionInfo.current.displayString,
                        osVersion: session?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
                        callStackSymbols: []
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
                $0.isConfirmedCrash && $0.date >= windowStart && $0.date <= windowEnd
            }.count
            let processed = processedByPeriod[report.periodEnd.timeIntervalSince1970, default: 0]
            processedByPeriod[report.periodEnd.timeIntervalSince1970] = processed + 1
            guard processed >= alreadyRecordedCount else { continue }
            appendRecord(
                date: report.periodEnd,
                kind: .metricKit,
                summary: report.summary,
                detail: report.detail,
                appVersion: AppVersionInfo.current.displayString,
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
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
            alertPresented: alertPresented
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
                    summary: Self.metricSummary(for: diagnostic),
                    detail: diagnostic.terminationReason ?? diagnostic.virtualMemoryRegionInfo,
                    body: diagnostic.jsonRepresentation()
                ))
            }
        }
        guard !reports.isEmpty else { return }
        Task { @MainActor in
            AppCrashController.shared.ingestMetricReports(reports)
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

    var body: some View {
        Section {
            if controller.records.isEmpty {
                Text("No app failures recorded. If Listenify crashes, the failure and its crash log will appear here on the next launch.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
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
            Text("iOS doesn't give apps access to the system .ips files in Settings, so Listenify builds each crash log on device from its own crash markers and MetricKit diagnostics. Nothing is sent anywhere unless you report it on GitHub.")
        }
        .confirmationDialog("Clear all recorded app failures and their crash logs?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear App Failures", role: .destructive) {
                controller.clearAllRecords()
            }
        }
    }

    @ViewBuilder
    private func failureRow(_ record: AppCrashRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: record.isConfirmedCrash ? "exclamationmark.triangle.fill" : "questionmark.circle.fill")
                    .foregroundStyle(record.isConfirmedCrash ? .red : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.summary)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text("\(record.kind.title) • \(record.date.formatted(date: .abbreviated, time: .shortened)) • Listenify \(record.appVersion)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                    if let logFileName = record.logFileName {
                        Text(logFileName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                }
            }

            NavigationLink(value: SettingsDestination.crashFeedback(record.id.uuidString)) {
                Label("Report on GitHub", systemImage: "ladybug")
            }

            if let logFileURL = controller.logFileURL(for: record) {
                ShareLink(item: logFileURL) {
                    Label("Share Crash Log (.ips)", systemImage: "doc.text")
                }
            }
        }
        .padding(.vertical, 2)
    }
}
