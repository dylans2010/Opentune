#if DEBUG && canImport(UIKit)
#if os(iOS)
import UIKit
import SwiftUI

/// DEBUG-only UIKit management screen for AdKit. The exact class name
/// `AKShowsAdsOnAppManangeController` is preserved for developer tooling.
/// This file, the debug overrides, the mock provider and the settings entry
/// point are excluded from release builds.
public final class AKShowsAdsOnAppManangeController: UIViewController {
    private let manager = AKAdManager.shared

    /// Optional host dismissal hook used by SwiftUI representable bridges.
    public var onDismissRequest: (@MainActor () -> Void)?

    private enum Section: Hashable {
        case controls
        case frequency
        case frequencyCustom
        case provider
        case statistics
        case testing
        case eligibility
        case configuration
    }

    private enum ToggleID: Hashable {
        case global
        case native
        case banner
        case audio
        case video
        case rewarded
        case sponsored
        case interstitial
    }

    private enum MenuID: Hashable {
        case frequencyPreset
        case provider
    }

    private enum SettingsActionID: Hashable {
        case restoreDefaults
        case resetOverrides
        case exportDiagnostics
        case refreshConfiguration
    }

    private enum CustomField: String, Hashable, CaseIterable {
        case interval
        case songsBetween
        case maxPerSession
        case maxPerHour
        case maxPerDay
        case probability
        case nativeSpacing
        case cooldown

        var title: String {
            switch self {
            case .interval: return "Advertisement Interval"
            case .songsBetween: return "Songs Between Eligible Audio Advertisements"
            case .maxPerSession: return "Maximum Advertisements per Session"
            case .maxPerHour: return "Maximum Advertisements per Hour"
            case .maxPerDay: return "Maximum Advertisements per Day"
            case .probability: return "Advertisement Probability"
            case .nativeSpacing: return "Native Advertisement Spacing"
            case .cooldown: return "Advertisement Cooldown Duration"
            }
        }

        var range: ClosedRange<Double> {
            switch self {
            case .interval: return 30...3600
            case .songsBetween: return 0...50
            case .maxPerSession: return 0...30
            case .maxPerHour: return 0...12
            case .maxPerDay: return 0...60
            case .probability: return 0...0.95
            case .nativeSpacing: return 0...50
            case .cooldown: return 15...3600
            }
        }

        var step: Double {
            switch self {
            case .interval: return 30
            case .songsBetween, .maxPerSession, .maxPerHour, .maxPerDay, .nativeSpacing: return 1
            case .probability: return 0.05
            case .cooldown: return 15
            }
        }

        func format(_ value: Double) -> String {
            // Rules can carry `.greatestFiniteMagnitude` for disabled/unlimited
            // values; clamp before any Int conversion so it cannot trap.
            let safe = min(max(value, range.lowerBound), range.upperBound)
            switch self {
            case .probability:
                return "\(Int((safe * 100).rounded()))%"
            case .interval, .cooldown:
                let seconds = Int(safe.rounded())
                if seconds >= 60 {
                    return "\(seconds) sec (\(seconds / 60)m \(seconds % 60)s)"
                }
                return "\(seconds) sec"
            default:
                return "\(Int(safe.rounded()))"
            }
        }

        func value(in rules: AKAdFrequencyRules) -> Double {
            switch self {
            case .interval: return rules.minimumIntervalSeconds
            case .songsBetween: return Double(rules.minimumSongsBetweenAudioAds)
            case .maxPerSession: return Double(rules.maximumAdsPerSession)
            case .maxPerHour: return Double(rules.maximumAdsPerHour)
            case .maxPerDay: return Double(rules.maximumAdsPerDay)
            case .probability: return rules.probability
            case .nativeSpacing: return Double(rules.nativeAdSpacing)
            case .cooldown: return rules.cooldownSeconds
            }
        }

        func applying(_ rawValue: Double, to rules: AKAdFrequencyRules) -> AKAdFrequencyRules {
            let clampedValue = min(max(rawValue, range.lowerBound), range.upperBound)
            let snapped = (clampedValue / step).rounded() * step
            let value = min(max(snapped, range.lowerBound), range.upperBound)
            var copy = rules
            copy.isEnabled = true
            switch self {
            case .interval: copy.minimumIntervalSeconds = value
            case .songsBetween: copy.minimumSongsBetweenAudioAds = Int(value.rounded())
            case .maxPerSession: copy.maximumAdsPerSession = Int(value.rounded())
            case .maxPerHour: copy.maximumAdsPerHour = Int(value.rounded())
            case .maxPerDay: copy.maximumAdsPerDay = Int(value.rounded())
            case .probability: copy.probability = value
            case .nativeSpacing: copy.nativeAdSpacing = Int(value.rounded())
            case .cooldown: copy.cooldownSeconds = value
            }
            return copy
        }
    }

    private enum Item: Hashable {
        case toggle(ToggleID)
        case menu(MenuID)
        case frequencySlider
        case customSlider(CustomField)
        case info(String)
        case testAction(AKAdTestAction)
        case simulationControl
        case settingsAction(SettingsActionID)
    }

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var latestSnapshot: AKAdManagementSnapshot?
    private var infoLookup: [String: (title: String, value: String)] = [:]
    private var refreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var sliderDebounceTask: Task<Void, Never>?
    private var frequencyDraft: Int?
    private var customDraftRules: AKAdFrequencyRules?

