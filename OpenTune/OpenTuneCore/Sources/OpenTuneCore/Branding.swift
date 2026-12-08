import Foundation

public enum Branding {
    public static let appName = "Listenify"
    public static let marketingName = "Listenify"
    public static let lowercaseName = "listenify"
    public static let tagline = "Music. Without limits."

    public enum Feature {
        public static let optimized = "\(Branding.appName) Optimized"
        public static let audioExperience = "\(Branding.appName) Audio Experience"
        public static let dj = "\(Branding.appName) DJ"
        public static let rewind = "\(Branding.appName) Rewind"
        public static let connect = "\(Branding.appName) Connect"
    }

    public static let urlScheme = "listenify"
    public static let repositoryURL = URL(string: "https://github.com/dylans2010/Opentune")!
}

public enum LegacyIdentity {
    public static let storageFolderName = "OpenTune"
    public static let urlScheme = "opentune"
    public static let iOSBundleIdentifier = "com.opentune.ios"
    public static let macBundleIdentifier = "com.opentune.mac"
    public static let appGroupIdentifier = "group.com.opentune.ios"
    public static let djVoiceProfileKind = "opentune.djvoice.profile"

    public static let acceptedURLSchemes: Set<String> = [urlScheme, Branding.urlScheme]
}
