import Foundation
import UIKit

enum FeedbackCategory: String, CaseIterable, Identifiable, Sendable {
    case bugReport = "bug"
    case featureRequest = "enhancement"
    case audioPlayback = "audio"
    case uiUX = "ui"
    case general = "general"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bugReport: return "Bug Report"
        case .featureRequest: return "Feature Request"
        case .audioPlayback: return "Audio & Playback"
        case .uiUX: return "UI & Design"
        case .general: return "General"
        }
    }

    var systemImage: String {
        switch self {
        case .bugReport: return "ladybug"
        case .featureRequest: return "lightbulb"
        case .audioPlayback: return "waveform"
        case .uiUX: return "paintbrush"
        case .general: return "bubble.left"
        }
    }

    var gitHubLabel: String? {
        switch self {
        case .bugReport: return "bug"
        case .featureRequest: return "enhancement"
        case .audioPlayback: return "audio"
        case .uiUX: return "ui"
        case .general: return nil
        }
    }
}

struct FeedbackSubmission: Sendable {
    let category: FeedbackCategory
    let title: String
    let description: String
    let includeDiagnostics: Bool
}

enum FeedbackService {
    static let issuesBaseURL = "https://github.com/\(GitHubReleaseService.repositoryOwner)/\(GitHubReleaseService.repositoryName)/issues/new"

    @MainActor
    static func diagnosticLines() -> [(label: String, value: String)] {
        let version = AppVersionInfo.current
        let device = UIDevice.current
        return [
            ("App Version", version.displayString),
            ("iOS Version", "\(device.systemName) \(device.systemVersion)"),
            ("Device Model", hardwareModelIdentifier()),
            ("Locale", Locale.current.identifier)
        ]
    }

    @MainActor
    static func formattedBody(for submission: FeedbackSubmission) -> String {
        var sections: [String] = []
        sections.append("### Category\n\(submission.category.title)")

        let trimmedDescription = submission.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDescription.isEmpty {
            sections.append("### Description\n\(trimmedDescription)")
        }

        if submission.includeDiagnostics {
            let diagnostics = diagnosticLines()
                .map { "- **\($0.label):** \($0.value)" }
                .joined(separator: "\n")
            sections.append("### Environment\n\(diagnostics)")
        }

        return sections.joined(separator: "\n\n")
    }

    @MainActor
    static func formattedPlainTextReport(for submission: FeedbackSubmission) -> String {
        let trimmedTitle = submission.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = []
        if !trimmedTitle.isEmpty {
            lines.append("Title: [\(submission.category.title)] \(trimmedTitle)")
        } else {
            lines.append("Category: \(submission.category.title)")
        }
        lines.append("")
        lines.append(formattedBody(for: submission))
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func gitHubIssueURL(for submission: FeedbackSubmission) -> URL? {
        guard var components = URLComponents(string: issuesBaseURL) else {
            return nil
        }

        let trimmedTitle = submission.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let issueTitle = trimmedTitle.isEmpty
            ? "[\(submission.category.title)] Feedback"
            : "[\(submission.category.title)] \(trimmedTitle)"

        var queryItems = [
            URLQueryItem(name: "title", value: issueTitle),
            URLQueryItem(name: "body", value: formattedBody(for: submission))
        ]
        if let label = submission.category.gitHubLabel {
            queryItems.append(URLQueryItem(name: "labels", value: label))
        }
        components.queryItems = queryItems
        return components.url
    }

    @MainActor
    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { partial, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            partial.append(Character(UnicodeScalar(UInt8(value))))
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }
}