    private var isDrafting: Bool {
        frequencyDraft != nil || customDraftRules != nil
    }

    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = "Advertisement Management"
        navigationItem.title = "Advertisement Management"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(doneTapped)
        )
        configureCollectionView()
        configureDataSource()
        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.reload(animated: false)
        }
    }

    @objc private func doneTapped() {
        closeController()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startLiveStatisticsTimer()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopLiveStatisticsTimer()
        refreshTask?.cancel()
    }

    private func closeController() {
        if let onDismissRequest {
            onDismissRequest()
            return
        }
        if presentingViewController != nil || navigationController?.presentingViewController != nil {
            dismiss(animated: true)
        } else {
            navigationController?.popViewController(animated: true)
        }
    }

    // MARK: - Collection view setup

    private func configureCollectionView() {
        var listConfiguration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        listConfiguration.headerMode = .supplementary
        listConfiguration.footerMode = .supplementary
        listConfiguration.showsSeparators = true
        let layout = UICollectionViewCompositionalLayout.list(using: listConfiguration)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        collectionView.register(AKSwitchListCell.self, forCellWithReuseIdentifier: "switchCell")
        collectionView.register(AKMenuListCell.self, forCellWithReuseIdentifier: "menuCell")
        collectionView.register(AKSliderListCell.self, forCellWithReuseIdentifier: "sliderCell")
        collectionView.register(AKSegmentedListCell.self, forCellWithReuseIdentifier: "segmentedCell")
        collectionView.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "valueCell")
        collectionView.register(
            UICollectionViewListCell.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: "headerCell"
        )
        collectionView.register(
            UICollectionViewListCell.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: "footerCell"
        )
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            MainActor.assumeIsolated {
                self?.cell(for: collectionView, indexPath: indexPath, item: item)
            }
        }

        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let sections = self.dataSource.snapshot().sectionIdentifiers
                guard indexPath.section < sections.count else { return nil }
                let section = sections[indexPath.section]
                if kind == UICollectionView.elementKindSectionHeader {
                    let cell = collectionView.dequeueReusableSupplementaryView(
                        ofKind: kind,
                        withReuseIdentifier: "headerCell",
                        for: indexPath
                    ) as! UICollectionViewListCell
                    var content = UIListContentConfiguration.groupedHeader()
                    content.text = self.title(for: section)
                    cell.contentConfiguration = content
                    cell.accessibilityTraits = .header
                    return cell
                }
                guard kind == UICollectionView.elementKindSectionFooter,
                      let footerText = self.footer(for: section), !footerText.isEmpty else { return nil }
                let cell = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: "footerCell",
                    for: indexPath
                ) as! UICollectionViewListCell
                var content = UIListContentConfiguration.groupedFooter()
                content.text = footerText
                cell.contentConfiguration = content
                return cell
            }
        }
    }

    // MARK: - Snapshot and sections

    private func sectionTitle(_ section: Section) -> String {
        switch section {
        case .controls: return "A — Advertisement Controls"
        case .frequency: return "B — Advertisement Frequency"
        case .frequencyCustom: return "Custom Frequency Rules"
        case .provider: return "C — Advertisement Provider"
        case .statistics: return "D — Advertisement Statistics"
        case .testing: return "E — Advertisement Testing"
        case .eligibility: return "F — Eligibility & Privacy"
        case .configuration: return "G — Configuration Management"
        }
    }

    private func title(for section: Section) -> String {
        sectionTitle(section)
    }

    private func footer(for section: Section) -> String? {
        switch section {
        case .controls:
            return "Changes propagate immediately. Disabling advertisements cancels pending requests, clears scheduled opportunities, safely removes visible advertisements and restores playback if an audio advertisement is playing."
        case .frequency:
            return "The 0–100% slider represents advertisement aggressiveness, not a guaranteed share of displayed advertisements. Safety ceilings always apply to presets and custom rules."
        case .frequencyCustom:
            return "Custom values are clamped by AdKit safety limits. Provider restrictions, consent requirements, licensing rules and the kill switch still apply."
        case .provider:
            return "Provider switching applies without restarting Listenify. Google Mobile Ads is supported on iOS only; other platforms fall back gracefully. SDK initialization is lazy for Automatic selection."
        case .statistics:
            return "Statistics are computed from actual AdKit events. Unavailable values are shown as Unavailable rather than fabricated."
        case .testing:
            return "Developer actions use only the mock provider or officially designated test identifiers. They never request production advertisement units."
        case .eligibility:
            return "Debug overrides never bypass music licensing restrictions, privacy requirements, consent requirements or provider policies. The remote emergency kill switch takes precedence over every setting."
        case .configuration:
            return "Debug settings persist in the dedicated namespace \(AKAdDebugConfigurationStore.suiteName) and are excluded from release builds."
        }
    }

    private func sections(for snapshot: AKAdManagementSnapshot) -> [Section] {
        var result: [Section] = [.controls, .frequency]
        if snapshot.isCustomFrequency {
            result.append(.frequencyCustom)
        }
        result.append(contentsOf: [.provider, .statistics, .testing, .eligibility, .configuration])
        return result
    }

    private func items(for section: Section, snapshot: AKAdManagementSnapshot) -> [Item] {
        switch section {
        case .controls:
            return [
                .toggle(.global),
                .toggle(.native),
                .toggle(.banner),
                .toggle(.audio),
                .toggle(.video),
                .toggle(.rewarded),
                .toggle(.sponsored),
                .toggle(.interstitial),
            ]
        case .frequency:
            var result: [Item] = [.menu(.frequencyPreset), .frequencySlider]
            result.append(contentsOf: infoDescriptors(for: .frequency, snapshot: snapshot).map { Item.info($0.id) })
            return result
        case .frequencyCustom:
            return CustomField.allCases.map { Item.customSlider($0) }
        case .provider:
            return [.menu(.provider)] + infoDescriptors(for: .provider, snapshot: snapshot).map { Item.info($0.id) }
        case .statistics:
            return infoDescriptors(for: .statistics, snapshot: snapshot).map { Item.info($0.id) }
        case .testing:
            return [.simulationControl] + AKAdTestAction.allCases.map { Item.testAction($0) }
        case .eligibility:
            return infoDescriptors(for: .eligibility, snapshot: snapshot).map { Item.info($0.id) }
        case .configuration:
            return [
                .settingsAction(.restoreDefaults),
                .settingsAction(.resetOverrides),
                .settingsAction(.exportDiagnostics),
                .settingsAction(.refreshConfiguration),
            ]
        }
    }

    private func apply(snapshot: AKAdManagementSnapshot, animated: Bool) {
        latestSnapshot = snapshot
        var lookup: [String: (title: String, value: String)] = [:]
        for section in [Section.frequency, .provider, .statistics, .eligibility] {
            for descriptor in infoDescriptors(for: section, snapshot: snapshot) {
                lookup[descriptor.id] = (descriptor.title, descriptor.value)
            }
        }
        infoLookup = lookup

        var diff = NSDiffableDataSourceSnapshot<Section, Item>()
        let sections = sections(for: snapshot)
        diff.appendSections(sections)
        for section in sections {
            diff.appendItems(items(for: section, snapshot: snapshot), toSection: section)
        }

        let existing = dataSource.snapshot()
        let sameStructure = existing.sectionIdentifiers == diff.sectionIdentifiers
            && existing.itemIdentifiers == diff.itemIdentifiers
        if sameStructure {
            let reconfigure = diff.itemIdentifiers.filter { item in
                if isDrafting {
                    switch item {
                    case .frequencySlider, .customSlider:
                        return false
                    default:
                        return true
                    }
                }
                return true
            }
            if !reconfigure.isEmpty {
                diff.reconfigureItems(reconfigure)
            }
        }
        dataSource.apply(diff, animatingDifferences: animated && !sameStructure)
    }

    private func reload(animated: Bool = false) async {
        let snapshot = await manager.managementSnapshot()
        guard isViewLoaded else { return }
        apply(snapshot: snapshot, animated: animated)
    }

    // MARK: - Live statistics timer (UI only; not ad scheduling)

    private func startLiveStatisticsTimer() {
        stopLiveStatisticsTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isViewLoaded, self.view.window != nil else { return }
                await self.reload(animated: false)
            }
        }
        refreshTimer = timer
    }

    private func stopLiveStatisticsTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - Info rows

    private func infoDescriptors(for section: Section, snapshot: AKAdManagementSnapshot) -> [(id: String, title: String, value: String)] {
        switch section {
        case .frequency:
            let rules = snapshot.effectiveRules
            return [
                ("freq.interval", "Minimum Time Between Advertisements", Self.formatDuration(rules.minimumIntervalSeconds)),
                ("freq.songs", "Minimum Songs Between Audio Advertisements", "\(rules.minimumSongsBetweenAudioAds)"),
                ("freq.session", "Maximum Advertisements per Session", "\(rules.maximumAdsPerSession)"),
                ("freq.hour", "Maximum Advertisements per Hour", "\(rules.maximumAdsPerHour)"),
                ("freq.day", "Maximum Advertisements per Day", "\(rules.maximumAdsPerDay)"),
                ("freq.nativeSpacing", "Native Advertisement Spacing", "\(rules.nativeAdSpacing)"),
                ("freq.sponsoredFrequency", "Sponsored Content Frequency", "\(rules.sponsoredContentFrequency)"),
                ("freq.probability", "Advertisement Probability", snapshot.frequencyPreset == .disabled ? "Unavailable — frequency disabled" : "\(Int((rules.probability * 100).rounded()))%"),
                ("freq.grace", "Application Launch Grace Period", Self.formatDuration(rules.launchGracePeriodSeconds)),
                ("freq.cooldown", "Advertisement Cooldown", Self.formatDuration(rules.cooldownSeconds)),
                ("freq.consecutive", "Consecutive Advertisement Limit", rules.consecutiveAdLimit == 0 ? "None (no back-to-back ads)" : "\(rules.consecutiveAdLimit)"),
                ("freq.effective", "Effective Advertisement Frequency", "\(snapshot.frequencyPreset.displayName) — \(snapshot.frequencyIntensity)% aggressiveness"),
            ]
        case .provider:
            let active = snapshot.activeProvider
            let formats = active?.supportedAdTypes.sorted { $0.rawValue < $1.rawValue }.map(\.displayName).joined(separator: ", ") ?? "None"
            let sdkAvailability: String
            if let active {
                sdkAvailability = active.isAvailable
                    ? "Available" + (active.availabilityDetail.map { " — \($0)" } ?? "")
                    : "Unavailable" + (active.availabilityDetail.map { " — \($0)" } ?? "")
            } else {
                sdkAvailability = "Unavailable"
            }
            let validity: String
            if let active {
                validity = (active.isConfigurationValid ? "Valid" : "Invalid") + (active.configurationDetail.map { " — \($0)" } ?? "")
            } else {
                validity = "Unavailable — no active provider"
            }
            let testStatus: String
            if let active {
                testStatus = active.isTestMode ? "Test advertisements (official test identifiers / mock only)" : "Production identifiers"
            } else {
                testStatus = "Unavailable"
            }
            let providerList = snapshot.providerStatuses.isEmpty
                ? "None"
                : snapshot.providerStatuses.map { status in
                    "\(status.displayName): \(status.isAvailable ? status.initialization.displayName : "Unavailable")"
                }.joined(separator: "\n")
            let activeName: String
            if let active {
                activeName = snapshot.providerPreference == .automatic
                    ? "\(active.displayName) (Automatic)"
                    : active.displayName
            } else {
                activeName = "Unavailable (\(snapshot.providerPreference.displayName))"
            }
            return [
                ("provider.active", "Active Provider", activeName),
                ("provider.init", "Provider Initialization Status", active?.initialization.displayName ?? "Unavailable"),
                ("provider.sdk", "SDK Availability", sdkAvailability),
                ("provider.test", "Test Advertisement Status", testStatus),
                ("provider.config", "Configuration Validity", validity),
                ("provider.formats", "Supported Advertisement Formats", formats.isEmpty ? "None" : formats),
                ("provider.error", "Last Provider Error", active?.lastError ?? manager.lastErrorDescription ?? "None"),
                ("provider.list", "Registered Providers", providerList),
            ]
        case .statistics:
            let stats = snapshot.statistics
            let session = snapshot.session
            let placement = stats.lastPlacement ?? session.lastPlacement
            return [
                ("stat.requested", "Advertisements Requested", "\(stats.adsRequested)"),
                ("stat.loaded", "Advertisements Loaded", "\(stats.adsLoaded)"),
                ("stat.displayed", "Advertisements Displayed", "\(stats.adsDisplayed)"),
                ("stat.completed", "Advertisements Completed", "\(stats.adsCompleted)"),
                ("stat.clicked", "Advertisements Clicked", "\(stats.adsClicked)"),
                ("stat.skipped", "Advertisements Skipped", "\(stats.adsSkipped)"),
                ("stat.blocked", "Advertisements Blocked", "\(stats.adsBlocked)"),
                ("stat.failures", "Advertisement Loading Failures", "\(stats.loadingFailures)"),
                ("stat.fillRate", "Advertisement Fill Rate", stats.fillRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "Unavailable"),
                ("stat.avgLoad", "Average Advertisement Loading Duration", stats.averageLoadDuration.map { String(format: "%.0f ms", $0 * 1000) } ?? "Unavailable"),
                ("stat.sinceLast", "Time Since Last Advertisement", Self.formatRelative(stats.timeSinceLastAd) ?? "Unavailable"),
                ("stat.untilNext", "Time Until Next Eligible Advertisement", Self.formatRelative(snapshot.timeUntilNextEligibleAd) ?? "Unavailable"),
                ("stat.songsSinceAudio", "Songs Played Since Last Audio Advertisement", "\(session.songsPlayedSinceLastAudioAd)"),
                ("stat.sessionCount", "Current Session Advertisement Count", "\(session.adsDisplayed)"),
                ("stat.frequency", "Effective Advertisement Frequency", "\(snapshot.frequencyPreset.displayName) — \(snapshot.frequencyIntensity)% aggressiveness"),
                ("stat.placement", "Current Advertisement Placement", placement?.displayName ?? "None"),
            ]
        case .eligibility:
            let context = snapshot.eligibilityContext
            let decision = snapshot.eligibilityDecision
            let flags = snapshot.remoteFlags
            let flagLines = [
                ("isEnabled", flags["com.Listenify.AdKit.isEnabled"] ?? false),
                ("native", flags["com.Listenify.AdKit.nativeAds.isEnabled"] ?? false),
                ("banner", flags["com.Listenify.AdKit.bannerAds.isEnabled"] ?? false),
                ("audio", flags["com.Listenify.AdKit.audioAds.isEnabled"] ?? false),
                ("video", flags["com.Listenify.AdKit.videoAds.isEnabled"] ?? false),
                ("rewarded", flags["com.Listenify.AdKit.rewardedAds.isEnabled"] ?? false),
                ("sponsored", flags["com.Listenify.AdKit.sponsoredContent.isEnabled"] ?? false),
                ("interstitial", flags["com.Listenify.AdKit.interstitialAds.isEnabled"] ?? false),
                ("killSwitch", flags["com.Listenify.AdKit.emergencyKillSwitch.isEnabled"] ?? false),
            ].map { "\($0.0): \($0.1 ? "On" : "Off")" }.joined(separator: " · ")
            let flagSummary = """
            Global: \((flags["com.Listenify.AdKit.isEnabled"] ?? false) ? "On" : "Off") (remote plist)
            \(flagLines)
            Frequency flag: \(snapshot.remoteFrequency) · Provider flag: \(snapshot.remoteProvider)
            """
            let decisionText: String
            if decision.isEligible {
                decisionText = "Eligible"
            } else {
                let detail = decision.detail ?? decision.reason?.displayName ?? "Not eligible"
                decisionText = "Blocked — \(detail)"
            }
            let monetization = "\(context.contentSource.isMonetizable ? "Eligible" : "Ineligible") — \(context.contentSource.displayName)"
            let appleMusicStatus = (context.isAppleMusicActive || context.contentSource.isAppleMusicProtected)
                ? "Protected — Apple Music can never be monetized with advertisements"
                : "Not active"
            return [
                ("elig.subscription", "Current Subscription Eligibility", context.subscriptionStatus.displayName),
                ("elig.playback", "Current Playback Provider", context.contentSource.displayName),
                ("elig.monetization", "Current Content Monetization Eligibility", monetization),
                ("elig.appleMusic", "Apple Music Protection", appleMusicStatus),
                ("elig.tracking", "Tracking Authorization Status", context.trackingStatus.displayName),
                ("elig.consent", "Consent Status", context.consentStatus.displayName),
                ("elig.decision", "Advertisement Eligibility Status", decisionText),
                ("elig.suppression", "Current Advertisement Suppression Reason", snapshot.suppressionReason?.displayName ?? "None"),
                ("elig.killSwitch", "Emergency Kill Switch", snapshot.killSwitchActive ? "Active — all advertising stopped" : "Inactive"),
                ("elig.flags", "Remote Feature Flag Status", flagSummary),
                ("elig.overrides", "Debug Override Status", snapshot.debugOverridesActive ? "Active — namespace \(AKAdDebugConfigurationStore.suiteName)" : "None"),
                ("elig.privacy", "Privacy Summary", snapshot.privacySummary),
                ("elig.playbackModes", "Excluded Playback Modes", context.isExcludedPlaybackModeActive ? "Active\(context.excludedPlaybackModeName.map { ": \($0)" } ?? "") — audio ads blocked" : "None active (DJ, Sing, radio and Apple Music are always excluded)"),
            ]
        default:
            return []
        }
    }

    // MARK: - Cells

    private func cell(for collectionView: UICollectionView, indexPath: IndexPath, item: Item) -> UICollectionViewCell? {
        guard let snapshot = latestSnapshot else { return nil }
        switch item {
        case .toggle(let id):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "switchCell", for: indexPath) as! AKSwitchListCell
            configureToggleCell(cell, id: id, snapshot: snapshot)
            return cell
        case .menu(let id):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "menuCell", for: indexPath) as! AKMenuListCell
            configureMenuCell(cell, id: id, snapshot: snapshot)
            return cell
        case .frequencySlider:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "sliderCell", for: indexPath) as! AKSliderListCell
            let value = Double(frequencyDraft ?? snapshot.frequencyIntensity)
            cell.configure(
                title: "Advertisement Frequency Aggressiveness",
                valueText: "\(Int(value.rounded()))%",
                sliderValue: Float(value),
                minimum: 0,
                maximum: 100,
                isEnabled: !snapshot.killSwitchActive,
                format: { "\(Int($0.rounded()))%" },
                onValueChange: { [weak self] newValue in
                    guard let self else { return }
                    let intensity = min(max(Int(newValue.rounded()), 0), 100)
                    self.frequencyDraft = intensity
                    self.scheduleFrequencyCommit(intensity)
                }
            )
            return cell
        case .customSlider(let field):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "sliderCell", for: indexPath) as! AKSliderListCell
            let rules = customDraftRules ?? snapshot.customRules
            let value = field.value(in: rules)
            cell.configure(
                title: field.title,
                valueText: field.format(value),
                sliderValue: Float(min(max(value, field.range.lowerBound), field.range.upperBound)),
                minimum: Float(field.range.lowerBound),
                maximum: Float(field.range.upperBound),
                isEnabled: !snapshot.killSwitchActive,
                format: { field.format($0) },
                onValueChange: { [weak self] newValue in
                    guard let self else { return }
                    let base = self.customDraftRules ?? snapshot.customRules
                    let updated = field.applying(newValue, to: base)
                    self.customDraftRules = updated
                    self.scheduleCustomCommit(updated)
                }
            )
            return cell
        case .info(let id):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "valueCell", for: indexPath) as! UICollectionViewListCell
            let descriptor = infoLookup[id] ?? (title: id, value: "Unavailable")
            var content = UIListContentConfiguration.subtitleCell()
            content.text = descriptor.title
            content.secondaryText = descriptor.value
            content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .label
            content.secondaryTextProperties.font = UIFont.preferredFont(forTextStyle: .footnote)
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 0
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            cell.contentConfiguration = content
            cell.accessories = []
            return cell
        case .testAction(let action):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "valueCell", for: indexPath) as! UICollectionViewListCell
            var content = UIListContentConfiguration.cell()
            content.text = action.title
            content.image = UIImage(systemName: action.systemImage)
            content.imageProperties.tintColor = .tintColor
            content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
            return cell
        case .simulationControl:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "segmentedCell", for: indexPath) as! AKSegmentedListCell
            let selectedIndex: Int
            switch snapshot.mockSimulation {
            case .none: selectedIndex = 0
            case .loadingFailure: selectedIndex = 1
            case .providerUnavailable: selectedIndex = 2
            case .networkFailure: selectedIndex = 3
            case .timeout: selectedIndex = 4
            }
            cell.configure(
                title: "Simulated Failure (next mock request)",
                selectedIndex: selectedIndex,
                isEnabled: true
            ) { [weak self] index in
                let simulation: AKMockAdSimulation
                switch index {
                case 1: simulation = .loadingFailure
                case 2: simulation = .providerUnavailable
                case 3: simulation = .networkFailure
                case 4: simulation = .timeout
                default: simulation = .none
                }
                guard let self else { return }
                self.refreshTask?.cancel()
                self.refreshTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.manager.debugSetMockSimulation(simulation)
                    await self.reload(animated: false)
                }
            }
            return cell
        case .settingsAction(let id):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "valueCell", for: indexPath) as! UICollectionViewListCell
            var content = UIListContentConfiguration.cell()
            content.text = Self.title(for: id)
            content.textProperties.font = UIFont.preferredFont(forTextStyle: .body)
            if id == .resetOverrides {
                content.textProperties.color = .systemRed
            }
            switch id {
            case .restoreDefaults: content.image = UIImage(systemName: "arrow.counterclockwise")
            case .resetOverrides: content.image = UIImage(systemName: "arrow.uturn.backward.circle")
            case .exportDiagnostics: content.image = UIImage(systemName: "square.and.arrow.up")
            case .refreshConfiguration: content.image = UIImage(systemName: "arrow.clockwise")
            }
            content.imageProperties.tintColor = id == .resetOverrides ? .systemRed : .tintColor
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
            return cell
        }
    }

    private func configureToggleCell(_ cell: AKSwitchListCell, id: ToggleID, snapshot: AKAdManagementSnapshot) {
        let title: String
        let subtitle: String?
        let isOn: Bool
        switch id {
        case .global:
            title = "Enable Advertisements"
            subtitle = "Master switch. Advertising stays disabled until configuration, consent, licensing eligibility and provider readiness are verified."
            isOn = snapshot.isEnabled
        case .native:
            title = "Enable Native Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.native] ?? false
        case .banner:
            title = "Enable Banner Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.banner] ?? false
        case .audio:
            title = "Enable Audio Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.audio] ?? false
        case .video:
            title = "Enable Video Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.video] ?? false
        case .rewarded:
            title = "Enable Rewarded Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.rewarded] ?? false
        case .sponsored:
            title = "Enable Sponsored Content"
            subtitle = nil
            isOn = snapshot.adTypeStates[.sponsoredPlaylist] ?? false
        case .interstitial:
            title = "Enable Interstitial Advertisements"
            subtitle = nil
            isOn = snapshot.adTypeStates[.interstitial] ?? false
        }
        cell.configure(
            title: title,
            subtitle: subtitle,
            isOn: isOn,
            isEnabled: !snapshot.killSwitchActive,
            onChange: { [weak self] value in
                guard let self else { return }
                self.refreshTask?.cancel()
                self.refreshTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch id {
                    case .global:
                        await self.manager.debugSetEnabled(value)
                    case .native:
                        await self.manager.debugSetAdType(.native, enabled: value)
                    case .banner:
                        await self.manager.debugSetAdType(.banner, enabled: value)
                    case .audio:
                        await self.manager.debugSetAdType(.audio, enabled: value)
                    case .video:
                        await self.manager.debugSetAdType(.video, enabled: value)
                    case .rewarded:
                        await self.manager.debugSetAdType(.rewarded, enabled: value)
                    case .sponsored:
                        await self.manager.debugSetAdType(.sponsoredPlaylist, enabled: value)
                        await self.manager.debugSetAdType(.sponsoredRecommendation, enabled: value)
                    case .interstitial:
                        await self.manager.debugSetAdType(.interstitial, enabled: value)
                    }
                    await self.reload(animated: false)
                }
            }
        )
    }

    private func configureMenuCell(_ cell: AKMenuListCell, id: MenuID, snapshot: AKAdManagementSnapshot) {
        switch id {
        case .frequencyPreset:
            let actions = AKAdFrequencyPreset.allCases.map { preset in
                UIAction(
                    title: preset.displayName,
                    state: preset == snapshot.frequencyPreset ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    self.refreshTask?.cancel()
                    self.refreshTask = Task { @MainActor [weak self] in
                        guard let self else { return }
                        await self.manager.debugSetFrequencyPreset(preset)
                        self.frequencyDraft = nil
                        self.customDraftRules = nil
                        await self.reload(animated: false)
                    }
                }
            }
            let menu = UIMenu(title: "Advertisement Frequency", options: .singleSelection, children: actions)
            cell.configure(
                title: "Frequency Preset",
                value: snapshot.frequencyPreset.displayName,
                menu: menu,
                isEnabled: !snapshot.killSwitchActive
            )
        case .provider:
            let preferences: [AKAdProviderPreference] = [.automatic, .googleAdMob, .listenifyAds, .custom, .mock, .none]
            let actions = preferences.map { preference in
                UIAction(
                    title: preference.displayName,
                    state: preference == snapshot.providerPreference ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    self.refreshTask?.cancel()
                    self.refreshTask = Task { @MainActor [weak self] in
                        guard let self else { return }
                        await self.manager.debugSetProviderPreference(preference)
                        await self.reload(animated: false)
                    }
                }
            }
            let menu = UIMenu(title: "Advertisement Provider", options: .singleSelection, children: actions)
            cell.configure(
                title: "Provider",
                value: snapshot.providerPreference.displayName,
                menu: menu,
                isEnabled: !snapshot.killSwitchActive
            )
        }
    }

    // MARK: - Slider commits

    private func scheduleFrequencyCommit(_ value: Int) {
        sliderDebounceTask?.cancel()
        sliderDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 180_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            await self.manager.debugSetFrequencyIntensity(value)
            if self.frequencyDraft == value {
                self.frequencyDraft = nil
            }
            await self.reload(animated: false)
        }
    }

    private func scheduleCustomCommit(_ rules: AKAdFrequencyRules) {
        sliderDebounceTask?.cancel()
        sliderDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 220_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            await self.manager.debugSetCustomRules(rules)
            self.customDraftRules = nil
            await self.reload(animated: false)
        }
    }

    // MARK: - Actions and selection

    private static func title(for id: SettingsActionID) -> String {
        switch id {
        case .restoreDefaults: return "Restore Default Configuration"
        case .resetOverrides: return "Reset All Debug Overrides"
        case .exportDiagnostics: return "Export Advertisement Diagnostics"
        case .refreshConfiguration: return "Refresh Advertisement Configuration"
        }
    }

    private func performTestAction(_ action: AKAdTestAction) async {
        let outcome = await manager.debugRunTestAction(action)
        await reload(animated: false)
        switch action {
        case .requestTestNative, .requestTestBanner, .simulateSponsoredPlaylist:
            if outcome.success, let response = outcome.response {
                presentPreview(response: response)
            } else if !outcome.success {
                presentAlert(title: action.title, message: outcome.message)
            }
        case .requestTestRewarded, .requestTestInterstitial:
            if !outcome.didPresentFullScreen {
                presentAlert(title: outcome.success ? action.title : "Action Failed", message: outcome.message)
            }
        case .playMockAudio:
            presentAlert(title: outcome.success ? "Mock Audio Advertisement" : "Audio Advertisement Failed", message: outcome.message)
        default:
            presentAlert(title: outcome.success ? action.title : "Action Failed", message: outcome.message)
        }
    }

    private func performSettingsAction(_ id: SettingsActionID) async {
        switch id {
        case .restoreDefaults:
            await manager.debugRestoreDefaultConfiguration()
            frequencyDraft = nil
            customDraftRules = nil
            await reload(animated: false)
            presentAlert(title: "Default Configuration Restored", message: "Advertisement switches, frequency and provider were restored to shipped defaults. Licensing, privacy and kill switch rules still apply.")
        case .resetOverrides:
            await manager.debugResetAllOverrides()
            frequencyDraft = nil
            customDraftRules = nil
            await reload(animated: false)
            presentAlert(title: "Debug Overrides Reset", message: "All debug overrides were cleared. Remote feature flags now apply unchanged.")
        case .exportDiagnostics:
            do {
                let text = try await manager.exportDiagnostics()
                presentShareSheet(text: text)
            } catch {
                presentAlert(title: "Export Failed", message: error.localizedDescription)
            }
        case .refreshConfiguration:
            await manager.debugRefreshConfiguration()
            frequencyDraft = nil
            customDraftRules = nil
            await reload(animated: false)
            presentAlert(title: "Configuration Refreshed", message: "Remote feature flags and persisted debug settings were re-applied. Provider and consent states were refreshed.")
        }
    }

    private func presentPreview(response: AKAdResponse) {
        guard presentedViewController == nil else { return }
        let host = UIHostingController(rootView: AKAdPreviewSheet(response: response))
        host.modalPresentationStyle = .pageSheet
        #if os(iOS)
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        #endif
        present(host, animated: true)
    }

    private func presentAlert(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func presentShareSheet(text: String) {
        guard presentedViewController == nil else { return }
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        #if os(iOS)
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = CGRect(
            x: view.bounds.midX,
            y: view.bounds.midY,
            width: 1,
            height: 1
        )
        #endif
        present(activity, animated: true)
    }

    // MARK: - Formatters

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "Unavailable" }
        // Disabled rules use `.greatestFiniteMagnitude`; report that as
        // unlimited instead of trapping while converting to Int.
        guard seconds < 1_000_000_000 else { return "Unlimited" }
        let total = Int(max(0, seconds).rounded())
        if total < 60 { return "\(total) seconds" }
        if total < 3600 {
            return "\(total / 60)m \(total % 60)s (\(total) seconds)"
        }
        return "\(total / 3600)h \((total % 3600) / 60)m"
    }

    private static func formatRelative(_ interval: TimeInterval?) -> String? {
        guard let interval, interval.isFinite else { return nil }
        guard interval < 1_000_000_000 else { return nil }
        let total = Int(max(0, interval).rounded())
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \((total % 3600) / 60)m"
    }
}

