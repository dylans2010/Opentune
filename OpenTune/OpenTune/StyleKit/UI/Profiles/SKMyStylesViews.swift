import SwiftUI

// MARK: - My Styles (profile management)

struct SKMyStylesView: View {
    private var manager: SKStyleManager { .shared }

    @State private var searchText = ""
    @State private var showArchived = false
    @State private var showCreate = false
    @State private var newName = ""
    @State private var baseOnActive = true
    @State private var showMerge = false
    @State private var mergeSelection: Set<String> = []

    private var profiles: [SKStyleProfile] {
        SKProfileManager.shared.profiles(matching: searchText, includeArchived: showArchived)
    }

    var body: some View {
        List {
            Section {
                ForEach(profiles) { profile in
                    profileRow(profile)
                }
            }

            Section {
                Toggle("Show Archived", isOn: $showArchived)
                    .tint(AppTheme.accent)
                Button {
                    showMerge = true
                } label: {
                    Label("Merge Styles…", systemImage: "arrow.triangle.merge")
                }
                Button {
                    SKProfileManager.shared.restoreBuiltIns()
                } label: {
                    Label("Restore Built-in Styles", systemImage: "arrow.uturn.backward.circle")
                }
            }
        }
        .navigationTitle("My Styles")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search styles")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    baseOnActive = true
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                Form {
                    TextField("Style name", text: $newName)
                    Toggle("Start From Active Style", isOn: $baseOnActive)
                }
                .navigationTitle("New Style")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showCreate = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create") {
                            let base = baseOnActive ? manager.document.activeProfileID : nil
                            let profile = SKProfileManager.shared.createProfile(
                                named: newName.isEmpty ? "My Style" : newName,
                                basedOn: base
                            )
                            manager.applyProfile(id: profile.id)
                            showCreate = false
                        }
                    }
                }
            }
            .presentationDetents([.height(260)])
        }
        .sheet(isPresented: $showMerge) {
            SKMergeStylesSheet(selection: $mergeSelection)
        }
    }

    private func profileRow(_ profile: SKStyleProfile) -> some View {
        NavigationLink(value: SKDestination.styleEditor(profileID: profile.id)) {
            HStack(spacing: AppSpacing.sm) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SKColorParser.color(from: profile.theme.tokens.accentHex ?? "#FF5A65"))
                    .frame(width: 34, height: 34)
                    .overlay {
                        Image(systemName: profile.isBuiltIn ? "seal" : "music.note")
                            .font(.caption)
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(profile.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.primaryText)
                        if profile.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.accent)
                        }
                        if profile.isArchived {
                            Text("Archived")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(AppTheme.secondaryBackground))
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    Text(profile.isBuiltIn ? "Built-in" : (profile.author.isEmpty ? "Custom" : "By \(profile.author)"))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                if profile.id == manager.document.activeProfileID {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                manager.applyProfile(id: profile.id)
            } label: {
                Label("Apply", systemImage: "checkmark.circle")
            }
            .tint(AppTheme.accent)
        }
        .swipeActions(edge: .trailing) {
            Button {
                manager.setArchived(!profile.isArchived, profileID: profile.id)
            } label: {
                Label(profile.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox")
            }
            .tint(.orange)
        }
        .accessibilityIdentifier("stylekit-mystyle-\(profile.id)")
    }
}

// MARK: - Merge sheet

private struct SKMergeStylesSheet: View {
    private var manager: SKStyleManager { .shared }
    @Binding var selection: Set<String>
    @State private var name = ""
    @State private var categories: Set<SKStyleCategory> = Set(SKStyleCategory.allCases)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Combine") {
                    ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                        Toggle(profile.name, isOn: Binding(
                            get: { selection.contains(profile.id) },
                            set: { on in
                                if on { selection.insert(profile.id) } else { selection.remove(profile.id) }
                            }
                        ))
                    }
                }
                .tint(AppTheme.accent)

                Section("Categories to Merge (later picks override)") {
                    ForEach(SKStyleCategory.allCases) { category in
                        Toggle(category.displayName, isOn: Binding(
                            get: { categories.contains(category) },
                            set: { on in
                                if on { categories.insert(category) } else { categories.remove(category) }
                            }
                        ))
                    }
                }
                .tint(AppTheme.accent)

                Section {
                    TextField("Merged style name", text: $name)
                }
            }
            .navigationTitle("Merge Styles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Merge") {
                        let ordered = manager.profiles.map(\.id).filter { selection.contains($0) }
                        if let merged = SKProfileManager.shared.mergeProfiles(
                            ordered,
                            named: name.isEmpty ? "Merged Style" : name,
                            categories: Array(categories)
                        ) {
                            manager.applyProfile(id: merged.id)
                        }
                        dismiss()
                    }
                    .disabled(selection.count < 2)
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Style editor (single profile)

struct SKStyleEditorView: View {
    let profileID: String
    private var manager: SKStyleManager { .shared }

    @State private var showDeleteConfirm = false
    @State private var compareTarget: String?

    var body: some View {
        Group {
            if let profile = manager.profile(id: profileID) {
                editor(profile)
            } else {
                ContentUnavailableView("Style Not Found", systemImage: "questionmark.square")
            }
        }
    }

