# Adding Open Share to any app

Open Share works in any SwiftUI app. You create one `OpenShareManager`, connect it to your view
hierarchy, and give users an entry point. Every screen they see is Open Share's own.

## 1. Describe your library

Implement `OpenShareDestination` (catalog search, playlist creation, insertion). Implement
`OpenSharePlaylistLibrary` too if Sync, Merge, Export and the playlist tools should read your
playlists. See [Destination adapters](DestinationAdapters.md).

## 2. Create the manager and connect it

```swift
import OpenShare
import SwiftUI

@main
struct MyApp: App {
    @StateObject private var openShare = OpenShareManager(
        destination: MyLibraryAdapter(),
        accent: .pink,
        onOpenPlaylist: { id in Router.shared.openPlaylist(id) }
    )

    var body: some Scene {
        WindowGroup {
            ContentView()
                .openShare(openShare)
        }
    }
}
```

`OpenShareManager(destination:)` reads playlist links from every service Open Share knows
(`OpenShareProviders.all()`): Spotify, Apple Music, Deezer, YouTube, YouTube Music, and one
public-page reader for each service in `OpenShareServiceCatalog` (TIDAL, SoundCloud, Amazon Music,
Pandora, Bandcamp, Anghami, Qobuz, JioSaavn, NetEase, KKBOX, Melon, LINE MUSIC and more), followed by
the generic web reader that tries any other music service's share link.

`.openShare(_:)`:

- presents Open Share's screens when the manager asks;
- puts the manager in the environment as `\.openShare`;
- routes playlist links and playlist files opened with the app to the transfer screen
  (`handlesOpenURL: false` turns that off).

## 3. Give users a way in

```swift
OpenShareButton()                         // opens the Open Share Hub
OpenShareButton(opens: .transfer(.none))  // straight to a transfer

@Environment(\.openShare) private var openShare
openShare?.presentTransfer(.link(url.absoluteString))
openShare?.handle(text: sharedText)       // first playlist link in a message
```

Or embed the hub in your own navigation: `OpenShareHubView(configuration:)` has no navigation stack
of its own; `OpenShareHubSheet` wraps it for modal use.

## What the hub offers

| Area | Screens |
| --- | --- |
| Bring songs in | Transfer from a link, Batch Transfer (many links in a row), Paste Tracklist, Import File, clipboard link detection |
| Playlist tools | Insights, Find Duplicates, Smart Filters, Sort & Shuffle, Split, Compare, Share & QR (card image, QR code, text list), Link Inspector |
| Your library | Sync, Merge, Export (when the destination implements `OpenSharePlaylistLibrary`) |
| Your Open Share | Saved Links, History, Statistics, Supported Services, recent transfers |

Every tool reads its playlist from a link, a library playlist, a file or pasted text, and every result
is created in your library through the official transfer screen, so matching, verification and
reporting are the same as for any transfer.

## The interface is Open Share's

Open Share is free to use in any app, on one condition: users meet Open Share through its own
interface. This is enforced by the SDK, not only by policy:

- The only public views are `OpenShareHubView`/`OpenShareHubSheet`, `OpenShareTransferView`,
  `OpenShareHistoryView`, `OpenShareSyncView`, `OpenShareMergeView`, `OpenShareExportView` and
  `OpenShareButton`. Their screens, components and view models are internal, so they can't be
  rebuilt, embedded piecemeal, restyled or reordered.
- The transfer engine and its state are `package`-level: an app can't start, step or edit a transfer.
- The public headless transfer calls (`OpenShareClient.transfer`, `startTransfer`, `resumeTransfer`,
  `transferNextBatch`) refuse to run inside an app or app extension
  (`OpenShareIntegrationGuard`): they are for command-line tools, automation and tests.
- `OpenShareConfiguration` accepts an accent colour and switches for optional actions — no custom
  screens, navigation, themes or strings.

See [Integration policy](IntegrationPolicy.md).