// MARK: - Selection

extension AKShowsAdsOnAppManangeController: UICollectionViewDelegate {
    public func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        let snapshot = dataSource.snapshot()
        guard indexPath.section < snapshot.sectionIdentifiers.count,
              indexPath.item < snapshot.itemIdentifiers(inSection: snapshot.sectionIdentifiers[indexPath.section]).count else {
            return false
        }
        let item = snapshot.itemIdentifiers(inSection: snapshot.sectionIdentifiers[indexPath.section])[indexPath.item]
        switch item {
        case .testAction, .settingsAction:
            return true
        default:
            return false
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let snapshot = dataSource.snapshot()
        guard indexPath.section < snapshot.sectionIdentifiers.count else { return }
        let items = snapshot.itemIdentifiers(inSection: snapshot.sectionIdentifiers[indexPath.section])
        guard indexPath.item < items.count else { return }
        let item = items[indexPath.item]
        switch item {
        case .testAction(let action):
            refreshTask?.cancel()
            refreshTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performTestAction(action)
            }
        case .settingsAction(let id):
            refreshTask?.cancel()
            refreshTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performSettingsAction(id)
            }
        default:
            break
        }
    }
}

// MARK: - Cells

private final class AKSwitchListCell: UICollectionViewListCell {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggle = UISwitch()
    private var onChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        subtitleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        let row = UIStackView(arrangedSubviews: [textStack, toggle])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
        ])
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.addTarget(self, action: #selector(toggled), for: .valueChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        subtitle: String?,
        isOn: Bool,
        isEnabled: Bool,
        onChange: @escaping (Bool) -> Void
    ) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
        toggle.setOn(isOn, animated: false)
        toggle.isEnabled = isEnabled
        toggle.accessibilityLabel = title
        toggle.accessibilityValue = isOn ? "On" : "Off"
        self.onChange = onChange
    }

    @objc private func toggled() {
        toggle.accessibilityValue = toggle.isOn ? "On" : "Off"
        onChange?(toggle.isOn)
    }
}

