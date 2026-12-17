import Foundation

/// Shared vocabulary for moods, genres, activities and energy. Kept in one
/// place so the intent parser, semantic analyzer and ranker agree on what a
/// word means. Everything here is a soft signal — never a hard constraint.
public enum MIELexicon {
    /// Canonical mood → normalized form.
    public static let moods: [String: String] = {
        var map: [String: String] = [:]
        let groups: [(canonical: String, words: [String])] = [
            ("happy", ["happy", "happiness", "joyful", "joy", "cheerful", "upbeat", "feel good", "feelgood", "glad"]),
            ("sad", ["sad", "sadness", "melancholy", "melancholic", "heartbreak", "heartbroken", "crying", "tears", "downer", "blue", "breakup", "break up", "broken heart"]),
            ("chill", ["chill", "chilled", "chillout", "relaxing", "relax", "relaxed", "laid back", "laidback", "easygoing", "mellow", "soothing", "calm"]),
            ("energetic", ["energetic", "energy", "hype", "hyped", "pumped", "pumping", "adrenaline", "intense", "aggressive", "hard", "driving", "surge"]),
            ("romantic", ["romantic", "romance", "love", "loving", "heartfelt", "intimate", "date night", "valentine", "valentines", "valentine's", "valentines day", "valentine day"]),
            ("dreamy", ["dreamy", "dream", "ethereal", "floaty", "weightless", "ambient", "atmospheric", "hazy", "spacey"]),
            ("dark", ["dark", "brooding", "moody", "noir", "gloomy", "occult", "sinister", "edgy", "angsty"]),
            ("uplifting", ["uplifting", "inspiring", "hopeful", "empowering", "triumphant", "soaring", "anthemic", "motivational"]),
            ("nostalgic", ["nostalgic", "nostalgia", "throwback", "retro", "old school", "y2k", "childhood", "memories", "memory"]),
            ("peaceful", ["peaceful", "serene", "tranquil", "gentle", "soft", "quiet", "pastoral", "meditative"]),
            ("intense", ["intense", "heavy", "brutal", "ferocious", "wild", "savage", "volatile", "fierce"]),
            ("emotional", ["emotional", "moving", "touching", "poignant", "soulful", "heartfelt", "raw"]),
            ("groovy", ["groovy", "funky", "groove", "swag", "swaggy", "bounce", "bouncy", "booty"]),
            ("focused", ["focused", "focus", "concentration", "study", "studying", "work", "productivity", "deep work"]),
            ("party", ["party", "club", "rave", "festival", "dancefloor", "turn up", "turnup", "celebration"]),
            ("romanticEvening", ["date", "anniversary", "slow dance"]),
            ("rainy", ["rainy", "rain", "stormy", "drizzly", "wet", "thunderstorm"]),
            ("summer", ["summer", "sunny", "beach", "vacation", "sunshine", "tropical", "bbq", "barbecue"]),
            ("winter", ["winter", "snowy", "snow", "christmas", "holiday", "cozy", "crisp"]),
            ("lateNight", ["late night", "latenight", "midnight", "night drive", "nocturnal", "after hours", "2am", "3am", "insomnia"]),
            ("morning", ["morning", "breakfast", "sunrise", "brunch", "coffee"]),
            ("motivational", ["motivational", "grind", "hustle", "determined", "winning"]),
            ("sadHappy", ["bittersweet", "melancholy", "emo"]),
        ]
        for group in groups {
            for word in group.words { map[word] = group.canonical }
        }
        return map
    }()

