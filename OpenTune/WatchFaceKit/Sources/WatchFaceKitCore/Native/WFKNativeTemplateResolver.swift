import Foundation

public enum WFKNativeTemplateResolutionStatus: String, Codable, Hashable, Sendable {
    case ready
    case downloadRequired
    case missingResource
    case integrityFailure
    case incompatible
    case revoked
    case unsupported

    public var title: String {
        switch self {
        case .ready: return "Template Ready"
        case .downloadRequired: return "Template Download Needed"
        case .missingResource: return "Template File Missing"
        case .integrityFailure: return "Template Needs Repair"
        case .incompatible: return "Not Compatible With This Apple Watch"
        case .revoked: return "Template Withdrawn"
        case .unsupported: return "No Native Template"
        }
    }

    public var isInstallable: Bool { self == .ready }
}

/// Evaluation of one candidate template for a preset on one Apple Watch.
public struct WFKNativeTemplateCandidateEvaluation: Codable, Hashable, Sendable, Identifiable {
    public enum Availability: String, Codable, Hashable, Sendable {
        case ready
        case downloadRequired
        case missingResource
        case missingChecksum
        case integrityFailure
        case invalidResource
        case incompatible
        case deprecated
        case revoked

        public var title: String {
            switch self {
            case .ready: return "Ready"
            case .downloadRequired: return "Download Required"
            case .missingResource: return "File Missing"
            case .missingChecksum: return "Checksum Missing"
            case .integrityFailure: return "Integrity Failed"
            case .invalidResource: return "Invalid Resource"
            case .incompatible: return "Incompatible"
            case .deprecated: return "Deprecated"
            case .revoked: return "Revoked"
            }
        }

        public var isLocallyValidated: Bool {
            self == .ready || self == .deprecated
        }

        public var isValidatedResource: Bool { self == .ready }
    }

    public var id: String
    public var descriptor: WFKNativeTemplateDescriptor
    public var source: WFKNativeTemplateSource
    public var availability: Availability
    public var validationStatus: WFKNativeTemplateValidationStatus
    public var issues: [WFKCompatibilityIssue]

    public init(
        id: String,
        descriptor: WFKNativeTemplateDescriptor,
        source: WFKNativeTemplateSource,
        availability: Availability,
        validationStatus: WFKNativeTemplateValidationStatus,
        issues: [WFKCompatibilityIssue] = []
    ) {
        self.id = id
        self.descriptor = descriptor
        self.source = source
        self.availability = availability
        self.validationStatus = validationStatus
        self.issues = issues
    }
}

/// Structured result of resolving a preset to a native template. `isInstallable`
/// is true only for a locally present, checksum-verified, compatible template.
public struct WFKNativeTemplateResolution: Equatable, Sendable {
    public var presetID: String
    public var status: WFKNativeTemplateResolutionStatus
    public var template: WFKNativeTemplateDescriptor?
    public var source: WFKNativeTemplateSource?
    public var fileURL: URL?
    public var issues: [WFKCompatibilityIssue]
    public var isInstallable: Bool
    public var isUpdateAvailable: Bool
    public var update: WFKNativeTemplateDescriptor?
    public var isDeprecated: Bool
    public var candidates: [WFKNativeTemplateCandidateEvaluation]
    public var summary: String

    public init(
        presetID: String,
        status: WFKNativeTemplateResolutionStatus,
        template: WFKNativeTemplateDescriptor? = nil,
        source: WFKNativeTemplateSource? = nil,
        fileURL: URL? = nil,
        issues: [WFKCompatibilityIssue] = [],
        isInstallable: Bool = false,
        isUpdateAvailable: Bool = false,
        update: WFKNativeTemplateDescriptor? = nil,
        isDeprecated: Bool = false,
        candidates: [WFKNativeTemplateCandidateEvaluation] = [],
        summary: String
    ) {
        self.presetID = presetID
        self.status = status
        self.template = template
        self.source = source
        self.fileURL = fileURL
        self.issues = issues
        self.isInstallable = isInstallable && status == .ready
        self.isUpdateAvailable = isUpdateAvailable
        self.update = update
        self.isDeprecated = isDeprecated
        self.candidates = candidates
        self.summary = summary
    }
}

