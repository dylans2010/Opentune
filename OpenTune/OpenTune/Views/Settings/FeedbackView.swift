import SwiftUI
import UIKit

struct FeedbackView: View {
    private let crashRecord: AppCrashRecord?

    @State private var category: FeedbackCategory = .bugReport
    @State private var title: String
    @State private var descriptionText: String
    @State private var includeDiagnostics = true
    @State private var copiedConfirmation = false

    init(crashRecord: AppCrashRecord? = nil) {
        self.crashRecord = crashRecord
        _title = State(initialValue: crashRecord?.feedbackTitle ?? "")
        _descriptionText = State(initialValue: crashRecord?.feedbackDescription ?? "")
    }

    @Environment(\.openURL) private var openURL

    private var submission: FeedbackSubmission {
        FeedbackSubmission(
            category: category,
            title: title,
            description: descriptionText,
            includeDiagnostics: includeDiagnostics
        )
    }

    private var canSubmit: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Section("Category") {
                Picker("Type", selection: $category) {
                    ForEach(FeedbackCategory.allCases) { item in
                        Label(item.title, systemImage: item.systemImage)
                            .tag(item)
                    }
                }
            }

            Section("Details") {
                TextField("Short summary", text: $title)
                    .textInputAutocapitalization(.sentences)

                ZStack(alignment: .topLeading) {
                    if descriptionText.isEmpty {
                        Text("Describe what happened, steps to reproduce, or what you'd like to see…")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $descriptionText)
                        .frame(minHeight: 140)
                }
            }

            Section {
                Toggle("Include device & app info", isOn: $includeDiagnostics)

                if includeDiagnostics {
                    ForEach(FeedbackService.diagnosticLines(), id: \.label) { item in
                        LabeledContent(item.label) {
                            Text(item.value)
                                .foregroundStyle(AppTheme.subtle)
                                .monospacedDigit()
                        }
                        .font(.footnote)
                    }
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("No personal data, library contents, or listening history is included.")
            }

            if let crashRecord {
                Section {
                    LabeledContent("Crash", value: crashRecord.summary)
                    LabeledContent("When") {
                        Text(crashRecord.date.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if let logFileURL = AppCrashController.shared.logFileURL(for: crashRecord) {
                        ShareLink(item: logFileURL) {
                            Label("Share Crash Log (.ips)", systemImage: "doc.text")
                        }
                    }
                } header: {
                    Text("App Failure")
                } footer: {
                    Text("GitHub can't attach files from a pre-filled issue link. Submit the issue, then attach the shared .ips crash log to it.")
                }
            }

            Section {
                Button {
                    if let url = FeedbackService.gitHubIssueURL(for: submission) {
                        openURL(url)
                    }
                } label: {
                    Label("Submit on GitHub", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .disabled(!canSubmit)

                ShareLink(item: FeedbackService.formattedPlainTextReport(for: submission)) {
                    Label("Share Feedback Report", systemImage: "square.and.arrow.up")
                }
                .disabled(!canSubmit)

                Button {
                    UIPasteboard.general.string = FeedbackService.formattedPlainTextReport(for: submission)
                    copiedConfirmation = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedConfirmation = false
                    }
                } label: {
                    Label(
                        copiedConfirmation ? "Copied to Clipboard" : "Copy Feedback",
                        systemImage: copiedConfirmation ? "checkmark" : "doc.on.doc"
                    )
                }
                .disabled(!canSubmit)
            } footer: {
                Text("Submitting on GitHub opens a pre-filled issue in your browser.")
            }
        }
        .navigationTitle("Send Feedback")
        .navigationBarTitleDisplayMode(.inline)
    }
}
