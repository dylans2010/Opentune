import SwiftUI

struct STNFeedbackView: View {
    let pick: STNRecommendation
    let vote: STNVote
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var reasons = Set<STNReason>()
    @State private var generalize = false
    @State private var text = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    STNTrackRow(song: pick.song, color: pick.color, detail: pick.segment.range + " · " + pick.color.hex)
                    TextField("What would you prefer? (optional)", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: text) { text = String(text.prefix(500)) }
                }
                if let expression = pick.expression {
                    Section {
                        Toggle("Apply to all Notes", isOn: $generalize)
                    } footer: { Text(expression.request) }
                }
                Section("What would you change?") {
                    ForEach(STNReason.allCases, id: \.self) { reason in
                        Button {
                            if !reasons.insert(reason).inserted { reasons.remove(reason) }
                        } label: {
                            HStack {
                                Text(reason.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: reasons.contains(reason) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(reasons.contains(reason) ? pick.color.tint : Color.secondary.opacity(0.4))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(reasons.contains(reason) ? .isSelected : [])
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Note feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    let response = STNFeedback(vote: vote, reasons: reasons, text: text)
                    var target = pick
                    if generalize { target.expression = nil }
                    STNCoordinator.shared.submit(response, for: target, store: library.intelligenceStore)
                    dismiss()
                } label: {
                    Text("Submit Feedback")
                        .font(.headline)
                        .foregroundStyle(pick.color.ink)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.glassProminent)
                .tint(pick.color.tint)
                .disabled(vote == .general && reasons.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .padding()
            }
        }
    }
}