    /// Canonical genre → aliases.
    public static let genres: [String: String] = {
        var map: [String: String] = [:]
        let groups: [(canonical: String, words: [String])] = [
            ("pop", ["pop", "pops", "top 40", "mainstream pop"]),
            ("hip-hop", ["hip hop", "hip-hop", "hiphop", "rap", "rapper", "trap", "drill", "boom bap", "boom-bap"]),
            ("r&b", ["r&b", "rnb", "rhythm and blues", "soul", "neo soul", "neosoul"]),
            ("rock", ["rock", "classic rock", "hard rock", "arena rock", "rock ballad"]),
            ("indie", ["indie", "indie pop", "indie rock", "bedroom pop", "dream pop", "indie folk"]),
            ("alternative", ["alternative", "alt rock", "alt-rock", "alt", "indie alternative"]),
            ("electronic", ["electronic", "edm", "electronica", "electro"]),
            ("dance", ["dance", "club", "club music", "house", "deep house", "tech house", "techno", "trance", "dubstep", "drum and bass", "dnb", "garage", "disco", "nu disco", "freestyle"]),
            ("latin", ["latin", "latin pop", "reggaeton", "reggaetón", "salsa", "bachata", "cumbia", "bossa nova", "latin trap", "urbano"]),
            ("k-pop", ["k-pop", "kpop", "k pop", "korean pop", "korean"]),
            ("country", ["country", "country pop", "americana", "folk country"]),
            ("jazz", ["jazz", "smooth jazz", "nu jazz", "jazz hop", "jazzhop", "bebop", "lounge jazz"]),
            ("classical", ["classical", "orchestral", "symphony", "neo classical", "piano", "ambient classical"]),
            ("metal", ["metal", "heavy metal", "death metal", "black metal", "metalcore", "hardcore", "grindcore"]),
            ("punk", ["punk", "punk rock", "pop punk", "skate punk", "emo", "screamo"]),
            ("folk", ["folk", "folk rock", "americana folk", "singer songwriter", "acoustic folk"]),
            ("funk", ["funk", "funky", "disco funk", "psy funk", "nu funk"]),
            ("afrobeats", ["afrobeats", "afrobeat", "afro pop", "afropop", "amapiano", "highlife"]),
            ("lo-fi", ["lo-fi", "lofi", "low fi", "chillhop", "chill hop", "study beats", "beats to relax"]),
            ("blues", ["blues", "blues rock", "delta blues", "soul blues"]),
            ("reggae", ["reggae", "dancehall", "ska", "roots reggae", "dub"]),
            ("soundtrack", ["soundtrack", "score", "film score", "movie soundtrack", "tv soundtrack", "ost"]),
            ("synthwave", ["synthwave", "retrowave", "vaporwave", "future funk", "phonk", "drift phonk"]),
            ("gospel", ["gospel", "church", "hymn", "spiritual"]),
            ("world", ["world", "world music", "bollywood", "desi", "regional", "ethnic"]),
            ("j-pop", ["j-pop", "jpop", "japanese pop", "anime", "anime song", "anisong"]),
            ("latinPop", ["latin pop", "spanish pop", "tropical house", "latin house"]),
        ]
        for group in groups {
            for word in group.words { map[word] = group.canonical }
        }
        return map
    }()

    /// Canonical activity → aliases.
    public static let activities: [String: String] = {
        var map: [String: String] = [:]
        let groups: [(canonical: String, words: [String])] = [
            ("workout", ["workout", "gym", "lifting", "exercise", "training", "cardio", "crossfit", " HIIT ", "hiit"]),
            ("running", ["running", "run", "jogging", "jog", "marathon", "sprint"]),
            ("focus", ["focus", "studying", "study", "work", "working", "deep work", "productivity", "concentration", "coding", "coding session"]),
            ("party", ["party", "partying", "club", "rave", "festival", "pre game", "pregame", "celebration", "birthday", "house party"]),
            ("driving", ["driving", "drive", "road trip", "highway", "commute", "traffic", "night drive", "car ride", "behind the wheel"]),
            ("commute", ["commute", "commuting", "subway", "train ride", "bus ride", "morning commute"]),
            ("cooking", ["cooking", "baking", "kitchen", "dinner", "meal prep"]),
            ("gaming", ["gaming", "game", "video game", "esports", "streaming"]),
            ("sleep", ["sleep", "sleeping", "bedtime", "falling asleep", "insomnia", "lullaby", "wind down", "wind-down"]),
            ("yoga", ["yoga", "meditation", "stretching", "pilates", "spa"]),
            ("dancing", ["dancing", "dance", "dance party", "club dancing", "swing dancing"]),
            ("chore", ["chores", "cleaning", "doing chores", "laundry", "errands"]),
            ("vacation", ["vacation", "holiday", "beach", "resort", "island", "getaway", "roadtrip"]),
            ("romance", ["date", "date night", "anniversary", "romantic evening", "candlelight"]),
            ("rain", ["rain", "rainy", "storm", "thunderstorm", "rainy day", "drizzle", "umbrella"]),
            ("morning", ["morning", "wake up", "sunrise", "breakfast", "coffee", "brunch"]),
            ("evening", ["evening", "sunset", "dusk", "after work", "golden hour"]),
            ("lateNight", ["late night", "latenight", "midnight", "2am", "3am", "night owl", "after hours"]),
            ("work", ["work", "working", "office", "corporate", "cubicle", "shift"]),
            ("reading", ["reading", "read", "book", "study session"]),
            ("shower", ["shower", "bath", "bathroom"]),
        ]
        for group in groups {
            for word in group.words { map[word.trimmingCharacters(in: .whitespaces)] = group.canonical }
        }
        return map
    }()

