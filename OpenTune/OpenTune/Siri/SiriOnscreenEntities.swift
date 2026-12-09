import AppIntents
import SwiftUI

/// The content a screen is showing, so Siri can resolve "this song", "this album" or "this playlist".
/// Uses Apple's onscreen entity association; the app does not inspect or describe the screen itself.
enum SiriOnscreenItem: Equatable {
    case song(id: String)
    case playlist(id: String)
    case album(title: String)
    case artist(name: String)
    case artistPage(browseId: String)
    /// A local collection page, which the Library uses for both albums and artists.
    case libraryCollection(title: String)
    case radioStation(id: String)

    @available(iOS 27.3, *)
    @MainActor
    var entityIdentifier: EntityIdentifier? {
        switch self {
        case let .song(id):
            return EntityIdentifier(for: ListenifySong.self, identifier: id)
        case let .playlist(id):
            return EntityIdentifier(for: ListenifyPlaylist.self, identifier: id)
        case let .album(title):
            let key = SiriEntityResolver.albumKey(title)
            guard SiriManager.current?.resolver.album(key) != nil else { return nil }
            return EntityIdentifier(for: ListenifyAlbum.self, identifier: key)
        case let .artist(name):
            let key = SiriEntityResolver.artistKey(name)
            guard SiriManager.current?.resolver.artist(key) != nil else { return nil }
            return EntityIdentifier(for: ListenifyArtist.self, identifier: key)
        case let .artistPage(browseId):
            guard let key = SiriManager.current?.resolver.artistKey(forBrowseId: browseId) else { return nil }
            return EntityIdentifier(for: ListenifyArtist.self, identifier: key)
        case let .libraryCollection(title):
            return SiriOnscreenItem.album(title: title).entityIdentifier ?? SiriOnscreenItem.artist(name: title).entityIdentifier
        case let .radioStation(id):
            return EntityIdentifier(for: ListenifyRadioStation.self, identifier: id)
        }
    }
}

private struct SiriOnscreenEntityModifier: ViewModifier {
    let item: SiriOnscreenItem?

    func body(content: Content) -> some View {
        if #available(iOS 27.3, *), FeatureFlags.isEnabled(FeatureFlags.appIntents) {
            content.appEntityIdentifier(item?.entityIdentifier)
        } else {
            content
        }
    }
}

extension View {
    /// Associates the view with the App Entity it shows. Pass `nil` when the screen shows nothing specific.
    func siriOnscreenEntity(_ item: SiriOnscreenItem?) -> some View {
        modifier(SiriOnscreenEntityModifier(item: item))
    }
}