private final class AKMenuListCell: UICollectionViewListCell {
    private let titleLabel = UILabel()
    private let button = UIButton(type: .system)
    private var menu: UIMenu?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 0)
        button.configuration = configuration
        button.showsMenuAsPrimaryAction = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [titleLabel, button])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, value: String, menu: UIMenu, isEnabled: Bool) {
        titleLabel.text = title
        var configuration = button.configuration ?? UIButton.Configuration.plain()
        configuration.title = value
        button.configuration = configuration
        button.menu = menu
        button.isEnabled = isEnabled
        button.accessibilityLabel = "\(title): \(value)"
        button.accessibilityHint = "Double tap to choose a value"
        self.menu = menu
    }
}

private final class AKSliderListCell: UICollectionViewListCell {
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let slider = UISlider()
    private var onValueChange: ((Double) -> Void)?
    private var formatter: ((Double) -> String)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        titleLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .semibold)
        valueLabel.textColor = .secondaryLabel
        valueLabel.textAlignment = .right
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
        header.axis = .horizontal
        header.alignment = .firstBaseline
        header.spacing = 8
        let stack = UIStackView(arrangedSubviews: [header, slider])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
        ])
        slider.isContinuous = true
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        valueText: String,
        sliderValue: Float,
        minimum: Float,
        maximum: Float,
        isEnabled: Bool,
        format: @escaping (Double) -> String,
        onValueChange: @escaping (Double) -> Void
    ) {
        titleLabel.text = title
        valueLabel.text = valueText
        slider.minimumValue = minimum
        slider.maximumValue = maximum
        slider.value = min(max(sliderValue, minimum), maximum)
        slider.isEnabled = isEnabled
        slider.accessibilityLabel = title
        slider.accessibilityValue = valueText
        self.formatter = format
        self.onValueChange = onValueChange
    }

    @objc private func sliderChanged() {
        let value = Double(slider.value)
        let text = formatter?(value) ?? String(format: "%.0f", value)
        valueLabel.text = text
        slider.accessibilityValue = text
        onValueChange?(value)
    }
}

