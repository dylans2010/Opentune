import Foundation
import Observation
import CryptoKit

/// A native template version returned by the watch-face-templates admin API.
/// Snake-case JSON keys are mapped by `AdminAPIClient`'s `.convertFromSnakeCase`.
struct WatchFaceTemplateRow: Decodable, Identifiable, Sendable {
    let templateID: String
    let version: Int
    let displayName: String
    let presetIds: [String]
    let faceFamily: String
    let fileName: String
    let fileSizeBytes: Int64
    let sha256: String
    let minimumWatchosVersion: String
    let supportedModels: [String]?
    let supportedComplicationFamilies: [String]
    let previewAssetName: String?
    let releaseStatus: String
    let releaseChannel: String
    let storagePath: String
    let previewStoragePath: String?
    let integrityVerifiedAt: String?
    let physicalValidatedAt: String?
    let physicalValidationNotes: String?
    let publishedAt: String?
    let updatedAt: String?

    var id: String { "\(templateID)@\(version)" }
    var isPublished: Bool { releaseStatus == "published" }
    var isIntegrityVerified: Bool { integrityVerifiedAt != nil }
    var isPhysicallyValidated: Bool { physicalValidatedAt != nil }

    enum CodingKeys: String, CodingKey {
        case templateID = "id"
        case version, displayName, presetIds, faceFamily, fileName, fileSizeBytes, sha256
        case minimumWatchosVersion, supportedModels, supportedComplicationFamilies, previewAssetName
        case releaseStatus, releaseChannel, storagePath, previewStoragePath
        case integrityVerifiedAt, physicalValidatedAt, physicalValidationNotes, publishedAt, updatedAt
    }
}

private struct WatchFaceTemplateListResponse: Decodable, Sendable {
    let ok: Bool
    let templates: [WatchFaceTemplateRow]?
}

private struct WatchFaceTemplateActionResponse: Decodable, Sendable {
    let ok: Bool
    let template: WatchFaceTemplateRow?
    let url: String?
}

private struct WatchFaceUploadURLResponse: Decodable, Sendable {
    let ok: Bool
    let bucket: String
    let path: String
    let token: String?
    let signedUrl: String?
}

private struct WatchFaceAdminActionBody: Encodable, Sendable {
    let action: String
    var templateId: String? = nil
    var version: Int? = nil
    var kind: String? = nil
    var faceFamily: String? = nil
    var fileName: String? = nil
    var validated: Bool? = nil
    var notes: String? = nil
}

struct WatchFaceCapabilityInput: Encodable, Sendable {
    let option: String
    let support: String
}

private struct WatchFaceRestrictionsInput: Encodable, Sendable {
    let requiresAppStoreDistribution: Bool
    let requiresPhysicalDeviceValidation: Bool
    let notes: [String]
}

private struct WatchFaceRegisterBody: Encodable, Sendable {
    let action = "register"
    let templateId: String
    let version: Int
    let displayName: String
    let presetIds: [String]
    let faceFamily: String
    let fileName: String
    let fileSizeBytes: Int64
    let sha256: String
    let minimumWatchOSVersion: String
    let supportedModels: [String]?
    let supportedComplicationFamilies: [String]
    let previewAssetName: String?
    let storagePath: String
    let previewStoragePath: String?
    let customizationCapabilities: [WatchFaceCapabilityInput]
    let restrictions: WatchFaceRestrictionsInput
    let releaseChannel: String
}

/// Input gathered by the developer-facing form before a template is uploaded.
struct WatchFaceTemplateInput: Sendable {
    var templateID: String
    var version: Int
    var displayName: String
    var faceFamily: String
    var presetIDs: [String]
    var minimumWatchOSVersion: String
    var supportedModels: [String]?
    var supportedComplicationFamilies: [String]
    var previewAssetName: String?
    var customizationCapabilities: [WatchFaceCapabilityInput] = []
    var requiresAppStoreDistribution: Bool
    var requiresPhysicalDeviceValidation: Bool
    var notes: [String]
    var releaseChannel: String
    var publishNow: Bool
    var templateFileURL: URL
    var previewFileURL: URL?
}

/// Developer-facing manager for the Watch Face Templates section.
///
/// It uploads legitimate exported `.watchface` files through short-lived
/// signed upload URLs, computes SHA-256 with CryptoKit, and asks the server to
/// verify the stored bytes. Registration and checksum verification are kept
/// separate from physical-device validation and never claim hardware
/// compatibility for every Apple Watch model.
@MainActor
@Observable
final class WatchFaceTemplatesManager {
    private(set) var templates: [WatchFaceTemplateRow] = []
    private(set) var isLoading = false
    private(set) var isBusy = false
    var error: String?
    var notice: String?

