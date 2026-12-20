import SwiftUI

extension WhatsNewAnnouncement {
    static let search = WhatsNewAnnouncement(
        id: "search-rebuilt-2",
        lead: String(localized: "What's New with"),
        highlight: String(localized: "Search"),
        features: [
            Feature(
                systemImage: "hammer.fill",
                title: String(localized: "Rebuilt from the ground up"),
                detail: String(localized: "Search runs on a new engine written for Listenify. It reads what you typed, works out what you mean, and ranks every result itself.")
            ),
            Feature(
                systemImage: "scope",
                title: String(localized: "The Top Result is what you asked for"),
                detail: String(localized: "Type an artist, a song, an album, or a title with its artist, and that exact match comes first. Popularity and your history never push it down.")
            ),
            Feature(
                systemImage: "brain.head.profile",
                title: String(localized: "It learns how you search"),
                detail: String(localized: "When you pick a result, Search remembers it for that search on this device, so next time it is the Top Result, even from the first few letters.")
            ),
            Feature(
                systemImage: "character.cursor.ibeam",
                title: String(localized: "Typos are fine"),
                detail: String(localized: "Misspelled names and titles still find the right music, with a “Did you mean” when Search had to guess.")
            ),
            Feature(
                systemImage: "bolt.horizontal.fill",
                title: String(localized: "Your library first, even offline"),
                detail: String(localized: "A search index on your device finds your songs, downloads and playlists instantly, with or without a connection.")
            ),
            Feature(
                systemImage: "line.3.horizontal.decrease.circle.fill",
                title: String(localized: "Filters and lyrics"),
                detail: String(localized: "Narrow results to Songs, Artists, Albums, Playlists, Radio or Lyrics. Lyrics search covers songs whose lyrics you already have.")
            ),
            Feature(
                systemImage: "slider.horizontal.3",
                title: String(localized: "Power filters"),
                detail: String(localized: "Type artist:, album:, year:, genre:, type: or is:liked / is:downloaded to narrow a search, and put a minus before a word to leave it out.")
            ),
            Feature(
                systemImage: "sparkle.magnifyingglass",
                title: String(localized: "Just results"),
                detail: String(localized: "Recommendation shelves are gone from Search. Mood Stations, mixes and Rediscover now live under Browse.")
            )
        ]
    )

    static let nowPlaying = WhatsNewAnnouncement(
        id: "now-playing-3",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Now Playing"),
        features: [
            Feature(
                systemImage: "hand.tap.fill",
                title: String(localized: "Tap the title or artist"),
                detail: String(localized: "A small sheet takes you to the album or single, or to any artist on the song. Back returns you to where you were.")
            ),
            Feature(
                systemImage: "person.2.wave.2.fill",
                title: String(localized: "Everyone on the track"),
                detail: String(localized: "Featured artists are shown next to the main artist, not left out.")
            ),
            Feature(
                systemImage: "arrow.triangle.merge",
                title: String(localized: "AutoMix blends both songs"),
                detail: String(localized: "The next song fades in under the current one, and songs with a silent ending no longer skip ahead.")
            ),
            Feature(
                .internal(.dj),
                title: String(localized: "DJ, one tap away"),
                detail: String(localized: "While the DJ is on, its button sits next to Queue.")
            ),
            Feature(
                .internal(.bluetooth),
                title: String(localized: "See where it's playing"),
                detail: String(localized: "The output button shows Bluetooth or CarPlay when that is where the music goes.")
            )
        ]
    )

    static let lyrics = WhatsNewAnnouncement(
        id: "lyrics-explain-2",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Lyrics"),
        features: [
            Feature(
                .internal(.explainLyrics),
                title: String(localized: "Explain Lyrics"),
                detail: String(localized: "Apple Intelligence reads the lyrics on your device and tells you what the song is about, its mood, its themes and what key lines mean.")
            ),
            Feature(
                systemImage: "translate",
                title: String(localized: "Understands other languages"),
                detail: String(localized: "When a translation is showing, the explanation uses both the original words and the translation.")
            ),
            Feature(
                systemImage: "list.bullet.rectangle.portrait.fill",
                title: String(localized: "Much more detail"),
                detail: String(localized: "See how the song unfolds, who is speaking, its imagery and its takeaway. It is also in the player's More menu.")
            ),
            Feature(
                systemImage: "lock.shield.fill",
                title: String(localized: "Private and honest"),
                detail: String(localized: "Nothing leaves your device. An explanation is an interpretation of the words and can be wrong.")
            )
        ]
    )