/// Resolves which native template (if any) can be installed for one Listenify
/// preset and Apple Watch. Priority:
///
/// 1. Validated bundled template.
/// 2. Validated locally cached template.
/// 3. Compatible template from Listenify's trusted distribution service.
/// 4. Previously imported and validated user template.
/// 5. No compatible native template.
///
/// The resolver is pure: callers pass resource validation reports and file
/// URLs computed off the main actor. It never trusts registry metadata alone.
public enum WFKNativeTemplateResolver {
    public static func candidateKey(for descriptor: WFKNativeTemplateDescriptor) -> String {
        "\(descriptor.distributionSource.rawValue)|\(descriptor.id)|v\(descriptor.resourceVersion)|\(descriptor.fileName)"
    }

    public static func resolve(
        presetID: String,
        device: WFKDeviceProfile?,
        descriptors: [WFKNativeTemplateDescriptor],
        inspections: [String: WFKNativeTemplateValidationReport] = [:],
        fileURLs: [String: URL] = [:],
        remoteDownloadAllowed: Bool = true,
        now: Date = Date()
    ) -> WFKNativeTemplateResolution {
        // Draft entries are never shown to users; identical keys are collapsed.
        var seenKeys = Set<String>()
        let matching = descriptors.filter { descriptor in
            descriptor.serves(presetID: presetID)
                && descriptor.releaseStatus != .draft
                && !descriptor.id.isEmpty
                && seenKeys.insert(candidateKey(for: descriptor)).inserted
        }

        var evaluations: [WFKNativeTemplateCandidateEvaluation] = []
        for descriptor in matching {
            evaluations.append(evaluate(
                descriptor: descriptor,
                presetID: presetID,
                device: device,
                inspections: inspections,
                fileURLs: fileURLs
            ))
        }

        let selection = select(evaluations: evaluations, presetID: presetID, remoteDownloadAllowed: remoteDownloadAllowed)

        if let chosen = selection {
            var template = chosen.descriptor
            var fileURL: URL?
            var status: WFKNativeTemplateResolutionStatus
            let deprecated = chosen.availability == .deprecated

            if chosen.source == .remote {
                template.validationStatus = .unvalidated
                status = .downloadRequired
            } else {
                template.validationStatus = chosen.validationStatus
                let key = candidateKey(for: chosen.descriptor)
                fileURL = fileURLs[key]
                if fileURL == nil {
                    // A validated report without a locatable URL can never be
                    // treated as installable.
                    status = .missingResource
                } else {
                    status = .ready
                }
            }

            let updateCandidate = newestRemoteUpdate(
                for: chosen.descriptor,
                presetID: presetID,
                presetVersion: chosen.source == .remote ? 0 : chosen.descriptor.resourceVersion,
                evaluations: evaluations
            )
            let updateAvailable = chosen.source != .remote && updateCandidate != nil
            let installable = status == .ready
            let summary = resolutionSummary(
                status: status,
                template: template,
                source: chosen.source,
                deprecated: deprecated,
                device: device
            )
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: status,
                template: template,
                source: chosen.source,
                fileURL: fileURL,
                issues: deduplicated(chosen.issues + (status == .missingResource ? [
                    WFKCompatibilityIssue(
                        kind: .nativeTemplateMissing,
                        message: "The template file “\(template.fileName)” is missing on this iPhone.",
                        recovery: "Try again later, or use this design in Listenify Watch Face Mode."
                    ),
                ] : [])),
                isInstallable: installable,
                isUpdateAvailable: updateAvailable,
                update: updateCandidate,
                isDeprecated: deprecated,
                candidates: evaluations,
                summary: summary
            )
        }