    private static let maxTemplateBytes = 20 * 1024 * 1024
    private static let maxPreviewBytes = 5 * 1024 * 1024

    func load(client: AdminAPIClient) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let body = try JSONEncoder().encode(WatchFaceAdminActionBody(action: "list"))
            let response: WatchFaceTemplateListResponse = try await client.postFunction(
                function: "watch-face-templates",
                path: "/v1/admin/templates",
                bodyData: body
            )
            templates = response.templates ?? []
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Uploads the template (and optional preview), registers it with server
    /// side checksum verification, optionally publishes it, then reloads.
    func registerTemplate(client: AdminAPIClient, input: WatchFaceTemplateInput) async -> String? {
        error = nil
        notice = nil
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }

        let templateID = input.templateID.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = input.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = input.version
        guard templateID.count >= 2, displayName.count >= 1, version > 0 else {
            error = "Enter a template identifier, display name and positive version."
            return nil
        }
        guard !input.presetIDs.isEmpty else {
            error = "Assign at least one Listenify preset identifier."
            return nil
        }
        let templateFileName = input.templateFileURL.lastPathComponent
        guard input.templateFileURL.pathExtension.lowercased() == "watchface" else {
            error = "Choose a genuine .watchface file exported through Apple's Watch app."
            return nil
        }