    static let appIcons = WhatsNewAnnouncement(
        id: "app-icons-2",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Appearance"),
        features: [
            Feature(
                systemImage: "app.gift.fill",
                title: String(localized: "More Listenify icons"),
                detail: String(localized: "Pick from the Listenify collection, or open Legacy for the original app icons.")
            ),
            Feature(
                systemImage: "circle.lefthalf.filled",
                title: String(localized: "Every icon follows your Home Screen"),
                detail: String(localized: "All icons, including the legacy ones, now have dark and tinted versions, which iOS also uses for its clear look.")
            )
        ]
    )

    static let soundQuality = WhatsNewAnnouncement(
        id: "sound-quality-1",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Playback"),
        features: [
            Feature(
                .internal(.lossless),
                title: String(localized: "Sound Quality at a glance"),
                detail: String(localized: "Lossless, Dolby Atmos and Spatial Audio each have their own symbol, with a status line that only says active when it really is.")
            ),
            Feature(
                .internal(.hearingWarning),
                title: String(localized: "UltraLoud reminder"),
                detail: String(localized: "When UltraLoud is on, Listenify reminds you that long, loud listening can damage your hearing.")
            ),
            Feature(
                systemImage: "arrow.triangle.merge",
                title: String(localized: "Smoother AutoMix"),
                detail: String(localized: "Both songs are audible through the blend, including when the next song is streamed.")
            )
        ]
    )

    static let performance = WhatsNewAnnouncement(
        id: "performance-1",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Performance"),
        features: [
            Feature(
                systemImage: "gauge.with.dots.needle.67percent",
                title: String(localized: "See how Listenify runs"),
                detail: String(localized: "This page shows how the app is doing on this device, using real measurements only.")
            ),
            Feature(
                systemImage: "thermometer.medium",
                title: String(localized: "It backs off when your device is busy"),
                detail: String(localized: "Heat, Low Power Mode and low memory pause optional work. Playback always comes first.")
            )
        ]
    )

    static let rewind = WhatsNewAnnouncement(
        id: "rewind-2",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Rewind"),
        features: [
            Feature(
                .internal(.rewind),
                title: String(localized: "A cleaner Rewind"),
                detail: String(localized: "Your listening statistics are laid out with less clutter, under a new Rewind symbol.")
            ),
            Feature(
                systemImage: "checkmark.seal.fill",
                title: String(localized: "Only what you really played"),
                detail: String(localized: "Every number comes from your own listening. Nothing is estimated.")
            )
        ]
    )

    static let library = WhatsNewAnnouncement(
        id: "library-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "Your Library"),
        features: [
            Feature(
                systemImage: "square.stack.3d.up.fill",
                title: String(localized: "Everything in one place"),
                detail: String(localized: "Switch between Playlists, Liked Songs, Songs, Albums, Artists, Downloads, Recents and Rewind with the chips at the top.")
            ),
            Feature(
                .internal(.musicSparkles),
                title: String(localized: "Generate Playlist"),
                detail: String(localized: "Describe what you want to hear and Listenify builds a playlist from songs it actually finds.")
            ),
            Feature(
                .internal(.dj),
                title: String(localized: "DJ at the top of Playlists"),
                detail: String(localized: "Turn the DJ on with one tap. Change It Up starts a new direction; End stops it.")
            ),
            Feature(
                systemImage: "person.2.wave.2.fill",
                title: String(localized: "All the artists on a song"),
                detail: String(localized: "Rows now show featured artists too. Listenify fills them in as songs appear.")
            ),
            Feature(
                systemImage: "square.and.arrow.down.fill",
                title: String(localized: "Bring your own files"),
                detail: String(localized: "Import audio, MP4 or MOV video and ZIP archives from the Imported page.")
            )
        ]
    )

    static let dj = WhatsNewAnnouncement(
        id: "dj-welcome-1",
        lead: String(localized: "Meet the"),
        highlight: String(localized: "DJ"),
        features: [
            Feature(
                .internal(.dj),
                title: String(localized: "A session that keeps going"),
                detail: String(localized: "The DJ picks a direction and keeps the queue filled. Every song is found in the catalogue or your library before it is queued.")
            ),
            Feature(
                systemImage: "arrow.triangle.2.circlepath",
                title: String(localized: "Change It Up"),
                detail: String(localized: "Ask for a new direction and a new queue whenever you like.")
            ),
            Feature(
                systemImage: "waveform",
                title: String(localized: "It can speak"),
                detail: String(localized: "With DJ Voice on, the DJ talks between songs, and a live indicator shows when it is speaking.")
            )
        ]
    )

