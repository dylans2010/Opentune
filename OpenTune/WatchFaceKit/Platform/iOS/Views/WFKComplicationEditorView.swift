import SwiftUI
import WatchFaceKitCore

/// Stage D: shows every supported complication position for the template and
/// lets the user assign a compatible Listenify complication. Family
/// compatibility is validated before an assignment is accepted.
struct WFKComplicationEditorView: View {
    @ObservedObject var engine: WFKCreationEngine
    @State private var selectedSlot: WFKComplicationSlot?

    private var template: WFKFaceTemplate { engine.template }

    var body: some View {
        List {
            Section {
                Text("Choose a position, then pick a Listenify complication that fits it. Tapping a complication on Apple Watch opens the matching Listenify screen; these are shortcuts, not live controls.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle(
                    "Show Complications",
                    isOn: Binding(
                        get: { engine.draft.style.showsComplications },
                        set: { newValue in engine.updateStyle { $0.showsComplications = newValue } }
                    )
                )
            }

            if template.sortedComplicationSlots.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Complication Positions",
                        systemImage: "square.grid.2x2",
                        description: Text("\(template.displayName) uses colors and clock styling only in Listenify's in-app design.")
                    )
                }
            } else {
                Section {
                    ForEach(template.sortedComplicationSlots) { slot in
                        let assignment = engine.draft.complications.assignment(for: slot)
                        Button {
                            selectedSlot = slot
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: slot.family.symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.tint)
                                    .frame(width: 26)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(slot.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text(slot.family.title + " family")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    if let assignment {
                                        Label(assignment.kind.title, systemImage: assignment.kind.symbol)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("Not Assigned").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(slot.title) complication, \(assignment?.kind.title ?? "not assigned")")
                        .accessibilityHint("Opens compatible Listenify complications")
                    }
                } footer: {
                    Text("Some complications fit only one family. Incompatible choices are hidden for each position.")
                }

                if !engine.draft.complications.isEmpty {
                    Section {
                        Button("Remove All Complications", role: .destructive) {
                            engine.removeAllComplications()
                        }
                    }
                }
            }

            if let notice = engine.notice {
                Section {
                    Text(notice).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .sheet(item: $selectedSlot) { slot in
            NavigationStack {
                slotPicker(slot)
            }
        }
    }

    private func slotPicker(_ slot: WFKComplicationSlot) -> some View {
        let current = engine.draft.complications.assignment(for: slot)
        return List {
            Section(slot.title + " · " + slot.family.title) {
                Button {
                    if engine.assignComplication(nil, for: slot) {
                        selectedSlot = nil
                    }
                } label: {
                    HStack {
                        Label("None", systemImage: "nosign")
                        Spacer()
                        if current == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            ForEach(WFKComplicationCategory.allCases, id: \.self) { category in
                let kinds = WFKComplicationKind.all(in: category).filter {
                    WFKValidationEngine.isCompatible($0, with: slot)
                }
                if !kinds.isEmpty {
                    Section {
                        ForEach(kinds) { kind in
                            Button {
                                if engine.assignComplication(kind, for: slot) {
                                    selectedSlot = nil
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: kind.symbol)
                                        .foregroundStyle(.tint)
                                        .frame(width: 24)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(kind.title).foregroundStyle(.primary)
                                        Text(kind.shortTitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    if current?.kind == kind {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Label(category.title, systemImage: category.symbol)
                    }
                }
            }
        }
        .navigationTitle("Assign Complication")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { selectedSlot = nil }
            }
        }
    }
}