    /// Languages the catalogue metadata can plausibly describe.
    public static let languages: [String: String] = {
        var map: [String: String] = [:]
        let groups: [(canonical: String, words: [String])] = [
            ("English", ["english", "en"]),
            ("Spanish", ["spanish", "español", "espanol", "castilian"]),
            ("Portuguese", ["portuguese", "português", "portugues", "brazilian", "brasil", "brazil"]),
            ("French", ["french", "français", "francais"]),
            ("German", ["german", "deutsch"]),
            ("Italian", ["italian", "italiano"]),
            ("Korean", ["korean", "k-pop", "kpop"]),
            ("Japanese", ["japanese", "nihongo", "j-pop", "jpop"]),
            ("Mandarin", ["mandarin", "chinese", "mandopop", "c-pop"]),
            ("Hindi", ["hindi", "bollywood", "desi"]),
            ("Arabic", ["arabic", "arab"]),
            ("Turkish", ["turkish", "türkçe", "turkce"]),
            ("Russian", ["russian"]),
            ("Instrumental", ["instrumental", "no vocals", "wordless"]),
            ("Swedish", ["swedish", "swedish pop"]),
            ("Dutch", ["dutch"]),
            ("Polish", ["polish"]),
            ("Thai", ["thai"]),
            ("Vietnamese", ["vietnamese"]),
            ("Indonesian", ["indonesian"]),
        ]
        for group in groups {
            for word in group.words { map[word] = group.canonical }
        }
        return map
    }()

    /// Words that never identify an artist on their own.
    public static let artistStopwords: Set<String> = {
        let words = """
        a an the and or but if then else when while for to of in on at by with without from into over under
        songs song tracks track music playlist mix mixes make me my i you your we us it its this that these those
        some any all every each much many more most less least few several new old recent latest popular famous
        best greatest top hits classics classic essentials essential vibe vibes mood moods genre genres style
        artist artists band bands singer singers rapper producer producers featuring feat ft featuring
        album albums ep single singles record records release released original covers cover live acoustic
        clean explicit radio edit version remix remixes slowed sped reverb karaoke instrumental vocals
        happy sad chill relaxing energetic workout party driving focus sleep romantic dreamy dark uplifting
        nostalgic peaceful intense emotional groovy jazz pop rock hip hop r&b latin country metal punk folk
        electronic dance house techno classical soul funk blues reggae soundtrack k-pop afrobeats lo-fi
        morning evening night afternoon weekend weekday summer winter spring fall rain rainy snow beach
        workout running gym study school work office driving commute cooking gaming yoga dance party
        want need like love hate please give find show play listen hearing heard play played plays
        haven't hasn't never already still just only even really very too so such own same other another
        please thanks thank sorry ok okay yeah yes no not don't doesnt didn't is are was were be been being
        can could should would will shall may might must do does did done have has having get got make made
        take took give gave come came go went see saw know knew think thought say said tell told ask asked
        feel feels feeling look looks looking want wanted need needed like liked love loved hate hated
        bpm tempo beats beat rhythm key loudness volume energy vibe sound sounds sounding acoustic electric
        electric guitar drums bass piano vocals synth synths keyboard orchestra strings brass woodwind
        percussion hi-hat snare kick drop build drop chorus verse bridge intro outro hook melody harmonies
        lyrics lyric poetic storytelling story vibe aesthetic mood atmosphere texture production mixing
        mastering engineer label signed unsigned independent major indie major-label underground mainstream
        viral trending tiktok spotify apple music youtube music amazon apple tidal deezer pandora soundcloud
        bandcamp vinyl cassette cd mp3 flac wav hi-res lossless lossy bitrate sample rate
        """.split(whereSeparator: { $0 == "\n" || $0 == " " || $0 == "\t" }).map(String.init)
        return Set(words.map { $0.lowercased() })
    }()

    /// Multi-word mood phrases matched before single words.
    public static func moodPhrases(in lower: String) -> [(phrase: String, canonical: String)] {
        var found: [(String, String)] = []
        for (alias, canonical) in moods where alias.contains(" ") {
            if lower.contains(alias) {
                found.append((alias, canonical))
            }
        }
        return found.sorted { $0.0.count > $1.0.count }
    }
}