    static let sing = WhatsNewAnnouncement(
        id: "sing-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "Sing"),
        features: [
            Feature(
                .internal(.sing),
                title: String(localized: "Turn the vocals down"),
                detail: String(localized: "Sing separates the voice from the music on your device, so you can lower or mute the singer and sing along.")
            ),
            Feature(
                systemImage: "arrow.down.circle.fill",
                title: String(localized: "Works with downloaded songs"),
                detail: String(localized: "Separation needs the audio file, so play a downloaded song and open the lyrics.")
            ),
            Feature(
                systemImage: "bolt.slash.fill",
                title: String(localized: "Only when you ask"),
                detail: String(localized: "Nothing is processed until you turn Sing on.")
            )
        ]
    )

    static let videoSing = WhatsNewAnnouncement(
        id: "video-sing-1",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Video Sing"),
        features: [
            Feature(
                .internal(.videoSing),
                title: String(localized: "Sing on camera"),
                detail: String(localized: "When Sing is on for the playing song, a new camera button appears in Lyrics next to the Sing control.")
            ),
            Feature(
                systemImage: "camera.fill",
                title: String(localized: "Front camera with the lyrics"),
                detail: String(localized: "The front camera fills the screen while the song title, the artist and the timed lyrics sit over the lower half and follow the music.")
            ),
            Feature(
                systemImage: "square.and.arrow.down.fill",
                title: String(localized: "Saved with the lyrics"),
                detail: String(localized: "Tap record to film yourself singing with your voice. Tap stop and Listenify burns the same lyrics and song overlay into the video and saves it to your photo library.")
            )
        ]
    )

    static let radio = WhatsNewAnnouncement(
        id: "radio-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "Radio"),
        features: [
            Feature(
                systemImage: "dot.radiowaves.left.and.right",
                title: String(localized: "Live stations from around the world"),
                detail: String(localized: "Browse by genre, country or language, or search for a station by name.")
            ),
            Feature(
                systemImage: "magnifyingglass",
                title: String(localized: "Stations in Search"),
                detail: String(localized: "Pick the Radio filter in Search to find stations there too.")
            )
        ]
    )

    static let social = WhatsNewAnnouncement(
        id: "social-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "Social"),
        features: [
            Feature(
                .internal(.social),
                title: String(localized: "Listen with friends"),
                detail: String(localized: "Add friends, share playlists and listen together in a shared session.")
            ),
            Feature(
                systemImage: "dot.radiowaves.left.and.right",
                title: String(localized: "Music Drop"),
                detail: String(localized: "Send a song to someone nearby over your local network.")
            ),
            Feature(
                .internal(.account),
                title: String(localized: "Uses your Listenify account"),
                detail: String(localized: "Social features need you to be signed in. Your local library works without an account.")
            )
        ]
    )

    static let autoMix = WhatsNewAnnouncement(
        id: "automix-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "AutoMix"),
        features: [
            Feature(
                systemImage: "arrow.triangle.merge",
                title: String(localized: "Songs blend into each other"),
                detail: String(localized: "The next song fades in while the current one fades out, so you hear both through the transition.")
            ),
            Feature(
                systemImage: "waveform.badge.magnifyingglass",
                title: String(localized: "Smarter with downloaded songs"),
                detail: String(localized: "For downloads, AutoMix can skip silence, land on a beat and match loudness.")
            ),
            Feature(
                systemImage: "slider.horizontal.below.square.and.square.filled",
                title: String(localized: "Make it yours"),
                detail: String(localized: "Choose the length, the curves and a preset, or save a transition for one pair of songs.")
            )
        ]
    )

    static let transfer = WhatsNewAnnouncement(
        id: "transfer-welcome-1",
        lead: String(localized: "Welcome to"),
        highlight: String(localized: "Transfer"),
        features: [
            Feature(
                systemImage: "arrow.left.arrow.right.circle.fill",
                title: String(localized: "Bring playlists with you"),
                detail: String(localized: "Paste a playlist link from another music service and Listenify matches the songs.")
            ),
            Feature(
                systemImage: "checklist",
                title: String(localized: "Nothing is swapped silently"),
                detail: String(localized: "Songs that can't be matched are reported, never replaced with something else.")
            )
        ]
    )

    static let settings = WhatsNewAnnouncement(
        id: "settings-welcome-1",
        lead: String(localized: "What's New in"),
        highlight: String(localized: "Settings"),
        features: [
            Feature(
                systemImage: "sparkles.rectangle.stack",
                title: String(localized: "Show Welcome Views"),
                detail: String(localized: "Bring back every What's New view, as if you had never seen them.")
            ),
            Feature(
                .internal(.privacy),
                title: String(localized: "Privacy, Performance and Playback"),
                detail: String(localized: "Clearer pages with their own symbols, including Lossless, Dolby Atmos and Spatial Audio.")
            )
        ]
    )
}
