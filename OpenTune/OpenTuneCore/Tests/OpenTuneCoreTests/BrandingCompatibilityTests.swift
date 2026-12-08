import Foundation
import Testing
@testable import OpenTuneCore

struct BrandingCompatibilityTests {
    @Test func productIdentity() {
        #expect(Branding.appName == "Listenify")
        #expect(Branding.tagline == "Music. Without limits.")
        #expect(Branding.Feature.connect == "Listenify Connect")
        #expect(Branding.Feature.dj == "Listenify DJ")
    }

    @Test func legacyIdentifiersArePreserved() {
        #expect(LegacyIdentity.storageFolderName == "OpenTune")
        #expect(LegacyIdentity.iOSBundleIdentifier == "com.opentune.ios")
        #expect(LegacyIdentity.appGroupIdentifier == "group.com.opentune.ios")
        #expect(LegacyIdentity.acceptedURLSchemes == ["opentune", "listenify"])
    }

    @Test func storageRootsKeepTheirLegacyFolder() {
        #expect(OpenTuneCacheLocations.authoritativeRoot.lastPathComponent == LegacyIdentity.storageFolderName)
    }
}
