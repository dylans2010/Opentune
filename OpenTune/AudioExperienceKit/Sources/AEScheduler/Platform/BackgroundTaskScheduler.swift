import Foundation
import AEFoundation

#if os(iOS) && canImport(BackgroundTasks)
import BackgroundTasks
#endif

public actor AEPlatformBackgroundScheduler {
    public let identifier: String
    private let handler: @Sendable () async -> Void
    private var isRegistered = false
    #if os(macOS) && !os(iOS)
    private var activity: NSBackgroundActivityScheduler?
    #endif

    public static var isSupportedOnCurrentPlatform: Bool {
        #if os(iOS)
        true
        #elseif os(macOS)
        true
        #else
        false
        #endif
    }

    public init(identifier: String, handler: @escaping @Sendable () async -> Void) {
        self.identifier = identifier
        self.handler = handler
    }

    public func start() async throws(AEError) {
        guard Self.isSupportedOnCurrentPlatform else {
            throw AEError(code: .capabilityUnavailable, message: "Background processing is unavailable on this platform.")
        }
        guard !isRegistered else { return }
        isRegistered = true

        #if os(iOS) && canImport(BackgroundTasks)
        let handler = self.handler
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { task in
            let box = AESendableBackgroundTask(task)
            task.expirationHandler = {
                box.task.setTaskCompleted(success: false)
            }
            Task {
                await handler()
                box.task.setTaskCompleted(success: true)
            }
        }
        if !registered {
            isRegistered = false
            throw AEError(code: .capabilityUnavailable, message: "The system rejected the background task identifier.")
        }
        #elseif os(macOS)
        let scheduler = NSBackgroundActivityScheduler(identifier: identifier)
        scheduler.repeats = true
        scheduler.interval = 15 * 60
        scheduler.qualityOfService = .utility
        let handler = self.handler
        scheduler.schedule { completion in
            Task {
                await handler()
                completion(.finished)
            }
        }
        activity = scheduler
        #endif
    }

    public func submit(earliestStart: Date) async throws(AEError) {
        guard Self.isSupportedOnCurrentPlatform else {
            throw AEError(code: .capabilityUnavailable, message: "Background processing is unavailable on this platform.")
        }
        #if os(iOS) && canImport(BackgroundTasks)
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = earliestStart
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            throw AEError(code: .capabilityUnavailable, message: "Unable to schedule background processing.", context: ["reason": "\(error)"])
        }
        #elseif os(macOS)
        if let activity {
            activity.interval = max(earliestStart.timeIntervalSinceNow, 60)
            activity.schedule { completion in
                Task {
                    await self.runHandler()
                    completion(.finished)
                }
            }
        }
        #else
        throw AEError(code: .capabilityUnavailable, message: "Background processing is unavailable on this platform.")
        #endif
    }

    public func cancel() {
        #if os(iOS) && canImport(BackgroundTasks)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        #elseif os(macOS)
        activity?.invalidate()
        activity = nil
        #endif
        isRegistered = false
    }

    private func runHandler() async {
        await handler()
    }
}

#if os(iOS) && canImport(BackgroundTasks)
final class AESendableBackgroundTask: @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }
}
#endif
