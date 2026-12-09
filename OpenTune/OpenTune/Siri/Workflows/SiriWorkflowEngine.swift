import Foundation

struct SiriWorkflowStep {
    let id: String
    let required: Bool
    let action: @MainActor (SiriManager) async throws -> String
    let rollback: (@MainActor (SiriManager) async throws -> Void)?

    init(
        _ id: String,
        required: Bool = true,
        action: @escaping @MainActor (SiriManager) async throws -> String,
        rollback: (@MainActor (SiriManager) async throws -> Void)? = nil
    ) {
        self.id = id
        self.required = required
        self.action = action
        self.rollback = rollback
    }
}

struct SiriWorkflowStepReport: Sendable {
    let id: String
    let detail: String
    let optionalFailure: Bool
}

@MainActor
extension SiriManager {
    /// Executes a small, ordered workflow. Required steps stop the workflow and run available
    /// rollback in reverse order; optional steps are reported as partial failures and execution continues.
    /// Cancellation is checked before every step and deadline enforcement bounds the whole workflow.
    @discardableResult
    func executeWorkflow(
        _ identifier: String,
        steps: [SiriWorkflowStep],
        timeoutSeconds: Int = 90
    ) async throws -> [SiriWorkflowStepReport] {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(max(timeoutSeconds, 1)))
        var reports: [SiriWorkflowStepReport] = []
        var rollbackActions: [(@MainActor (SiriManager) async throws -> Void)] = []

        for step in steps {
            try Task.checkCancellation()
            guard clock.now < deadline else { throw SiriError.workflowTimedOut(identifier) }
            do {
                let detail = try await step.action(self)
                reports.append(SiriWorkflowStepReport(id: step.id, detail: detail, optionalFailure: false))
                if let rollback = step.rollback { rollbackActions.append(rollback) }
            } catch {
                guard !step.required else {
                    for rollback in rollbackActions.reversed() {
                        try? await rollback(self)
                    }
                    throw error
                }
                reports.append(SiriWorkflowStepReport(id: step.id, detail: error.localizedDescription, optionalFailure: true))
            }
        }
        return reports
    }
}