        return unresolved(
            presetID: presetID,
            device: device,
            evaluations: evaluations,
            remoteDownloadAllowed: remoteDownloadAllowed
        )
    }

    // MARK: Candidate evaluation

    private static func evaluate(
        descriptor: WFKNativeTemplateDescriptor,
        presetID: String,
        device: WFKDeviceProfile?,
        inspections: [String: WFKNativeTemplateValidationReport],
        fileURLs: [String: URL]
    ) -> WFKNativeTemplateCandidateEvaluation {
        let key = candidateKey(for: descriptor)
        let compatibility = WFKCompatibilityEngine.evaluateNativeTemplate(descriptor, device: device)
        var issues = compatibility.issues
        var validationStatus = descriptor.validationStatus
        var base: WFKNativeTemplateCandidateEvaluation.Availability

        if descriptor.releaseStatus == .revoked {
            base = .revoked
            validationStatus = .unvalidated
            issues.append(WFKCompatibilityIssue(
                kind: .templateUnavailable,
                message: "“\(descriptor.displayName)” was withdrawn by Listenify and cannot be installed.",
                recovery: "Choose another design or use Listenify Watch Face Mode."
            ))
        } else if descriptor.distributionSource == .remote {
            validationStatus = .unvalidated
            if !descriptor.hasValidChecksum {
                base = .missingChecksum
                issues.append(WFKCompatibilityIssue(
                    kind: .templateUnavailable,
                    message: "The template service entry for “\(descriptor.displayName)” has no valid checksum, so it is not downloaded.",
                    recovery: "Try again later."
                ))
            } else if !isValidTemplateID(descriptor.id)
                        || !WFKPackageValidator.isSafeFileName(descriptor.fileName)
                        || (descriptor.fileName as NSString).pathExtension.lowercased() != WFKConstants.nativeFaceExtension
                        || descriptor.resourceVersion < 1
                        || descriptor.fileSizeBytes <= 0
                        || descriptor.fileSizeBytes > Int64(WFKConstants.maxNativeFaceBytes) {
                base = .invalidResource
                issues.append(WFKCompatibilityIssue(
                    kind: .templateUnavailable,
                    message: "The template service entry for “\(descriptor.displayName)” is not valid and is ignored.",
                    recovery: "Try again later."
                ))
            } else {
                base = .downloadRequired
            }
        } else if let report = inspections[key] {
            validationStatus = report.status
            switch report.status {
            case .validated:
                base = .ready
            case .missingResource:
                base = .missingResource
            case .missingChecksum:
                base = .missingChecksum
            case .integrityMismatch:
                base = .integrityFailure
            case .invalidResource:
                base = .invalidResource
            case .unvalidated:
                base = .missingResource
            }
            switch base {
            case .missingResource:
                issues.append(WFKCompatibilityIssue(
                    kind: .nativeTemplateMissing,
                    message: "The template file “\(descriptor.fileName)” is missing on this iPhone.",
                    recovery: "Import the .watchface file again or tap Try Again."
                ))
            case .missingChecksum:
                issues.append(WFKCompatibilityIssue(
                    kind: .templateUnavailable,
                    message: "“\(descriptor.displayName)” has no recorded checksum, so Listenify cannot verify it.",
                    recovery: "Import the .watchface file again or tap Try Again."
                ))
            case .integrityFailure:
                issues.append(WFKCompatibilityIssue(
                    kind: .templateUnavailable,
                    message: "The template file for “\(descriptor.displayName)” does not match its catalog checksum.",
                    recovery: "Download the template again or re-import the file."
                ))
            case .invalidResource:
                issues.append(WFKCompatibilityIssue(
                    kind: .templateUnavailable,
                    message: "The template file for “\(descriptor.displayName)” is not a valid .watchface resource.",
                    recovery: "Export the face again from Apple's Watch app."
                ))
            default:
                break
            }
        } else {
            validationStatus = .missingResource
            base = .missingResource
            issues.append(WFKCompatibilityIssue(
                kind: .nativeTemplateMissing,
                message: "The template file “\(descriptor.fileName)” is missing on this iPhone.",
                recovery: "Try again later, or use this design in Listenify Watch Face Mode."
            ))
        }

        var availability = base
        if base != .revoked, !compatibility.isCompatible {
            availability = .incompatible
        }
        if availability == .ready || availability == .downloadRequired {
            if descriptor.releaseStatus == .deprecated {
                availability = .deprecated
            }
        }
        if !compatibility.isCompatible, availability == .incompatible, descriptor.releaseStatus == .deprecated {
            // Incompatibility is the actionable reason; keep it visible.
            availability = .incompatible
        }

        return WFKNativeTemplateCandidateEvaluation(
            id: key,
            descriptor: descriptor,
            source: descriptor.distributionSource,
            availability: availability,
            validationStatus: validationStatus,
            issues: deduplicated(issues)
        )
    }

    // MARK: Selection

    private static func select(
        evaluations: [WFKNativeTemplateCandidateEvaluation],
        presetID: String,
        remoteDownloadAllowed: Bool
    ) -> WFKNativeTemplateCandidateEvaluation? {
        let local = evaluations.filter { isLocalSelectable($0) }
        let publishedLocal = local.filter { $0.availability == .ready }
        let deprecatedLocal = local.filter { $0.availability == .deprecated }
        // A published local template always beats an outdated (deprecated) copy.
        if let bundled = best(publishedLocal.filter { $0.source == .bundled }) { return bundled }
        if let cached = best(publishedLocal.filter { $0.source == .cached }) { return cached }
        if let imported = best(publishedLocal.filter { $0.source == .userImported }), !deprecatedLocal.isEmpty {
            return imported
        }
        // An outdated local copy stays usable (with an update notice) before a
        // remote download or an imported copy.
        if let outdated = best(deprecatedLocal.filter { $0.source == .bundled || $0.source == .cached }) {
            return outdated
        }
        if remoteDownloadAllowed {
            let remote = best(evaluations.filter { $0.source == .remote && $0.availability == .downloadRequired })
            if let remote { return remote }
        }
        if let imported = best(publishedLocal.filter { $0.source == .userImported }) { return imported }
        if let outdated = best(deprecatedLocal) { return outdated }
        return nil
    }

    private static func isLocalSelectable(_ evaluation: WFKNativeTemplateCandidateEvaluation) -> Bool {
        evaluation.source.isLocalResource
            && evaluation.availability.isLocallyValidated
            && evaluation.validationStatus == .validated
    }

    private static func best(_ list: [WFKNativeTemplateCandidateEvaluation]) -> WFKNativeTemplateCandidateEvaluation? {
        list.sorted { lhs, rhs in
            let lhsPublished = lhs.availability == .ready ? 0 : 1
            let rhsPublished = rhs.availability == .ready ? 0 : 1
            if lhsPublished != rhsPublished { return lhsPublished < rhsPublished }
            if lhs.descriptor.resourceVersion != rhs.descriptor.resourceVersion {
                return lhs.descriptor.resourceVersion > rhs.descriptor.resourceVersion
            }
            return lhs.descriptor.id < rhs.descriptor.id
        }.first
    }

    private static func newestRemoteUpdate(
        for selected: WFKNativeTemplateDescriptor,
        presetID: String,
        presetVersion: Int,
        evaluations: [WFKNativeTemplateCandidateEvaluation]
    ) -> WFKNativeTemplateDescriptor? {
        let newer = evaluations.filter { evaluation in
            evaluation.source == .remote
                && (evaluation.availability == .downloadRequired || evaluation.availability == .deprecated)
                && evaluation.descriptor.releaseStatus == .published
                && evaluation.descriptor.resourceVersion > presetVersion
                && (evaluation.descriptor.id == selected.id || evaluation.descriptor.serves(presetID: presetID))
                && evaluation.descriptor.hasValidChecksum
        }
        return newer.sorted { lhs, rhs in
            if lhs.descriptor.resourceVersion != rhs.descriptor.resourceVersion {
                return lhs.descriptor.resourceVersion > rhs.descriptor.resourceVersion
            }
            return lhs.descriptor.id < rhs.descriptor.id
        }.first?.descriptor
    }

    // MARK: Unresolved results

    private static func unresolved(
        presetID: String,
        device: WFKDeviceProfile?,
        evaluations: [WFKNativeTemplateCandidateEvaluation],
        remoteDownloadAllowed: Bool
    ) -> WFKNativeTemplateResolution {
        let revoked = evaluations.filter { $0.availability == .revoked }
        let active = evaluations.filter { $0.availability != .revoked }

        if active.isEmpty {
            if !revoked.isEmpty {
                let issues = deduplicated(revoked.flatMap(\.issues))
                return WFKNativeTemplateResolution(
                    presetID: presetID,
                    status: .revoked,
                    template: revoked.first?.descriptor,
                    source: revoked.first?.source,
                    issues: issues,
                    summary: "The watch face template for this preset was withdrawn by Listenify. Choose another design or use Watch Face Mode."
                )
            }
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .unsupported,
                issues: [],
                summary: "Listenify does not have a native watch face template for this preset yet. Your design works in Listenify Watch Face Mode."
            )
        }

        let compatible = active.filter { $0.availability != .incompatible }
        if compatible.isEmpty {
            let issues = deduplicated(active.flatMap(\.issues))
            let blocking = issues.first(where: { $0.isBlocking })
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .incompatible,
                template: active.first?.descriptor,
                source: active.first?.source,
                issues: issues,
                summary: blocking?.message ?? "No native template is compatible with this Apple Watch."
            )
        }

        let integrityProblems = compatible.filter {
            $0.availability == .integrityFailure || $0.availability == .missingChecksum || $0.availability == .invalidResource
        }
        if let chosen = best(integrityProblems) {
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .integrityFailure,
                template: chosen.descriptor,
                source: chosen.source,
                issues: deduplicated(chosen.issues),
                summary: "The watch face template for this preset did not pass verification. Download or import it again."
            )
        }

        let remoteCandidates = compatible.filter { $0.source == .remote && $0.availability == .downloadRequired }
        if let chosen = best(remoteCandidates) {
            if !remoteDownloadAllowed {
                return WFKNativeTemplateResolution(
                    presetID: presetID,
                    status: .downloadRequired,
                    template: chosen.descriptor,
                    source: .remote,
                    issues: [
                        WFKCompatibilityIssue(
                            kind: .templateUnavailable,
                            message: "The watch face template must be downloaded, but template downloads are not available on this device right now.",
                            recovery: "Use this design in Listenify Watch Face Mode, or tap Try Again when you are online."
                        ),
                    ],
                    summary: "The watch face template is available from Listenify but must be downloaded first."
                )
            }
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .downloadRequired,
                template: chosen.descriptor,
                source: .remote,
                issues: [],
                summary: "The validated watch face template is ready to download from Listenify."
            )
        }

        let missing = compatible.filter { $0.availability == .missingResource }
        if let chosen = best(missing) {
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .missingResource,
                template: chosen.descriptor,
                source: chosen.source,
                issues: deduplicated(chosen.issues),
                summary: "The native template file for this preset is not available on this iPhone yet."
            )
        }

        let deprecatedOnly = compatible.filter { $0.availability == .deprecated }
        if let chosen = deprecatedOnly.first {
            return WFKNativeTemplateResolution(
                presetID: presetID,
                status: .unsupported,
                template: chosen.descriptor,
                source: chosen.source,
                issues: [
                    WFKCompatibilityIssue(
                        kind: .templateUnavailable,
                        message: "This watch face template is deprecated and no current version is available.",
                        recovery: "Use this design in Listenify Watch Face Mode."
                    ),
                ],
                summary: "This watch face template is deprecated and no current version is available."
            )
        }

        return WFKNativeTemplateResolution(
            presetID: presetID,
            status: .unsupported,
            issues: deduplicated(compatible.flatMap(\.issues)),
            summary: "No native watch face template is available for this preset on this device."
        )
    }

    // MARK: Helpers

    private static func resolutionSummary(
        status: WFKNativeTemplateResolutionStatus,
        template: WFKNativeTemplateDescriptor,
        source: WFKNativeTemplateSource,
        deprecated: Bool,
        device: WFKDeviceProfile?
    ) -> String {
        switch status {
        case .ready:
            let compatibilityNote: String
            if let device, !device.hasKnownIdentity {
                compatibilityNote = " Apple Watch makes the final compatibility check when you add the face."
            } else {
                compatibilityNote = ""
            }
            let deprecatedNote = deprecated ? " This template is deprecated; a newer version may be available later." : ""
            return "“\(template.displayName)” from \(source.title.lowercased()) is verified and ready to add.\(compatibilityNote)\(deprecatedNote)"
        case .downloadRequired:
            return "“\(template.displayName)” will be downloaded and verified from Listenify before installation."
        case .missingResource:
            return "The template file for “\(template.displayName)” is missing on this iPhone."
        case .integrityFailure:
            return "“\(template.displayName)” did not pass verification."
        case .incompatible:
            return "“\(template.displayName)” is not compatible with this Apple Watch."
        case .revoked:
            return "“\(template.displayName)” was withdrawn by Listenify."
        case .unsupported:
            return "No installable template is available for this preset."
        }
    }

    private static func deduplicated(_ issues: [WFKCompatibilityIssue]) -> [WFKCompatibilityIssue] {
        var seen = Set<String>()
        var result: [WFKCompatibilityIssue] = []
        for issue in issues where seen.insert(issue.id).inserted {
            result.append(issue)
        }
        return result
    }

    private static func isValidTemplateID(_ value: String) -> Bool {
        guard value.count >= 2, value.count <= 96 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
