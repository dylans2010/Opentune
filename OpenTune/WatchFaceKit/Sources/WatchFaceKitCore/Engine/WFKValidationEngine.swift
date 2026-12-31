import Foundation

public enum WFKValidationSeverity: String, Codable, Hashable, Sendable {
    case error
    case warning
}

public struct WFKValidationIssue: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var severity: WFKValidationSeverity
    public var field: String
    public var message: String
    public var recovery: String?

    public init(severity: WFKValidationSeverity, field: String, message: String, recovery: String? = nil) {
        self.id = "\(severity.rawValue):\(field):\(message)"
        self.severity = severity
        self.field = field
        self.message = message
        self.recovery = recovery
    }
}

public struct WFKValidationReport: Codable, Hashable, Sendable {
    public var issues: [WFKValidationIssue]

    public init(issues: [WFKValidationIssue] = []) {
        self.issues = issues
    }

    public static let valid = WFKValidationReport()

    public var errors: [WFKValidationIssue] { issues.filter { $0.severity == .error } }
    public var warnings: [WFKValidationIssue] { issues.filter { $0.severity == .warning } }
    public var isValid: Bool { !issues.contains { $0.severity == .error } }
    public var firstError: WFKValidationIssue? { errors.first }
}

/// Validates face names, values, complication compatibility and whole designs.
public enum WFKValidationEngine {
    public static let minimumTextContrast = 4.5
    public static let minimumAccentContrast = 3.0
    public static let brightnessRange: ClosedRange<Double> = -0.5...0.5
    public static let contrastRange: ClosedRange<Double> = 0.5...1.5
    public static let blurRange: ClosedRange<Double> = 0...1

    // MARK: Names

