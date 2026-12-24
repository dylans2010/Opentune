import Foundation

/// Loads ads through the provider registry with deduplication, timeouts,
/// cancellation and fallback. It performs at most one provider load per
/// deduplicated request key at a time.
public actor AKAdDeliveryCoordinator {
    private let registry: AKAdProviderRegistry
    private let fallback: AKAdFallbackManager

    private struct InFlight {
        let task: Task<AKAdResponse, Error>
        var waiters: Set<UUID>
        let providerIDs: [String]
    }

    private var inFlight: [UUID: InFlight] = [:]
    private var dedupeIndex: [String: UUID] = [:]
    private var lastErrors: [String: String] = [:]

    public init(registry: AKAdProviderRegistry, fallback: AKAdFallbackManager) {
        self.registry = registry
        self.fallback = fallback
    }

    /// Loads one advertisement. Concurrent requests with the same placement,
    /// format and provider selection share a single provider load.
    public func load(
        _ request: AKAdRequest,
        explicitProviderID: String? = nil,
        providerConfiguration: AKAdProviderConfiguration
    ) async throws -> AKAdResponse {
        let key = dedupeKey(request: request, explicitProviderID: explicitProviderID)
        if let existingID = dedupeIndex[key], var existing = inFlight[existingID] {
            existing.waiters.insert(request.id)
            inFlight[existingID] = existing
            return try await awaitTask(existingID: existingID, task: existing.task, wait: request.id)
        }

        let candidates = await registry.candidateProviders(explicitID: explicitProviderID)
        let candidateIDs = candidates.map(\.identifier)
        let taskID = UUID()
        let task = Task<AKAdResponse, Error> { [self, registry, fallback] in
            do {
                let response = try await Self.performLoad(
                    request: request,
                    explicitProviderID: explicitProviderID,
                    providerConfiguration: providerConfiguration,
                    registry: registry,
                    fallback: fallback,
                    candidates: candidates
                )
                await self.finish(taskID: taskID, error: nil)
                return response
            } catch {
                await self.finish(taskID: taskID, error: error)
                throw error
            }
        }
        inFlight[taskID] = InFlight(task: task, waiters: [request.id], providerIDs: candidateIDs)
        dedupeIndex[key] = taskID
        return try await awaitTask(taskID: taskID, task: task, wait: request.id)
    }

    private func awaitTask(taskID: UUID, task: Task<AKAdResponse, Error>, wait requestID: UUID) async throws -> AKAdResponse {
        do {
            return try await task.value
        } catch {
            removeWaiter(taskID: taskID, requestID: requestID)
            throw error
        }
    }

    private func finish(taskID: UUID, error: Error?) {
        guard let entry = inFlight.removeValue(forKey: taskID) else { return }
        for (key, value) in dedupeIndex where value == taskID {
            dedupeIndex.removeValue(forKey: key)
        }
        if let error, let providerID = entry.providerIDs.first {
            lastErrors[providerID] = error.localizedDescription
        }
    }

    private func removeWaiter(taskID: UUID, requestID: UUID) {
        guard var entry = inFlight[taskID] else { return }
        entry.waiters.remove(requestID)
        if entry.waiters.isEmpty {
            entry.task.cancel()
            inFlight.removeValue(forKey: taskID)
            for (key, value) in dedupeIndex where value == taskID {
                dedupeIndex.removeValue(forKey: key)
            }
        } else {
            inFlight[taskID] = entry
        }
    }

    private func dedupeKey(request: AKAdRequest, explicitProviderID: String?) -> String {
        let preference = explicitProviderID ?? request.providerID ?? "default"
        return "\(request.placement.rawValue)|\(request.adType.rawValue)|\(request.context.nonPersonalized ? "np" : "p")|\(request.context.isDebugTest ? "test" : "live")|\(preference)"
    }

    /// Cancels a pending request. Provider cancellation is attempted for every
    /// candidate that supports it.
    public func cancel(requestID: UUID) async {
        let taskIDs = inFlight.filter { $0.value.waiters.contains(requestID) }.map(\.key)
        for taskID in taskIDs {
            guard let entry = inFlight[taskID] else { continue }
            for providerID in entry.providerIDs {
                if let provider = await registry.provider(for: providerID) {
                    await provider.cancel(requestID: requestID)
                }
            }
            removeWaiter(taskID: taskID, requestID: requestID)
        }
    }

    public func cancelAll() async {
        let all = inFlight
        inFlight.removeAll()
        dedupeIndex.removeAll()
        for (_, entry) in all {
            entry.task.cancel()
            for providerID in entry.providerIDs {
                if let provider = await registry.provider(for: providerID) {
                    await provider.clearCache()
                }
            }
        }
    }

    public func inFlightCount() -> Int {
        inFlight.count
    }

    public func lastError(for providerID: String) -> String? {
        lastErrors[providerID]
    }

    private static func performLoad(
        request: AKAdRequest,
        explicitProviderID: String?,
        providerConfiguration: AKAdProviderConfiguration,
        registry: AKAdProviderRegistry,
        fallback: AKAdFallbackManager,
        candidates: [any AKAdProvider]
    ) async throws -> AKAdResponse {
        guard !candidates.isEmpty else {
            throw AKAdError.providerUnavailable(explicitProviderID ?? "no usable provider")
        }
        var lastError: AKAdError = .providerUnavailable(explicitProviderID ?? "no usable provider")

        for provider in candidates {
            try Task.checkCancellation()
            let providerID = provider.identifier
            let now = Date()
            guard await fallback.isAvailable(providerID: providerID, at: now) else {
                lastError = .providerUnavailable("\(provider.displayName) is cooling down")
                continue
            }
            guard provider.capabilities.supportedAdTypes.contains(request.adType) else {
                lastError = .providerDoesNotSupportFormat(provider.displayName, request.adType)
                continue
            }

            var status = await provider.status()
            guard status.isAvailable else {
                lastError = .providerUnavailable(status.availabilityDetail ?? "\(provider.displayName) is unavailable")
                continue
            }

            if !status.initialization.isReady {
                await provider.initialize(configuration: providerConfiguration)
                status = await provider.status()
            }
            guard status.isConfigurationValid else {
                lastError = .configurationInvalid(status.configurationDetail ?? "\(provider.displayName) configuration is invalid")
                await fallback.noteFailure(providerID: providerID, at: now, transient: false)
                continue
            }
            guard status.isAvailable else {
                lastError = .providerUnavailable(status.availabilityDetail ?? "\(provider.displayName) is unavailable")
                continue
            }

            do {
                let response = try await loadWithTimeout(
                    provider: provider,
                    request: request,
                    timeout: providerConfiguration.requestTimeoutSeconds
                )
                await fallback.noteSuccess(providerID: providerID)
                return response
            } catch is CancellationError {
                await provider.cancel(requestID: request.id)
                throw AKAdError.cancelled
            } catch {
                lastError = mapError(error)
                await provider.cancel(requestID: request.id)
                await fallback.noteFailure(providerID: providerID, at: Date(), transient: true)
                if explicitProviderID != nil {
                    // Explicit provider selections do not silently switch.
                    throw lastError
                }
            }
        }
        throw lastError
    }

    private static func loadWithTimeout(
        provider: any AKAdProvider,
        request: AKAdRequest,
        timeout: TimeInterval
    ) async throws -> AKAdResponse {
        let safeTimeout = max(0.05, timeout)
        let gate = AKAdLoadGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AKAdResponse, Error>) in
                Task { await gate.install(continuation) }
                let loadTask = Task {
                    do {
                        let response = try await provider.load(request)
                        await gate.finish(.success(response))
                    } catch {
                        await gate.finish(.failure(Self.mapError(error)))
                    }
                }
                let timeoutTask = Task {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(safeTimeout * 1_000_000_000))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    // Finish with timeout first so a late provider callback
                    // cannot turn it into a cancellation result.
                    await gate.finish(.failure(.timeout))
                    loadTask.cancel()
                    await provider.cancel(requestID: request.id)
                }
                Task {
                    await gate.setTasks([loadTask, timeoutTask])
                }
            }
        } onCancel: {
            Task {
                await gate.finish(.failure(.cancelled))
                await provider.cancel(requestID: request.id)
            }
        }
    }

    private static func mapError(_ error: Error) -> AKAdError {
        if let adError = error as? AKAdError { return adError }
        if error is CancellationError { return .cancelled }
        return .loadFailed(error.localizedDescription)
    }
}