        do {
            let templateData = try Self.readScopedData(input.templateFileURL, limit: Self.maxTemplateBytes)
            guard !templateData.isEmpty else {
                error = "The selected .watchface file is empty."
                return nil
            }
            let checksum = SHA256.hash(data: templateData).map { String(format: "%02x", $0) }.joined()

            // 1. Template upload URL + PUT.
            let templateUpload = try await requestUploadURL(
                client: client,
                templateID: templateID,
                version: version,
                kind: "template",
                faceFamily: input.faceFamily,
                fileName: templateFileName
            )
            try await upload(data: templateData, response: templateUpload, client: client)

            // 2. Optional preview upload.
            var previewStoragePath: String?
            var previewAssetName = input.previewAssetName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if previewAssetName?.isEmpty == true { previewAssetName = nil }
            if let previewURL = input.previewFileURL {
                let previewName = previewURL.lastPathComponent
                let ext = previewURL.pathExtension.lowercased()
                guard ["png", "jpg", "jpeg"].contains(ext) else {
                    error = "The preview image must be a PNG or JPEG file."
                    return nil
                }
                let previewData = try Self.readScopedData(previewURL, limit: Self.maxPreviewBytes)
                guard !previewData.isEmpty else {
                    error = "The selected preview image is empty."
                    return nil
                }
                let previewUpload = try await requestUploadURL(
                    client: client,
                    templateID: templateID,
                    version: version,
                    kind: "preview",
                    faceFamily: input.faceFamily,
                    fileName: previewName
                )
                try await upload(
                    data: previewData,
                    response: previewUpload,
                    client: client,
                    contentType: ext == "png" ? "image/png" : "image/jpeg"
                )
                previewStoragePath = previewUpload.path
                if previewAssetName == nil {
                    previewAssetName = (previewName as NSString).deletingPathExtension
                }
            }

            // 3. Register. The server downloads the stored object and checks
            // size + SHA-256 before accepting the record.
            let registerBody = WatchFaceRegisterBody(
                templateId: templateID,
                version: version,
                displayName: displayName,
                presetIds: input.presetIDs,
                faceFamily: input.faceFamily,
                fileName: templateFileName,
                fileSizeBytes: Int64(templateData.count),
                sha256: checksum,
                minimumWatchOSVersion: input.minimumWatchOSVersion,
                supportedModels: input.supportedModels,
                supportedComplicationFamilies: input.supportedComplicationFamilies,
                previewAssetName: previewAssetName,
                storagePath: templateUpload.path,
                previewStoragePath: previewStoragePath,
                customizationCapabilities: input.customizationCapabilities,
                restrictions: WatchFaceRestrictionsInput(
                    requiresAppStoreDistribution: input.requiresAppStoreDistribution,
                    requiresPhysicalDeviceValidation: input.requiresPhysicalDeviceValidation,
                    notes: input.notes
                ),
                releaseChannel: input.releaseChannel
            )
            let registerData = try JSONEncoder().encode(registerBody)
            let registered: WatchFaceTemplateActionResponse = try await client.postFunction(
                function: "watch-face-templates",
                path: "/v1/admin/templates",
                bodyData: registerData
            )

            // 4. Optional publish.
            if input.publishNow, let row = registered.template, row.releaseStatus == "draft" {
                let publishBody = try JSONEncoder().encode(
                    WatchFaceAdminActionBody(action: "publish", templateId: templateID, version: version)
                )
                let _: WatchFaceTemplateActionResponse = try await client.postFunction(
                    function: "watch-face-templates",
                    path: "/v1/admin/templates",
                    bodyData: publishBody
                )
            }

            await load(client: client)
            let message = "Registered \(templateID) v\(version). The server verified the uploaded bytes against SHA-256 and size (integrity check only). Physical-device validation is separate and must be recorded after testing on a real Apple Watch."
            notice = message
            return message
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Runs a lifecycle action on one template version.
    func runAction(_ action: String, templateID: String, version: Int, client: AdminAPIClient) async -> String? {
        error = nil
        notice = nil
        do {
            let body = try JSONEncoder().encode(
                WatchFaceAdminActionBody(action: action, templateId: templateID, version: version)
            )
            let _: WatchFaceTemplateActionResponse = try await client.postFunction(
                function: "watch-face-templates",
                path: "/v1/admin/templates",
                bodyData: body
            )
            await load(client: client)
            let message: String
            switch action {
            case "publish": message = "Published \(templateID) v\(version). Published versions are immutable; register a new version to change the file."
            case "deprecate": message = "Deprecated \(templateID) v\(version). Existing local copies stay usable; new resolutions prefer published versions."
            case "disable": message = "Disabled \(templateID) v\(version). It is back in draft and is no longer offered in the catalog."
            case "revoke": message = "Revoked \(templateID) v\(version). Listenify will not offer or install this version."
            default: message = "Updated \(templateID) v\(version)."
            }
            notice = message
            return message
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Records (or clears) physical-device validation. Separate from the
    /// checksum verification performed at registration.
    func setPhysicalValidation(templateID: String, version: Int, validated: Bool, notes: String, client: AdminAPIClient) async -> String? {
        error = nil
        notice = nil
        do {
            let body = try JSONEncoder().encode(
                WatchFaceAdminActionBody(
                    action: "mark-physical",
                    templateId: templateID,
                    version: version,
                    validated: validated,
                    notes: notes
                )
            )
            let _: WatchFaceTemplateActionResponse = try await client.postFunction(
                function: "watch-face-templates",
                path: "/v1/admin/templates",
                bodyData: body
            )
            await load(client: client)
            let message = validated
                ? "Recorded physical-device validation for \(templateID) v\(version). This records your hardware test only; compatibility is still checked on each Apple Watch model."
                : "Cleared physical-device validation for \(templateID) v\(version)."
            notice = message
            return message
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    // MARK: Private helpers

    private func requestUploadURL(
        client: AdminAPIClient,
        templateID: String,
        version: Int,
        kind: String,
        faceFamily: String,
        fileName: String
    ) async throws -> WatchFaceUploadURLResponse {
        let body = try JSONEncoder().encode(
            WatchFaceAdminActionBody(
                action: "upload-url",
                templateId: templateID,
                version: version,
                kind: kind,
                faceFamily: faceFamily,
                fileName: fileName
            )
        )
        let response: WatchFaceUploadURLResponse = try await client.postFunction(
            function: "watch-face-templates",
            path: "/v1/admin/templates",
            bodyData: body
        )
        guard response.ok, let signed = response.signedUrl, let url = URL(string: signed), !response.path.isEmpty else {
            throw AdminAPIError.invalidResponse
        }
        _ = url
        return response
    }

    private func upload(data: Data, response: WatchFaceUploadURLResponse, client: AdminAPIClient, contentType: String = "application/octet-stream") async throws {
        guard let signed = response.signedUrl, let url = URL(string: signed) else {
            throw AdminAPIError.invalidResponse
        }
        try await client.upload(data, to: url, contentType: contentType)
    }

    private static func readScopedData(_ url: URL, limit: Int) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        if values?.isSymbolicLink == true {
            throw AdminAPIError.invalidResponse
        }
        if let size = values?.fileSize, size > limit {
            throw NSError(domain: "WatchFaceTemplates", code: 1, userInfo: [NSLocalizedDescriptionKey: "The selected file is larger than the supported limit."])
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= limit else {
            throw NSError(domain: "WatchFaceTemplates", code: 1, userInfo: [NSLocalizedDescriptionKey: "The selected file is larger than the supported limit."])
        }
        return data
    }
}
