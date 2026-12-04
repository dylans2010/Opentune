import SwiftUI
import UIKit

/// Upcoming concerts for an artist, ordered by proximity to the listener's
/// location when one is available, or by date/location otherwise. Dates come
/// from the concert service; nothing is generated when the list is empty.
struct ConcertsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var location = ConcertLocationStore.shared

    let artistName: String
    let artistId: String?

    @State private var concerts: [Concert] = []
    @State private var phase: Phase = .loading
    @State private var sort: ConcertSort = .nearby
    @State private var showsLocationPrompt = false
    @State private var showsCityEntry = false
    @State private var cityDraft = ""
    @State private var didAskForLocation = false
    @State private var hasLoadedOnce = false
    @State private var showsAlert = false
    @State private var alertItem: ConcertAlert?

    private enum Phase: Equatable {
        case loading
        case loaded
        case empty
        case failed(String)
    }

    private struct ConcertAlert: Identifiable {
        let id = UUID()
        var title: String
        var message: String
        var opensSettings = false
    }

    private var sortedConcerts: [Concert] {
        let origin = location.coordinate
        switch sort {
        case .date:
            return concerts.sorted { $0.startDate < $1.startDate }
        case .location:
            return concerts.sorted { lhs, rhs in
                let left = lhs.venue.displayName
                let right = rhs.venue.displayName
                return left == right ? lhs.startDate < rhs.startDate : left.localizedStandardCompare(right) == .orderedAscending
            }
        case .nearby:
            return concerts.sorted { lhs, rhs in
                let left = lhs.distance(from: origin)
                let right = rhs.distance(from: origin)
                switch (left, right) {
                case let (left?, right?):
                    return left == right ? lhs.startDate < rhs.startDate : left < right
                case (.some, nil):
                    return true
                case (nil, .some):
                    return false
                default:
                    return lhs.startDate < rhs.startDate
                }
            }
        }
    }

    var body: some View {
        List {
            locationSection

            switch phase {
            case .loading:
                Section {
                    HStack(spacing: AppSpacing.sm) {
                        ProgressView()
                        Text("Loading concerts…")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(.vertical, AppSpacing.sm)
                }
            case .failed(let message):
                Section {
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Text(message)
                            .foregroundStyle(AppTheme.primaryText)
                        Button("Try Again") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, AppSpacing.xs)
                }
            case .empty:
                Section {
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Text("\(artistName) has no announced concert dates right now.")
                            .foregroundStyle(AppTheme.primaryText)
                        Button("Check Again") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, AppSpacing.xs)
                } footer: {
                    Text("Concert dates come from the artist's published tour listings.")
                }
            case .loaded:
                if sortedConcerts.isEmpty {
                    Section {
                        Text("\(artistName) has no announced concert dates right now.")
                            .foregroundStyle(AppTheme.subtle)
                    }
                } else {
                    Section {
                        ForEach(sortedConcerts) { concert in
                            concertRow(concert)
                        }
                    } header: {
                        Text(sort == .nearby && location.hasLocation ? "Near You" : sort.title)
                    } footer: {
                        Text(sortFooter)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Concerts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                sortMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        location.requestAuthorization()
                    } label: {
                        Label("Use My Location", systemImage: "location")
                    }
                    Button {
                        cityDraft = ""
                        showsCityEntry = true
                    } label: {
                        Label("Enter a City", systemImage: "mappin.and.ellipse")
                    }
                    if location.hasLocation {
                        Divider()
                        Button(role: .destructive) {
                            location.clearLocation()
                        } label: {
                            Label("Clear Location", systemImage: "location.slash")
                        }
                    }
                } label: {
                    Image(systemName: "location.circle")
                }
                .accessibilityLabel("Concert location")
            }
        }
        .refreshable { await load() }
        .task {
            guard !hasLoadedOnce else { return }
            hasLoadedOnce = true
            await load()
            askForLocationIfNeeded()
        }
        .confirmationDialog("Find Concerts Near You", isPresented: $showsLocationPrompt, titleVisibility: .visible) {
            Button("Use My Location") {
                location.requestAuthorization()
            }
            Button("Enter a City") {
                cityDraft = ""
                showsCityEntry = true
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("OpenTune can show the closest upcoming concerts first. Your location stays on this device.")
        }
        .sheet(isPresented: $showsCityEntry) {
            CityEntrySheet(city: $cityDraft) { city in
                Task {
                    let worked = await location.setManualLocation(city)
                    if !worked {
                        alertItem = ConcertAlert(
                            title: String(localized: "Location Not Found"),
                            message: location.lastError ?? String(localized: "OpenTune couldn't find that place.")
                        )
                        showsAlert = true
                    } else {
                        sort = .nearby
                    }
                }
            }
        }
        .alert(alertItem?.title ?? "", isPresented: $showsAlert, presenting: alertItem) { alert in
            if alert.opensSettings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { alert in
            Text(alert.message)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var locationSection: some View {
        Section {
            if location.hasLocation {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.placeDescription ?? String(localized: "Your Location"))
                            .foregroundStyle(AppTheme.primaryText)
                        if location.isResolving {
                            Text("Updating…")
                                .font(.caption)
                                .foregroundStyle(AppTheme.tertiaryText)
                        }
                    }
                } icon: {
                    Image(systemName: "location.fill")
                        .foregroundStyle(AppTheme.textAccent)
                }
            } else if location.denied {
                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Text("Location is off, so concerts are listed by date. You can allow location or enter a city.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                    HStack(spacing: AppSpacing.sm) {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(.bordered)
                        Button("Enter a City") {
                            cityDraft = ""
                            showsCityEntry = true
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.subheadline)
                }
            } else {
                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Text("Share your location to see the closest concerts first, or enter a city.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            location.requestAuthorization()
                        } label: {
                            Label("Use My Location", systemImage: "location")
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            cityDraft = ""
                            showsCityEntry = true
                        } label: {
                            Label("Enter a City", systemImage: "mappin.and.ellipse")
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.subheadline)
                }
            }
        } footer: {
            if location.hasLocation, sort != .nearby {
                Text("Switch to Nearby to order concerts by distance from this location.")
            } else if let error = location.lastError, !error.isEmpty {
                Text(error)
            }
        }
    }

    private var sortFooter: String {
        if location.hasLocation {
            return String(localized: "Times are shown in venue local time. Distances are straight-line estimates.")
        }
        return String(localized: "Times are shown in venue local time. Set a location to see distances.")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort Concerts", selection: $sort) {
                ForEach(ConcertSort.allCases) { option in
                    Label(option.title, systemImage: sortIcon(option)).tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort concerts")
        .accessibilityValue(sort.title)
    }

    private func sortIcon(_ option: ConcertSort) -> String {
        switch option {
        case .nearby: return "location"
        case .date: return "calendar"
        case .location: return "mappin.and.ellipse"
        }
    }

    // MARK: Rows

    private func concertRow(_ concert: Concert) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            dateBadge(concert.startDate)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(concert.venue.name?.isEmpty == false ? concert.venue.name! : concert.artistName)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                if !concert.venue.displayName.isEmpty {
                    Text(concert.venue.displayName)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(2)
                }
                HStack(spacing: AppSpacing.xxs) {
                    Text(concert.startDateText)
                    if let time = concert.startTimeText {
                        Text("·")
                        Text(time)
                    }
                    if let distance = concert.distance(from: location.coordinate) {
                        Text("·")
                        Text(ConcertFormatting.distance(distance))
                            .foregroundStyle(AppTheme.textAccent)
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.tertiaryText)
                .lineLimit(1)
                if concert.lineup.count > 1 {
                    Text(concert.lineup.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(AppTheme.tertiaryText)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button {
                    addToCalendar(concert)
                } label: {
                    Label("Add to Calendar", systemImage: "calendar.badge.plus")
                }
                Section("Open in Maps") {
                    Button {
                        openMaps(concert, provider: .apple)
                    } label: {
                        Label("Apple Maps", systemImage: "map")
                    }
                    Button {
                        openMaps(concert, provider: .google)
                    } label: {
                        Label("Google Maps", systemImage: "globe")
                    }
                }
                if let ticketURL = concert.ticketURL {
                    Link(destination: ticketURL) {
                        Label("Tickets", systemImage: "ticket")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Concert options for \(concert.venue.name ?? concert.artistName)")
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    private func dateBadge(_ date: Date) -> some View {
        VStack(spacing: 1) {
            Text(Self.monthFormatter.string(from: date).uppercased())
                .font(.caption2.weight(.bold))
            Text(Self.dayFormatter.string(from: date))
                .font(.title3.weight(.semibold))
        }
        .foregroundStyle(AppTheme.textAccent)
        .frame(width: 46, height: 48)
        .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
    }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter
    }()

    // MARK: Actions

    private func askForLocationIfNeeded() {
        guard !didAskForLocation, !location.hasLocation, !location.denied else { return }
        didAskForLocation = true
        showsLocationPrompt = true
    }

    private func addToCalendar(_ concert: Concert) {
        Task {
            do {
                try await ConcertCalendar.add(concert)
                alertItem = ConcertAlert(
                    title: String(localized: "Added to Calendar"),
                    message: String(localized: "\(concert.artistName) at \(concert.venue.name ?? "the venue") on \(concert.startDateText).")
                )
                showsAlert = true
            } catch let error as ConcertCalendarError {
                if error == .accessDenied {
                    alertItem = ConcertAlert(
                        title: String(localized: "Calendar Access Needed"),
                        message: error.userMessage,
                        opensSettings: true
                    )
                } else {
                    alertItem = ConcertAlert(title: String(localized: "Couldn't Add Concert"), message: error.userMessage)
                }
                showsAlert = true
            } catch {
                alertItem = ConcertAlert(
                    title: String(localized: "Couldn't Add Concert"),
                    message: String(localized: "OpenTune couldn't add the concert to your calendar.")
                )
                showsAlert = true
            }
        }
    }

    private enum MapProvider {
        case apple, google
    }

    private func openMaps(_ concert: Concert, provider: MapProvider) {
        guard let url = mapsURL(for: concert, provider: provider) else { return }
        openURL(url)
    }

    private func mapsURL(for concert: Concert, provider: MapProvider) -> URL? {
        let place = concert.venue.fullAddress.isEmpty
            ? (concert.venue.name ?? concert.artistName)
            : concert.venue.fullAddress
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let query = place.addingPercentEncoding(withAllowedCharacters: allowed) ?? place
        switch provider {
        case .apple:
            if let coordinate = concert.venue.coordinate {
                return URL(string: "https://maps.apple.com/?ll=\(coordinate.latitude),\(coordinate.longitude)&q=\(query)")
            }
            return URL(string: "https://maps.apple.com/?q=\(query)")
        case .google:
            if let coordinate = concert.venue.coordinate {
                return URL(string: "https://www.google.com/maps/search/?api=1&query=\(coordinate.latitude),\(coordinate.longitude)")
            }
            return URL(string: "https://www.google.com/maps/search/?api=1&query=\(query)")
        }
    }

    // MARK: Loading

    private func load() async {
        phase = .loading
        do {
            let result = try await MusicBrainzConcertProvider.shared.upcomingConcerts(for: artistName)
            concerts = result
            phase = result.isEmpty ? .empty : .loaded
        } catch is CancellationError {
            hasLoadedOnce = false
            phase = .loading
        } catch let error as ConcertError {
            concerts = []
            phase = .failed(error.userMessage)
        } catch {
            concerts = []
            phase = .failed(String(localized: "OpenTune couldn't load concerts right now. Try again in a moment."))
        }
    }
}
/// Small sheet for typing a city when location permission isn't available.
private struct CityEntrySheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var city: String
    let onSubmit: (String) -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("City or address", text: $city)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit(submit)
                } footer: {
                    Text("OpenTune uses this city to sort concerts by distance. It stays on this device.")
                }
            }
            .navigationTitle("Enter a City")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set", action: submit)
                        .disabled(city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { isFocused = true }
        }
        .presentationDetents([.height(240)])
        .presentationDragIndicator(.visible)
    }

    private func submit() {
        let value = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        onSubmit(value)
        dismiss()
    }
}