private enum AKAdLoadOutcome: Sendable {
    case success(AKAdResponse)
    case failure(AKAdError)
}

/// Resumes the timeout race exactly once. Provider callbacks may arrive after
/// a timeout or cancellation, so late results are ignored safely.
private actor AKAdLoadGate {
    private var continuation: CheckedContinuation<AKAdResponse, Error>?
    private var outcome: AKAdLoadOutcome?
    private var tasks: [Task<Void, Never>] = []

    func install(_ continuation: CheckedContinuation<AKAdResponse, Error>) {
        if let outcome {
            Self.resume(continuation, with: outcome)
        } else if self.continuation == nil {
            self.continuation = continuation
        } else {
            continuation.resume(throwing: AKAdError.cancelled)
        }
    }

    func setTasks(_ tasks: [Task<Void, Never>]) {
        if outcome != nil {
            tasks.forEach { $0.cancel() }
        } else {
            self.tasks = tasks
        }
    }

    func finish(_ newOutcome: AKAdLoadOutcome) {
        guard outcome == nil else { return }
        outcome = newOutcome
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        if let continuation {
            self.continuation = nil
            Self.resume(continuation, with: newOutcome)
        }
    }

    private static func resume(
        _ continuation: CheckedContinuation<AKAdResponse, Error>,
        with outcome: AKAdLoadOutcome
    ) {
        switch outcome {
        case .success(let response):
            continuation.resume(returning: response)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }
}
