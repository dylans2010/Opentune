import SwiftUI

struct STNDiscoverView: View {
    @Binding var expressing: Bool
    @EnvironmentObject private var library: Library
    private let coordinator = STNCoordinator.shared

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Menu {
                    ForEach(STNStrategy.allCases) { mode in
                        Button {
                            coordinator.find(mode, store: library.intelligenceStore)
                        } label: {
                            if mode == coordinator.strategy && coordinator.expression == nil {
                                Label(mode.title, systemImage: "checkmark")
                            } else { Text(mode.title) }
                        }
                    }
                } label: {
                    HStack {
                        Text(coordinator.strategy.title).lineLimit(2)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }
                Spacer(minLength: 4)
                Button { expressing = true } label: {
                    Label("Express Yourself", systemImage: "text.bubble")
                }.buttonStyle(.glass)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            if let session = coordinator.expression {
                Button { expressing = true } label: {
                    Label(session.request, systemImage: "quote.opening")
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            if coordinator.searching { ProgressView() }
            if coordinator.noMatch && !expressing {
                Text("No matching moments yet").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct STNExpressionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var text = ""
    @State private var refine = STNCoordinator.shared.expression != nil
    private let coordinator = STNCoordinator.shared
    @FocusState private var focused: Bool

    private func submit(_ request: String) {
        focused = false
        coordinator.find(.mix, store: library.intelligenceStore, request: request, refine: refine) { dismiss() }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let previous = coordinator.expression {
                    Section {
                        Text(previous.request).foregroundStyle(.secondary)
                        Toggle("Refine this request", isOn: $refine)
                    }
                }
                Section {
                    TextField("What do you want to say?", text: $text, axis: .vertical)
                        .focused($focused).lineLimit(3...6)
                        .onChange(of: text) { text = String(text.prefix(400)) }
                    Button { submit(text) } label: {
                        Label("Find a Note", systemImage: "magnifyingglass")
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || coordinator.searching)
                } footer: {
                    Text("Requests stay on this device. Feedback and saves keep a copy with the Note.")
                }
                if coordinator.searching { ProgressView() }
                if coordinator.noMatch { Text("No matching moments yet") }
                Section {
                    if refine {
                        Button("Make it more subtle") { submit("Make it more subtle") }
                        Button("Same meaning, different artist") { submit("Same meaning, different artist") }
                        Button("Something with more energy") { submit("Something with more energy") }
                        Button("Find something in Spanish") { submit("Find something in Spanish") }
                    } else {
                        Button("Something romantic but subtle") { submit("Something romantic but subtle") }
                        Button("Something mysterious") { submit("Something mysterious") }
                        Button("Something that feels like a late-night drive") { submit("Something that feels like a late-night drive") }
                    }
                }
            }
            .navigationTitle("Express Yourself")
            .toolbar { Button("Close") { coordinator.cancelSearch(); dismiss() } }
            .onDisappear { coordinator.cancelSearch() }
            .onAppear { coordinator.noMatch = false }
        }
    }
}