    @ViewBuilder
    private func editor(_ profile: SKStyleProfile) -> some View {
        List {
            Section {
                SKLyricsPreviewCard(style: profile.lyrics, artworkColor: manager.artworkColor)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }

            Section("Identity") {
                TextField("Name", text: Binding(
                    get: { profile.name },
                    set: { manager.renameProfile(id: profile.id, to: $0) }
                ))
                TextField("Author", text: Binding(
                    get: { profile.author },
                    set: { v in manager.editProfile(id: profile.id) { $0.author = v } }
                ))
                TextField("Description", text: Binding(
                    get: { profile.styleDescription },
                    set: { v in manager.editProfile(id: profile.id) { $0.styleDescription = v } }
                ), axis: .vertical)
                .lineLimit(2...4)
                Toggle("Favorite", isOn: Binding(
                    get: { profile.isFavorite },
                    set: { manager.setFavorite($0, profileID: profile.id) }
                ))
                .tint(AppTheme.accent)
            }

            Section("Actions") {
                Button {
                    manager.applyProfile(id: profile.id)
                } label: {
                    Label(profile.id == manager.document.activeProfileID ? "Active Style" : "Apply This Style",
                          systemImage: profile.id == manager.document.activeProfileID ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .disabled(profile.id == manager.document.activeProfileID)

                Button {
                    _ = manager.duplicateProfile(id: profile.id)
                } label: {
                    Label("Duplicate", systemImage: "doc.on.doc")
                }

                NavigationLink(value: SKDestination.lyricsEditor(profileID: profile.id)) {
                    Label("Edit Lyrics Style", systemImage: "text.quote")
                }

                Menu {
                    ForEach(manager.profiles.filter { $0.id != profile.id && !$0.isArchived }) { other in
                        Button(other.name) { compareTarget = other.id }
                    }
                } label: {
                    Label("Compare With…", systemImage: "rectangle.split.2x1")
                }
                .disabled(manager.profiles.filter { $0.id != profile.id }.isEmpty)

                if let target = compareTarget, let other = manager.profile(id: target) {
                    let diffs = SKProfileManager.shared.compare(profile, other)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("vs \(other.name)")
                            .font(.caption.weight(.semibold))
                        if diffs.isEmpty {
                            Text("Identical")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        } else {
                            Text("Differs in: \(diffs.map(\.displayName).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }

                Button {
                    manager.setArchived(!profile.isArchived, profileID: profile.id)
                } label: {
                    Label(profile.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
            }

            Section {
                if let record = manager.document.inheritances[profile.id] {
                    LabeledContent("Base style", value: manager.profile(id: record.baseProfileID)?.name ?? record.baseProfileID)
                    ForEach(SKStyleCategory.allCases) { category in
                        Toggle(category.displayName, isOn: Binding(
                            get: { record.inheritedCategories.contains(category) },
                            set: { on in
                                if !on, let flattened = manager.flattenedProfile(id: profile.id) {
                                    manager.editProfile(id: profile.id) { p in
                                        p.setCategory(category, from: flattened)
                                    }
                                }
                                var categories = record.inheritedCategories
                                if on {
                                    if !categories.contains(category) { categories.append(category) }
                                } else {
                                    categories.removeAll { $0 == category }
                                }
                                manager.setInheritance(
                                    profileID: profile.id,
                                    baseProfileID: record.baseProfileID,
                                    categories: categories
                                )
                            }
                        ))
                        .tint(AppTheme.accent)
                    }
                    Button("Stop Inheriting") {
                        manager.clearInheritance(profileID: profile.id)
                    }
                } else {
                    Menu {
                        ForEach(manager.profiles.filter { $0.id != profile.id && !$0.isArchived }) { other in
                            Button(other.name) {
                                manager.setInheritance(
                                    profileID: profile.id,
                                    baseProfileID: other.id,
                                    categories: SKStyleCategory.allCases
                                )
                            }
                        }
                    } label: {
                        Label("Inherit From a Style\u{2026}", systemImage: "square.stack.3d.down.right")
                    }
                }
            } header: {
                Text("Inheritance")
            } footer: {
                Text("Inherited categories use the base style's values. Turn one off to keep this style's own value.")
            }

            Section("Per-Category Restore") {
                Menu {
                    ForEach(SKStyleCategory.allCases) { category in
                        Button("Reset \(category.displayName)") {
                            if profile.id == manager.document.activeProfileID
                                || manager.document.categoryOverrides.sources[category] == profile.id {
                                manager.resetCategory(category)
                            } else {
                                manager.editProfile(id: profile.id) { p in
                                    let fresh = SKStyleProfile(name: p.name)
                                    p.setCategory(category, from: fresh)
                                }
                            }
                        }
                    }
                } label: {
                    Label("Reset a Category", systemImage: "arrow.counterclockwise")
                }
            }

            if !profile.isBuiltIn {
                Section {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Delete Style", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this style?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { manager.deleteProfile(id: profile.id) }
            Button("Cancel", role: .cancel) {}
        }
    }
}
