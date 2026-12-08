import Foundation

/// The providers Open Share ships with. `all()` reads playlist links from every service in
/// `OpenShareServiceCatalog` — dedicated readers first, then one public-page reader per catalogued
/// service — and ends with the generic web reader, so a share link from any other music service
/// is still tried rather than turned away.
public enum OpenShareProviders {
    public static func all(session: URLSession? = nil) -> [any OpenShareProvider] {
        var providers: [any OpenShareProvider] = [
            SpotifyEmbedProvider(session: session),
            AppleMusicPageProvider(session: session),
            DeezerProvider(session: session),
            YouTubePlaylistProvider(music: true, session: session),
            YouTubePlaylistProvider(music: false, session: session),
        ]
        let dedicated = Set(providers.map(\.id))
        for service in OpenShareServiceCatalog.services where !dedicated.contains(service.id) {
            providers.append(OpenShareWebPlaylistProvider(service: service, session: session))
        }
        providers.append(OpenShareWebPlaylistProvider.generic(session: session))
        return providers
    }
}