    public static func sanitizedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let collapsed = trimmed.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty else { return "My Watch Face" }
        return String(collapsed.prefix(WFKConstants.maxDesignNameLength))
    }

    /// Appends " 2", " 3"… when the name is already used, keeping the limit.
    public static func uniqueName(_ base: String, existing: [String]) -> String {
        let wanted = sanitizedName(base)
        let taken = Set(existing.map { $0.lowercased() })
        guard taken.contains(wanted.lowercased()) else { return wanted }
        var index = 2
        while index < 1000 {
            let suffix = " \(index)"
            let stem = String(wanted.prefix(max(1, WFKConstants.maxDesignNameLength - suffix.count)))
            let candidate = stem + suffix
            if !taken.contains(candidate.lowercased()) { return candidate }
            index += 1
        }
        return wanted
    }

    public static func validateName(_ name: String) -> WFKValidationReport {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var issues: [WFKValidationIssue] = []
        if trimmed.isEmpty {
            issues.append(WFKValidationIssue(severity: .error, field: "name", message: "Enter a name for this watch face.", recovery: "Type a name, for example “Morning Run”."))
        } else if trimmed.count > WFKConstants.maxDesignNameLength {
            issues.append(WFKValidationIssue(severity: .error, field: "name", message: "Names can have up to \(WFKConstants.maxDesignNameLength) characters.", recovery: "Shorten the name."))
        }
        return WFKValidationReport(issues: issues)
    }

    // MARK: Complications

    /// Family compatibility check used before an assignment is allowed.
    public static func isCompatible(_ kind: WFKComplicationKind, with slot: WFKComplicationSlot) -> Bool {
        kind.supportedFamilies.contains(slot.family)
    }

    public static func validateAssignment(
        _ assignment: WFKComplicationAssignment,
        template: WFKFaceTemplate
    ) -> WFKValidationReport {
        var issues: [WFKValidationIssue] = []
        if !template.supports(slot: assignment.slot) {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "complications.\(assignment.slot.rawValue)",
                message: "\(template.displayName) does not have a \(assignment.slot.title) position.",
                recovery: "Remove this complication or choose a supported position."
            ))
        }
        if !isCompatible(assignment.kind, with: assignment.slot) {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "complications.\(assignment.slot.rawValue)",
                message: "\(assignment.kind.title) needs a \(assignment.kind.supportedFamilies.map(\.title).joined(separator: " or ")) complication, not \(assignment.slot.family.title).",
                recovery: "Choose a complication that fits this position."
            ))
        }
        return WFKValidationReport(issues: issues)
    }

    // MARK: Style

    public static func validate(palette: WFKColorPalette) -> WFKValidationReport {
        var issues: [WFKValidationIssue] = []
        let colors: [(String, WFKColorComponents)] = [
            ("palette.primary", palette.primary),
            ("palette.secondary", palette.secondary),
            ("palette.accent", palette.accent),
            ("palette.background", palette.background),
            ("palette.text", palette.text),
        ]
        for (field, color) in colors where !color.isValid {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: field,
                message: "Color values must stay between 0 and 1.",
                recovery: "Choose the color again."
            ))
        }
        if palette.textContrastRatio + 0.0001 < minimumTextContrast {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "palette.text",
                message: "Clock and label text is hard to read on this background.",
                recovery: "Let Listenify adjust the text color for contrast."
            ))
        }
        if palette.primaryContrastRatio + 0.0001 < minimumAccentContrast {
            issues.append(WFKValidationIssue(
                severity: .warning,
                field: "palette.primary",
                message: "The primary color has low contrast on this background.",
                recovery: "Choose a brighter or darker primary color."
            ))
        }
        return WFKValidationReport(issues: issues)
    }

    public static func validate(style: WFKFaceStyle, template: WFKFaceTemplate) -> WFKValidationReport {
        var issues = validate(palette: style.palette).issues
        let artwork = style.artwork
        if !brightnessRange.contains(artwork.brightness) {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.brightness", message: "Image brightness must stay between −0.5 and 0.5.", recovery: "Reset brightness."))
        }
        if !contrastRange.contains(artwork.contrast) {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.contrast", message: "Image contrast must stay between 0.5 and 1.5.", recovery: "Reset contrast."))
        }
        if !blurRange.contains(artwork.blur) {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.blur", message: "Blur must stay between 0 and 1.", recovery: "Reset blur."))
        }
        if !artwork.crop.isValid {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.crop", message: "The artwork crop is outside the image.", recovery: "Reset the crop."))
        }
        if !artwork.position.isValid {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.position", message: "The artwork position is outside the face.", recovery: "Reset the position."))
        }
        let kind = artwork.source.kind
        if kind != .none, !template.supports(sourceKind: kind) {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "artwork.source",
                message: "\(template.displayName) does not use \(kind.title).",
                recovery: "Choose a supported artwork source."
            ))
        }
        if artwork.dynamicArtwork, !template.artworkCapabilities.supportsDynamicArtwork {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "artwork.dynamicArtwork",
                message: "\(template.displayName) does not support music-reactive artwork.",
                recovery: "Turn off music-reactive artwork."
            ))
        }
        if !template.supports(option: .typographyPresets), style.typography != template.preview.style.typography {
            issues.append(WFKValidationIssue(severity: .warning, field: "typography", message: "This template keeps its fixed typography.", recovery: nil))
        }
        return WFKValidationReport(issues: issues)
    }

    // MARK: Whole design

    /// Structural checks that do not need the template catalogue. Used when
    /// decoding stored or imported designs.
    public static func validateStructureReport(_ face: WFKWatchFace) -> WFKValidationReport {
        var issues: [WFKValidationIssue] = []
        if face.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(WFKValidationIssue(severity: .error, field: "id", message: "The design has no identifier.", recovery: nil))
        }
        if face.schemaVersion < 1 || face.schemaVersion > WFKConstants.schemaVersion {
            issues.append(WFKValidationIssue(severity: .error, field: "schemaVersion", message: "This design was made by a newer version of Listenify.", recovery: "Update Listenify and try again."))
        }
        let nameReport = validateName(face.name)
        issues.append(contentsOf: nameReport.issues)
        if face.templateID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(WFKValidationIssue(severity: .error, field: "templateID", message: "The design has no template.", recovery: nil))
        }
        issues.append(contentsOf: validate(palette: face.style.palette).issues.filter { $0.severity == .error && $0.field != "palette.text" })
        let artwork = face.style.artwork
        if !brightnessRange.contains(artwork.brightness) || !contrastRange.contains(artwork.contrast) || !blurRange.contains(artwork.blur) {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork", message: "Artwork adjustments are out of range.", recovery: "Reset the artwork adjustments."))
        }
        if !artwork.crop.isValid || !artwork.position.isValid {
            issues.append(WFKValidationIssue(severity: .error, field: "artwork.geometry", message: "Artwork crop or position is invalid.", recovery: "Reset the artwork crop and position."))
        }
        if let reference = artwork.reference {
            if let fileName = reference.localFileName, !WFKPackageValidator.isSafeFileName(fileName) {
                issues.append(WFKValidationIssue(severity: .error, field: "artwork.reference.localFileName", message: "The artwork file reference is not safe.", recovery: nil))
            }
        }
        if face.complications.count > WFKConstants.maxComplicationAssignments {
            issues.append(WFKValidationIssue(severity: .error, field: "complications", message: "Too many complications are assigned.", recovery: "Remove extra complications."))
        }
        let slots = face.complications.map(\.slot)
        if Set(slots).count != slots.count {
            issues.append(WFKValidationIssue(severity: .error, field: "complications", message: "A complication position is used more than once.", recovery: "Keep one complication per position."))
        }
        for assignment in face.complications where !isCompatible(assignment.kind, with: assignment.slot) {
            issues.append(WFKValidationIssue(
                severity: .error,
                field: "complications.\(assignment.slot.rawValue)",
                message: "\(assignment.kind.title) does not fit the \(assignment.slot.title) position.",
                recovery: "Choose a compatible complication."
            ))
        }
        if face.compatibility.renderingMode == .nativeSystemFace, face.compatibility.nativeTemplateIdentifier == nil {
            issues.append(WFKValidationIssue(severity: .error, field: "compatibility", message: "The design claims native installation without a validated template.", recovery: nil))
        }
        return WFKValidationReport(issues: issues)
    }

    public static func validateStructure(_ face: WFKWatchFace) throws {
        let report = validateStructureReport(face)
        guard report.isValid else {
            throw WFKError.corruptedConfiguration(report.firstError?.message ?? "invalid design")
        }
    }

    /// Full validation against the template catalogue.
    public static func validate(_ face: WFKWatchFace, templates: [WFKFaceTemplate]) -> WFKValidationReport {
        var report = validateStructureReport(face)
        guard let template = templates.first(where: { $0.id == face.templateID }) else {
            report.issues.append(WFKValidationIssue(
                severity: .error,
                field: "templateID",
                message: "This face template is not available in this version of Listenify.",
                recovery: "Choose another template in the editor."
            ))
            return report
        }
        let styleReport = validate(style: face.style, template: template)
        report.issues.append(contentsOf: styleReport.issues)
        for assignment in face.complications {
            report.issues.append(contentsOf: validateAssignment(assignment, template: template).issues)
        }
        if template.artworkCapabilities.requiresArtwork, !face.style.artwork.hasArtwork {
            report.issues.append(WFKValidationIssue(
                severity: .error,
                field: "artwork.reference",
                message: "\(template.displayName) needs artwork.",
                recovery: "Choose artwork for this face."
            ))
        }
        if face.compatibility.nativeTemplateIdentifier != nil, !template.nativeCapability.isValidated {
            report.issues.append(WFKValidationIssue(
                severity: .error,
                field: "compatibility.nativeTemplateIdentifier",
                message: "The native template for this face is no longer available.",
                recovery: "Save the face again to update its compatibility."
            ))
        }
        // Remove duplicate issues produced by structural + style validation.
        var seen = Set<String>()
        report.issues = report.issues.filter { seen.insert($0.id).inserted }
        return report
    }
}