private final class AKSegmentedListCell: UICollectionViewListCell {
    private let titleLabel = UILabel()
    private let segmented = UISegmentedControl(items: ["None", "Loading", "Unavailable", "Network", "Timeout"])
    private var onChange: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        titleLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [titleLabel, segmented])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
        ])
        segmented.addTarget(self, action: #selector(changed), for: .valueChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, selectedIndex: Int, isEnabled: Bool, onChange: @escaping (Int) -> Void) {
        titleLabel.text = title
        segmented.selectedSegmentIndex = selectedIndex
        segmented.isEnabled = isEnabled
        segmented.accessibilityLabel = title
        self.onChange = onChange
    }

    @objc private func changed() {
        onChange?(segmented.selectedSegmentIndex)
    }
}

// MARK: - SwiftUI previews for test actions

private struct AKAdPreviewSheet: View {
    let response: AKAdResponse
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch response.adType {
                    case .banner:
                        AKBannerAdView(response: response)
                    case .sponsoredPlaylist, .sponsoredRecommendation:
                        AKSponsoredPlaylistView(response: response)
                    default:
                        AKNativeAdView(response: response)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(response.creative.disclosure.accessibilityLabel) · \(response.creative.advertiserName)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("Test advertisement rendered from the mock provider. Disabling advertisements removes this surface.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("Test Advertisement")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
#endif
#endif
