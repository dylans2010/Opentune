import Foundation
import WatchFaceKitCore

/// Receives URLSession download progress. It never touches the stored file.
final class WFKTemplateDownloadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        onProgress(min(max(fraction, 0), 1))
    }
}

/// Downloads published templates from Listenify's trusted distribution service,
/// verifies their checksum and hands them to the cache atomically.
///
/// - Only URLs built from `WFKTemplateDistributionConfiguration` are used.
/// - Concurrent requests for the same template share one task.
/// - Cached copies are reused offline when id, version and checksum match.
/// - Transient network failures and HTTP 408/429/5xx are retried with backoff.
/// - Interrupted or corrupted downloads never enter the cache index.
public actor WFKTemplateDownloadManager {
    public let configuration: WFKTemplateDistributionConfiguration
    private let cacheManager: WFKTemplateCacheManager
    private let session: URLSession
    private let maxRetries: Int

    private var tasks: [String: Task<WFKNativeTemplateDescriptor, Error>] = [:]
    private var progressHandlers: [String: [@Sendable (Double) -> Void]] = [:]

    public init(
        configuration: WFKTemplateDistributionConfiguration,
        cacheManager: WFKTemplateCacheManager,
        session: URLSession = .shared,
        maxRetries: Int = 2
    ) {
        self.configuration = configuration
        self.cacheManager = cacheManager
        self.session = session
        self.maxRetries = max(0, maxRetries)
    }

    public func isDownloading(templateID: String, version: Int) -> Bool {
        tasks["\(templateID)|v\(version)"] != nil
    }

    /// Downloads and stores one remote template. Returns the validated cached
    /// descriptor. Throws `CancellationError` when cancelled, `URLError` for
    /// network failures, `WFKError.insufficientStorage` when space is short and
    /// `WFKError.templateIntegrityMismatch` when bytes do not match the checksum.
    public func download(
        descriptor: WFKNativeTemplateDescriptor,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> WFKNativeTemplateDescriptor {
        try WFKTemplateDownloadManager.validate(descriptor)
        let key = "\(descriptor.id)|v\(descriptor.resourceVersion)"

        // Offline reuse: a valid cached copy with the same checksum wins.
        if let cached = await cacheManager.cachedDescriptor(matching: descriptor) {
            onProgress?(1)
            return cached
        }

        if let handler = onProgress {
            progressHandlers[key, default: []].append(handler)
        }
        if let existing = tasks[key] {
            return try await existing.value
        }

        let configuration = self.configuration
        let cacheManager = self.cacheManager
        let session = self.session
        let maxRetries = self.maxRetries
        let task = Task<WFKNativeTemplateDescriptor, Error> { [weak self] in
            try await WFKTemplateDownloadManager.performDownload(
                descriptor: descriptor,
                configuration: configuration,
                cacheManager: cacheManager,
                session: session,
                maxRetries: maxRetries,
                onProgress: { progress in
                    Task { await self?.report(progress: progress, for: key) }
                }
            )
        }
        tasks[key] = task
        defer {
            tasks[key] = nil
            progressHandlers[key] = nil
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.cancelInFlight(key: key) }
        }
    }

    /// Cancels every in-flight download. Used when the user clears the cache.
    public func cancelAll() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        progressHandlers.removeAll()
    }

    // MARK: Private

    private func cancelInFlight(key: String) {
        tasks[key]?.cancel()
    }

    private func report(progress: Double, for key: String) {
        let value = min(max(progress, 0), 1)
        for handler in progressHandlers[key] ?? [] {
            handler(value)
        }
    }

    private static func validate(_ descriptor: WFKNativeTemplateDescriptor) throws {
        guard descriptor.distributionSource == .remote,
              WFKTemplateDistributionConfiguration.pathSafe(descriptor.id) != nil,
              WFKPackageValidator.isSafeFileName(descriptor.fileName),
              (descriptor.fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension,
              descriptor.resourceVersion > 0,
              descriptor.fileSizeBytes > 0,
              descriptor.fileSizeBytes <= Int64(WFKConstants.maxNativeFaceBytes),
              descriptor.hasValidChecksum else {
            throw WFKError.templateUnavailable("The template service entry is not valid.")
        }
    }

    private static func performDownload(
        descriptor: WFKNativeTemplateDescriptor,
        configuration: WFKTemplateDistributionConfiguration,
        cacheManager: WFKTemplateCacheManager,
        session: URLSession,
        maxRetries: Int,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> WFKNativeTemplateDescriptor {
        guard configuration.isConfigured,
              let anonKey = configuration.anonKey,
              let url = configuration.downloadURL(templateID: descriptor.id, version: descriptor.resourceVersion),
              configuration.isTrusted(url) else {
            throw WFKError.templateUnavailable("Watch face template downloads are not available in this build.")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "GET"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        for attempt in 0...maxRetries {
            try Task.checkCancellation()
            do {
                onProgress(0)
                let delegate = WFKTemplateDownloadProgressDelegate { progress in
                    onProgress(progress)
                }
                let (temporaryURL, response) = try await session.download(for: request, delegate: delegate)
                guard let http = response as? HTTPURLResponse else {
                    throw WFKError.templateDownloadFailed("The template service returned an invalid response.")
                }
                if (200...299).contains(http.statusCode) {
                    let data: Data
                    do {
                        data = try Data(contentsOf: temporaryURL, options: [.mappedIfSafe])
                    } catch {
                        throw WFKError.templateDownloadFailed("The downloaded template could not be read.")
                    }
                    let stored = try await cacheManager.storeDownloadedData(data, descriptor: descriptor)
                    onProgress(1)
                    return stored
                }
                if http.statusCode == 404 || http.statusCode == 410 {
                    throw WFKError.templateUnavailable("This watch face template is no longer available from Listenify.")
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw WFKError.templateDownloadFailed("The template service rejected the request.")
                }
                if attempt < maxRetries, retryableStatus(http.statusCode) {
                    try await backoff(attempt: attempt)
                    continue
                }
                throw WFKError.templateDownloadFailed("The template service returned HTTP \(http.statusCode).")
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as URLError {
                if attempt < maxRetries, isTransient(error) {
                    try await backoff(attempt: attempt)
                    continue
                }
                throw error
            } catch let error as WFKError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw WFKError.templateDownloadFailed("The watch face template could not be downloaded.")
            }
        }
        throw WFKError.templateDownloadFailed("The watch face template could not be downloaded.")
    }

    private static func retryableStatus(_ status: Int) -> Bool {
        status == 408 || status == 429 || (500...599).contains(status)
    }

    private static func isTransient(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
             .callIsActive, .resourceUnavailable:
            return true
        default:
            return false
        }
    }

    private static func backoff(attempt: Int) async throws {
        let nanoseconds = UInt64(0.4 * Double(attempt + 1) * 1_000_000_000)
        try await Task.sleep(nanoseconds: nanoseconds)
    }
}
