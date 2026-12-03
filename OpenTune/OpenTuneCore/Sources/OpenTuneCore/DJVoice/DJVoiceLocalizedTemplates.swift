import Foundation

// MARK: - Localized DJ voice templates
//
// One complete template table per catalog language, keyed by BCP 47 tag.
// Every sentence shape `DJVoiceScriptGenerator` builds has one entry in
// every language: greeting by hour, session intro, song intro lead, artist
// discovery, favorite song, late-night, energetic/relaxed transition, song
// transition, genre switch, session summary, memory sentences, and thanks.
// Placeholders (`{song}`, `{mode}`, `{count}`, `{elapsed}`, `{artist1}`,
// `{artist2}`, `{fromSong}`, `{toSong}`, `{fromGenre}`, `{toGenre}`,
// `{title}`, `{artist}`, `{album}`, `{year}`, `{greeting}`) are filled
// from the same inputs the English builders use: the song line, the
// listening mode, Music Memory aggregates, and the hour of day.
//
// These are genuine templates written in each language — not machine
// translations of the English ones. No translation service exists
// on-device for this, and none is called: the tables below are the
// localization. They stay factually neutral (no invented stats) and
// structurally parallel to the English templates.
//
// Two inputs are deliberately NOT templated here and are omitted from
// non-English scripts instead of being substituted in English (see
// `DJVoiceScriptGenerator`): the pick's reason text and
// `DJEngine.elapsedText`, both of which are generated in English by
// `DJEngine`. Localizing those inputs belongs to the engine, not to this
// table — a non-English script never speaks English words through a
// non-English voice. Elapsed durations are recomputed from the raw dates
// with the per-language unit templates below, so memory sentences stay
// localized. Song titles, artist names, album names and genre names are
// data, not template text, and pass through unchanged in every language.
//
// No user-facing string here names the model.

public struct DJVoiceLanguageTemplates: Sendable {
    public var greetingMorning: String
    public var greetingAfternoon: String
    public var greetingEvening: String
    public var sessionIntroEnergetic: String
    public var sessionIntroRelaxed: String
    public var sessionIntroRadio: String
    public var sessionIntroHumorous: String
    public var sessionIntroDefault: String
    public var sessionMode: String
    public var sessionArtistsTwo: String
    public var sessionArtistsOne: String
    public var songIntroEnergetic: String
    public var songIntroRelaxed: String
    public var songIntroRadio: String
    public var songIntroMinimal: String
    public var songIntroHumorous: String
    public var songIntroDiscoveryNew: String
    public var songIntroDiscovery: String
    public var songIntroDefault: String
    public var discoveryNewEnergetic: String
    public var discoveryNewDiscovery: String
    public var discoveryNewMinimal: String
    public var discoveryNewDefault: String
    public var discoveryKnown: String
    public var favoriteElapsedEnergetic: String
    public var favoriteElapsedMinimal: String
    public var favoriteElapsedDefault: String
    public var favoriteNoHistory: String
    public var memoryLiked: String
    public var memoryCompletions: String
    public var memoryLastPlayed: String
    public var memoryPlays: String
    public var elapsedDaySingular: String
    public var elapsedDayPlural: String
    public var elapsedWeekSingular: String
    public var elapsedWeekPlural: String
    public var elapsedMonthSingular: String
    public var elapsedMonthPlural: String
    public var elapsedOverAYear: String
    public var elapsedYearSingular: String
    public var elapsedYearPlural: String
    public var lateNightLate: String
    public var lateNightDay: String
    public var transitionEnergeticMinimal: String
    public var transitionEnergeticRadio: String
    public var transitionEnergeticDefault: String
    public var transitionRelaxedMinimal: String
    public var transitionRelaxedRadio: String
    public var transitionRelaxedDefault: String
    public var songTransitionFromTo: String
    public var songTransitionGenre: String
    public var songTransitionNext: String
    public var summaryWrap: String
    public var summaryPlays: String
    public var summaryThanksRadio: String
    public var summaryThanks: String
    public var defaultPreview: String
    public var previewSongIntro: String
    public var previewArtistDiscovery: String
    public var previewFavorite: String
    public var previewLateNightLate: String
    public var previewLateNightDay: String
    public var previewEnergetic: String
    public var previewRelaxed: String
    public var previewTransition: String
    public var previewSummary: String
    public var songLineBase: String
    public var songLineAlbumYear: String
    public var songLineAlbum: String
    public var songLineYear: String
    /// Localized mode names, keyed by `DJListeningMode.rawValue`.
    public var modeTitles: [String: String]
    /// Sentence terminator appended by the generator: "." everywhere
    /// except Japanese and Mandarin, which use "。".
    public var terminator: String

    /// Every template string in the table, for completeness checks: no
    /// entry may be empty, and no entry may name the model.
    public var allTemplateStrings: [String] {
        [
            greetingMorning, greetingAfternoon, greetingEvening,
            sessionIntroEnergetic, sessionIntroRelaxed, sessionIntroRadio, sessionIntroHumorous, sessionIntroDefault,
            sessionMode, sessionArtistsTwo, sessionArtistsOne,
            songIntroEnergetic, songIntroRelaxed, songIntroRadio, songIntroMinimal, songIntroHumorous,
            songIntroDiscoveryNew, songIntroDiscovery, songIntroDefault,
            discoveryNewEnergetic, discoveryNewDiscovery, discoveryNewMinimal, discoveryNewDefault, discoveryKnown,
            favoriteElapsedEnergetic, favoriteElapsedMinimal, favoriteElapsedDefault, favoriteNoHistory,
            memoryLiked, memoryCompletions, memoryLastPlayed, memoryPlays,
            elapsedDaySingular, elapsedDayPlural, elapsedWeekSingular, elapsedWeekPlural,
            elapsedMonthSingular, elapsedMonthPlural, elapsedOverAYear, elapsedYearSingular, elapsedYearPlural,
            lateNightLate, lateNightDay,
            transitionEnergeticMinimal, transitionEnergeticRadio, transitionEnergeticDefault,
            transitionRelaxedMinimal, transitionRelaxedRadio, transitionRelaxedDefault,
            songTransitionFromTo, songTransitionGenre, songTransitionNext,
            summaryWrap, summaryPlays, summaryThanksRadio, summaryThanks,
            defaultPreview, previewSongIntro, previewArtistDiscovery, previewFavorite,
            previewLateNightLate, previewLateNightDay, previewEnergetic, previewRelaxed, previewTransition, previewSummary,
            songLineBase, songLineAlbumYear, songLineAlbum, songLineYear,
        ] + modeTitles.values.sorted()
    }

    public func greeting(forHour hour: Int) -> String {
        switch hour {
        case 5..<12: return greetingMorning
        case 12..<17: return greetingAfternoon
        default: return greetingEvening
        }
    }

    /// Localized elapsed duration for a whole-day count, using the same
    /// buckets as `DJEngine.elapsedText`: days under two weeks, weeks
    /// under two months, months under a year, then years.
    public func elapsedText(days: Int) -> String {
        let count = max(0, days)
        if count < 14 {
            return Self.formatted(count == 1 ? elapsedDaySingular : elapsedDayPlural, ["count": "\(count)"])
        }
        if count < 60 {
            let weeks = count / 7
            return Self.formatted(weeks == 1 ? elapsedWeekSingular : elapsedWeekPlural, ["count": "\(weeks)"])
        }
        if count < 365 {
            let months = count / 30
            return Self.formatted(months == 1 ? elapsedMonthSingular : elapsedMonthPlural, ["count": "\(months)"])
        }
        if count < 730 { return elapsedOverAYear }
        let years = count / 365
        return Self.formatted(years == 1 ? elapsedYearSingular : elapsedYearPlural, ["count": "\(years)"])
    }

    /// The localized name for a listening mode. Falls back to the
    /// mode's own title only when the table has no entry, which never
    /// happens for a complete table.
    public func modeTitle(for mode: DJListeningMode) -> String {
        modeTitles[mode.rawValue] ?? mode.title
    }

    /// Replaces `{key}` placeholders with the given values. Values are
    /// data (song titles, artist names, counts), never template text.
    public static func formatted(_ template: String, _ values: [String: String]) -> String {
        var result = template
        for (key, value) in values {
            result = result.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return result
    }
}

public enum DJVoiceLocalizedTemplates {
    /// The complete table for a catalog language, or `nil` for an
    /// unknown/unsupported tag. Never falls back to another language:
    /// a missing table means the generator stays silent.
    public static func templates(for language: String) -> DJVoiceLanguageTemplates? {
        switch language {
        case "en-US": return englishUS
        case "en-GB": return englishGB
        case "es-ES": return spanish
        case "fr-FR": return french
        case "hi-IN": return hindi
        case "it-IT": return italian
        case "ja-JP": return japanese
        case "zh-CN": return mandarin
        case "pt-BR": return portuguese
        default: return nil
        }
    }
}

// MARK: - English (v1 strings, verbatim)

extension DJVoiceLocalizedTemplates {
    static let englishUS = DJVoiceLanguageTemplates(
        greetingMorning: "Good morning",
        greetingAfternoon: "Good afternoon",
        greetingEvening: "Good evening",
        sessionIntroEnergetic: "{greeting} — let's get into it",
        sessionIntroRelaxed: "{greeting}. Let's take it easy",
        sessionIntroRadio: "{greeting}, and welcome to OpenTune",
        sessionIntroHumorous: "{greeting} — the DJ is in",
        sessionIntroDefault: "{greeting}, welcome back to OpenTune",
        sessionMode: "This is your {mode} session",
        sessionArtistsTwo: "With plenty from {artist1} and {artist2}",
        sessionArtistsOne: "With plenty from {artist1}",
        songIntroEnergetic: "Up next, let's go with {song}",
        songIntroRelaxed: "Up next, {song}",
        songIntroRadio: "Coming up, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "Here's {song}",
        songIntroDiscoveryNew: "Something new for you: {song}",
        songIntroDiscovery: "Up next is {song}",
        songIntroDefault: "Up next is {song}",
        discoveryNewEnergetic: "Here's a new one for you: {song}",
        discoveryNewDiscovery: "You haven't heard this artist before — {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "Something you haven't heard before: {song}",
        discoveryKnown: "Up next is {song}",
        favoriteElapsedEnergetic: "Back to a favorite: {song} — not played in {elapsed}",
        favoriteElapsedMinimal: "{song} — not played in {elapsed}",
        favoriteElapsedDefault: "Here's a favorite you haven't played in {elapsed}: {song}",
        favoriteNoHistory: "Here's one of your favorites: {song}",
        memoryLiked: "You liked this one",
        memoryCompletions: "You have played this one through {count} times",
        memoryLastPlayed: "You last played this {elapsed} ago",
        memoryPlays: "You have played this {count} times",
        elapsedDaySingular: "{count} day",
        elapsedDayPlural: "{count} days",
        elapsedWeekSingular: "{count} week",
        elapsedWeekPlural: "{count} weeks",
        elapsedMonthSingular: "{count} month",
        elapsedMonthPlural: "{count} months",
        elapsedOverAYear: "over a year",
        elapsedYearSingular: "{count} year",
        elapsedYearPlural: "{count} years",
        lateNightLate: "It's late, so let's keep this one mellow",
        lateNightDay: "Winding down with {song}",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "Turning it up with {song}",
        transitionEnergeticDefault: "Picking up the energy with {song}",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "Easing into {song}",
        transitionRelaxedDefault: "Easing into something calmer with {song}",
        songTransitionFromTo: "From {fromSong} to {toSong}",
        songTransitionGenre: "Switching from {fromGenre} to {toGenre}",
        songTransitionNext: "Moving on to {toSong}",
        summaryWrap: "That wraps up your {mode} session",
        summaryPlays: "You have {count} plays in your history so far",
        summaryThanksRadio: "Thanks for listening to OpenTune",
        summaryThanks: "Thanks for listening",
        defaultPreview: "Hey, welcome back to OpenTune. I've put together some music I think you're going to enjoy. Let's get into it.",
        previewSongIntro: "Up next is a song picked for you.",
        previewArtistDiscovery: "Here's an artist you haven't heard before.",
        previewFavorite: "Here's one of your favorites.",
        previewLateNightLate: "It's late, so let's keep this one mellow.",
        previewLateNightDay: "Winding down with something mellow.",
        previewEnergetic: "Picking up the energy from here.",
        previewRelaxed: "Easing into something calmer.",
        previewTransition: "Moving on to the next song.",
        previewSummary: "That wraps up your session. Thanks for listening.",
        songLineBase: "“{title}” by {artist}",
        songLineAlbumYear: "“{title}” by {artist}, from {album} ({year})",
        songLineAlbum: "“{title}” by {artist}, from {album}",
        songLineYear: "“{title}” by {artist} ({year})",
        modeTitles: [
            "forYou": "For You", "discover": "Discover", "favorites": "Favorites", "rediscover": "Rediscover",
            "mix": "Mix", "mood": "Mood", "similar": "Similar", "energy": "Energy", "chill": "Chill",
            "focus": "Focus", "throwback": "Throwback", "surprise": "Surprise", "custom": "Custom",
        ],
        terminator: "."
    )

    /// British English uses the same templates as American English.
    static let englishGB = englishUS

    // MARK: - Spanish

    static let spanish = DJVoiceLanguageTemplates(
        greetingMorning: "Buenos días",
        greetingAfternoon: "Buenas tardes",
        greetingEvening: "Buenas noches",
        sessionIntroEnergetic: "{greeting}. Vamos a por ello",
        sessionIntroRelaxed: "{greeting}. Vamos con calma",
        sessionIntroRadio: "{greeting}, te doy la bienvenida a OpenTune",
        sessionIntroHumorous: "{greeting}. El DJ ya está aquí",
        sessionIntroDefault: "{greeting}, de nuevo en OpenTune",
        sessionMode: "Esta es tu sesión de {mode}",
        sessionArtistsTwo: "Con mucho de {artist1} y {artist2}",
        sessionArtistsOne: "Con mucho de {artist1}",
        songIntroEnergetic: "Vamos con {song}",
        songIntroRelaxed: "A continuación, {song}",
        songIntroRadio: "Enseguida, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "Aquí tienes {song}",
        songIntroDiscoveryNew: "Algo nuevo para ti: {song}",
        songIntroDiscovery: "A continuación, {song}",
        songIntroDefault: "A continuación, {song}",
        discoveryNewEnergetic: "Una novedad para ti: {song}",
        discoveryNewDiscovery: "Este artista es nuevo para ti: {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "Algo que no habías escuchado antes: {song}",
        discoveryKnown: "A continuación, {song}",
        favoriteElapsedEnergetic: "De vuelta a un favorito: {song}, que no escuchas desde hace {elapsed}",
        favoriteElapsedMinimal: "{song}, que no escuchas desde hace {elapsed}",
        favoriteElapsedDefault: "Un favorito que no escuchas desde hace {elapsed}: {song}",
        favoriteNoHistory: "Uno de tus favoritos: {song}",
        memoryLiked: "Esta te gustó",
        memoryCompletions: "La has escuchado completa {count} veces",
        memoryLastPlayed: "La escuchaste por última vez hace {elapsed}",
        memoryPlays: "La has escuchado {count} veces",
        elapsedDaySingular: "1 día",
        elapsedDayPlural: "{count} días",
        elapsedWeekSingular: "1 semana",
        elapsedWeekPlural: "{count} semanas",
        elapsedMonthSingular: "1 mes",
        elapsedMonthPlural: "{count} meses",
        elapsedOverAYear: "más de un año",
        elapsedYearSingular: "1 año",
        elapsedYearPlural: "{count} años",
        lateNightLate: "Es tarde, así que vamos con algo tranquilo",
        lateNightDay: "Bajando el ritmo con {song}",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "Subiendo la energía con {song}",
        transitionEnergeticDefault: "Subimos la energía con {song}",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "Pasamos con calma a {song}",
        transitionRelaxedDefault: "Bajamos a algo más tranquilo con {song}",
        songTransitionFromTo: "De {fromSong} a {toSong}",
        songTransitionGenre: "Cambiamos de {fromGenre} a {toGenre}",
        songTransitionNext: "Pasamos a {toSong}",
        summaryWrap: "Esto cierra tu sesión de {mode}",
        summaryPlays: "Llevas {count} reproducciones en tu historial",
        summaryThanksRadio: "Gracias por escuchar OpenTune",
        summaryThanks: "Gracias por escuchar",
        defaultPreview: "Hola, qué bueno verte de nuevo en OpenTune. He preparado música que creo que te va a encantar. Vamos a ello.",
        previewSongIntro: "A continuación, una canción elegida para ti.",
        previewArtistDiscovery: "Un artista que aún no conoces.",
        previewFavorite: "Uno de tus favoritos.",
        previewLateNightLate: "Es tarde, así que vamos con algo tranquilo.",
        previewLateNightDay: "Bajando el ritmo con algo tranquilo.",
        previewEnergetic: "Subimos la energía a partir de aquí.",
        previewRelaxed: "Pasamos a algo más tranquilo.",
        previewTransition: "Pasamos a la siguiente canción.",
        previewSummary: "Esto cierra tu sesión. Gracias por escuchar.",
        songLineBase: "«{title}», de {artist}",
        songLineAlbumYear: "«{title}», de {artist}, del álbum {album} ({year})",
        songLineAlbum: "«{title}», de {artist}, del álbum {album}",
        songLineYear: "«{title}», de {artist} ({year})",
        modeTitles: [
            "forYou": "Para ti", "discover": "Descubrir", "favorites": "Favoritos", "rediscover": "Redescubrir",
            "mix": "Mezcla", "mood": "Ánimo", "similar": "Similar", "energy": "Energía", "chill": "Relax",
            "focus": "Concentración", "throwback": "Recuerdos", "surprise": "Sorpresa", "custom": "Personalizada",
        ],
        terminator: "."
    )

    // MARK: - French

    static let french = DJVoiceLanguageTemplates(
        greetingMorning: "Bonjour",
        greetingAfternoon: "Bon après-midi",
        greetingEvening: "Bonsoir",
        sessionIntroEnergetic: "{greeting}, on y va",
        sessionIntroRelaxed: "{greeting}. On y va tout doux",
        sessionIntroRadio: "{greeting}, bienvenue sur OpenTune",
        sessionIntroHumorous: "{greeting}, le DJ est là",
        sessionIntroDefault: "{greeting}, bon retour sur OpenTune",
        sessionMode: "C'est votre session {mode}",
        sessionArtistsTwo: "Avec beaucoup de {artist1} et {artist2}",
        sessionArtistsOne: "Avec beaucoup de {artist1}",
        songIntroEnergetic: "On enchaîne avec {song}",
        songIntroRelaxed: "À suivre, {song}",
        songIntroRadio: "Tout de suite, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "Voici {song}",
        songIntroDiscoveryNew: "Quelque chose de nouveau pour vous : {song}",
        songIntroDiscovery: "À suivre, {song}",
        songIntroDefault: "À suivre, {song}",
        discoveryNewEnergetic: "Une nouveauté pour vous : {song}",
        discoveryNewDiscovery: "Vous n'avez jamais entendu cet artiste : {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "Quelque chose que vous n'avez jamais entendu : {song}",
        discoveryKnown: "À suivre, {song}",
        favoriteElapsedEnergetic: "Retour à un favori : {song}, pas écouté depuis {elapsed}",
        favoriteElapsedMinimal: "{song}, pas écouté depuis {elapsed}",
        favoriteElapsedDefault: "Un favori que vous n'avez pas écouté depuis {elapsed} : {song}",
        favoriteNoHistory: "Un de vos favoris : {song}",
        memoryLiked: "Vous avez aimé ce titre",
        memoryCompletions: "Vous l'avez écouté en entier {count} fois",
        memoryLastPlayed: "Vous l'avez écouté pour la dernière fois il y a {elapsed}",
        memoryPlays: "Vous l'avez écouté {count} fois",
        elapsedDaySingular: "1 jour",
        elapsedDayPlural: "{count} jours",
        elapsedWeekSingular: "1 semaine",
        elapsedWeekPlural: "{count} semaines",
        elapsedMonthSingular: "1 mois",
        elapsedMonthPlural: "{count} mois",
        elapsedOverAYear: "plus d'un an",
        elapsedYearSingular: "1 an",
        elapsedYearPlural: "{count} ans",
        lateNightLate: "Il est tard, restons sur quelque chose de calme",
        lateNightDay: "On se détend avec {song}",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "On monte le rythme avec {song}",
        transitionEnergeticDefault: "On passe à la vitesse supérieure avec {song}",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "On glisse doucement vers {song}",
        transitionRelaxedDefault: "On passe à quelque chose de plus calme avec {song}",
        songTransitionFromTo: "De {fromSong} à {toSong}",
        songTransitionGenre: "On passe de {fromGenre} à {toGenre}",
        songTransitionNext: "On passe à {toSong}",
        summaryWrap: "Voilà qui conclut votre session {mode}",
        summaryPlays: "Vous avez {count} écoutes dans votre historique",
        summaryThanksRadio: "Merci d'écouter OpenTune",
        summaryThanks: "Merci de votre écoute",
        defaultPreview: "Salut, bon retour sur OpenTune. J'ai préparé de la musique qui devrait vous plaire. On y va.",
        previewSongIntro: "À suivre, un titre choisi pour vous.",
        previewArtistDiscovery: "Un artiste que vous ne connaissez pas encore.",
        previewFavorite: "Un de vos favoris.",
        previewLateNightLate: "Il est tard, restons sur quelque chose de calme.",
        previewLateNightDay: "On se détend avec quelque chose de calme.",
        previewEnergetic: "On monte le rythme à partir d'ici.",
        previewRelaxed: "On passe à quelque chose de plus calme.",
        previewTransition: "On passe au titre suivant.",
        previewSummary: "Voilà qui conclut votre session. Merci de votre écoute.",
        songLineBase: "« {title} », de {artist}",
        songLineAlbumYear: "« {title} », de {artist}, tiré de l'album {album} ({year})",
        songLineAlbum: "« {title} », de {artist}, tiré de l'album {album}",
        songLineYear: "« {title} », de {artist} ({year})",
        modeTitles: [
            "forYou": "Pour vous", "discover": "Découverte", "favorites": "Favoris", "rediscover": "Redécouverte",
            "mix": "Mix", "mood": "Ambiance", "similar": "Similaire", "energy": "Énergie", "chill": "Détente",
            "focus": "Concentration", "throwback": "Souvenirs", "surprise": "Surprise", "custom": "Personnalisé",
        ],
        terminator: "."
    )

    // MARK: - Hindi

    static let hindi = DJVoiceLanguageTemplates(
        greetingMorning: "सुप्रभात",
        greetingAfternoon: "नमस्कार",
        greetingEvening: "शुभ संध्या",
        sessionIntroEnergetic: "{greeting}, चलिए शुरू करते हैं",
        sessionIntroRelaxed: "{greeting}, आराम से चलते हैं",
        sessionIntroRadio: "{greeting}, OpenTune में आपका स्वागत है",
        sessionIntroHumorous: "{greeting}, DJ आ गया है",
        sessionIntroDefault: "{greeting}, OpenTune में फिर से स्वागत है",
        sessionMode: "यह आपका {mode} सत्र है",
        sessionArtistsTwo: "{artist1} और {artist2} के कई गाने",
        sessionArtistsOne: "{artist1} के कई गाने",
        songIntroEnergetic: "अगला गाना, चलिए सुनते हैं {song}",
        songIntroRelaxed: "अगला गाना, {song}",
        songIntroRadio: "आ रहा है, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "लीजिए, {song}",
        songIntroDiscoveryNew: "आपके लिए कुछ नया: {song}",
        songIntroDiscovery: "अगला गाना है {song}",
        songIntroDefault: "अगला गाना है {song}",
        discoveryNewEnergetic: "आपके लिए एक नया गाना: {song}",
        discoveryNewDiscovery: "आपने इस कलाकार को पहले नहीं सुना — {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "कुछ ऐसा जो आपने पहले नहीं सुना: {song}",
        discoveryKnown: "अगला गाना है {song}",
        favoriteElapsedEnergetic: "एक पसंदीदा गाने पर वापस: {song} — {elapsed} से नहीं सुना",
        favoriteElapsedMinimal: "{song} — {elapsed} से नहीं सुना",
        favoriteElapsedDefault: "आपका एक पसंदीदा गाना जो आपने {elapsed} से नहीं सुना: {song}",
        favoriteNoHistory: "आपके पसंदीदा गानों में से एक: {song}",
        memoryLiked: "आपको यह गाना पसंद आया",
        memoryCompletions: "आपने यह गाना पूरा {count} बार सुना है",
        memoryLastPlayed: "आपने यह गाना पिछली बार {elapsed} पहले सुना था",
        memoryPlays: "आपने यह गाना {count} बार सुना है",
        elapsedDaySingular: "1 दिन",
        elapsedDayPlural: "{count} दिन",
        elapsedWeekSingular: "1 हफ़्ता",
        elapsedWeekPlural: "{count} हफ़्ते",
        elapsedMonthSingular: "1 महीना",
        elapsedMonthPlural: "{count} महीने",
        elapsedOverAYear: "एक साल से ज़्यादा",
        elapsedYearSingular: "1 साल",
        elapsedYearPlural: "{count} साल",
        lateNightLate: "देर हो गई है, इसलिए कुछ शांत सुनते हैं",
        lateNightDay: "{song} के साथ आराम करते हैं",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "जोश बढ़ाते हैं {song} के साथ",
        transitionEnergeticDefault: "{song} के साथ ऊर्जा बढ़ाते हैं",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "{song} की ओर धीरे से बढ़ते हैं",
        transitionRelaxedDefault: "{song} के साथ कुछ शांत की ओर बढ़ते हैं",
        songTransitionFromTo: "{fromSong} से {toSong} की ओर",
        songTransitionGenre: "{fromGenre} से {toGenre} की ओर बढ़ते हैं",
        songTransitionNext: "अगला गाना, {toSong}",
        summaryWrap: "आपका {mode} सत्र यहीं समाप्त होता है",
        summaryPlays: "आपके इतिहास में अब तक {count} प्ले दर्ज हैं",
        summaryThanksRadio: "OpenTune सुनने के लिए धन्यवाद",
        summaryThanks: "सुनने के लिए धन्यवाद",
        defaultPreview: "नमस्ते, OpenTune में फिर से स्वागत है। मैंने आपके लिए कुछ संगीत चुना है जो आपको पसंद आएगा। चलिए शुरू करते हैं।",
        previewSongIntro: "अगला गाना आपके लिए चुना गया है।",
        previewArtistDiscovery: "एक ऐसा कलाकार जिसे आपने पहले नहीं सुना।",
        previewFavorite: "आपके पसंदीदा गानों में से एक।",
        previewLateNightLate: "देर हो गई है, इसलिए कुछ शांत सुनते हैं।",
        previewLateNightDay: "कुछ शांत के साथ आराम करते हैं।",
        previewEnergetic: "यहाँ से ऊर्जा बढ़ाते हैं।",
        previewRelaxed: "कुछ शांत की ओर बढ़ते हैं।",
        previewTransition: "अगले गाने की ओर बढ़ते हैं।",
        previewSummary: "आपका सत्र यहीं समाप्त होता है। सुनने के लिए धन्यवाद।",
        songLineBase: "“{title}” — {artist}",
        songLineAlbumYear: "“{title}” — {artist}, एल्बम {album} से ({year})",
        songLineAlbum: "“{title}” — {artist}, एल्बम {album} से",
        songLineYear: "“{title}” — {artist} ({year})",
        modeTitles: [
            "forYou": "आपके लिए", "discover": "खोज", "favorites": "पसंदीदा", "rediscover": "फिर से खोजें",
            "mix": "मिक्स", "mood": "मूड", "similar": "मिलता-जुलता", "energy": "ऊर्जा", "chill": "शांत",
            "focus": "ध्यान", "throwback": "पुरानी यादें", "surprise": "सरप्राइज़", "custom": "कस्टम",
        ],
        terminator: "."
    )
}

extension DJVoiceLocalizedTemplates {
    // MARK: - Italian

    static let italian = DJVoiceLanguageTemplates(
        greetingMorning: "Buongiorno",
        greetingAfternoon: "Buon pomeriggio",
        greetingEvening: "Buonasera",
        sessionIntroEnergetic: "{greeting}, cominciamo",
        sessionIntroRelaxed: "{greeting}. Prendiamocela con calma",
        sessionIntroRadio: "{greeting}, benvenuti su OpenTune",
        sessionIntroHumorous: "{greeting}, il DJ è arrivato",
        sessionIntroDefault: "{greeting}, di nuovo su OpenTune",
        sessionMode: "Questa è la tua sessione {mode}",
        sessionArtistsTwo: "Con tanto di {artist1} e {artist2}",
        sessionArtistsOne: "Con tanto di {artist1}",
        songIntroEnergetic: "Andiamo con {song}",
        songIntroRelaxed: "A seguire, {song}",
        songIntroRadio: "In arrivo, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "Ecco {song}",
        songIntroDiscoveryNew: "Qualcosa di nuovo per te: {song}",
        songIntroDiscovery: "A seguire, {song}",
        songIntroDefault: "A seguire, {song}",
        discoveryNewEnergetic: "Una novità per te: {song}",
        discoveryNewDiscovery: "Non hai mai sentito questo artista: {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "Qualcosa che non hai mai sentito: {song}",
        discoveryKnown: "A seguire, {song}",
        favoriteElapsedEnergetic: "Torniamo a un preferito: {song}, non lo ascolti da {elapsed}",
        favoriteElapsedMinimal: "{song}, non lo ascolti da {elapsed}",
        favoriteElapsedDefault: "Un preferito che non ascolti da {elapsed}: {song}",
        favoriteNoHistory: "Uno dei tuoi preferiti: {song}",
        memoryLiked: "Questo ti è piaciuto",
        memoryCompletions: "Lo hai ascoltato per intero {count} volte",
        memoryLastPlayed: "Lo hai ascoltato l'ultima volta {elapsed} fa",
        memoryPlays: "Lo hai ascoltato {count} volte",
        elapsedDaySingular: "1 giorno",
        elapsedDayPlural: "{count} giorni",
        elapsedWeekSingular: "1 settimana",
        elapsedWeekPlural: "{count} settimane",
        elapsedMonthSingular: "1 mese",
        elapsedMonthPlural: "{count} mesi",
        elapsedOverAYear: "più di un anno",
        elapsedYearSingular: "1 anno",
        elapsedYearPlural: "{count} anni",
        lateNightLate: "È tardi, restiamo su qualcosa di tranquillo",
        lateNightDay: "Ci rilassiamo con {song}",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "Alziamo il ritmo con {song}",
        transitionEnergeticDefault: "Alziamo l'energia con {song}",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "Passiamo con calma a {song}",
        transitionRelaxedDefault: "Passiamo a qualcosa di più tranquillo con {song}",
        songTransitionFromTo: "Da {fromSong} a {toSong}",
        songTransitionGenre: "Passiamo da {fromGenre} a {toGenre}",
        songTransitionNext: "Passiamo a {toSong}",
        summaryWrap: "Si chiude la tua sessione {mode}",
        summaryPlays: "Hai {count} ascolti nella tua cronologia",
        summaryThanksRadio: "Grazie per aver ascoltato OpenTune",
        summaryThanks: "Grazie per l'ascolto",
        defaultPreview: "Ciao, di nuovo su OpenTune. Ho preparato della musica che penso ti piacerà. Cominciamo.",
        previewSongIntro: "A seguire, una canzone scelta per te.",
        previewArtistDiscovery: "Un artista che non hai mai sentito.",
        previewFavorite: "Uno dei tuoi preferiti.",
        previewLateNightLate: "È tardi, restiamo su qualcosa di tranquillo.",
        previewLateNightDay: "Ci rilassiamo con qualcosa di tranquillo.",
        previewEnergetic: "Alziamo l'energia da qui.",
        previewRelaxed: "Passiamo a qualcosa di più tranquillo.",
        previewTransition: "Passiamo alla prossima canzone.",
        previewSummary: "Si chiude la tua sessione. Grazie per l'ascolto.",
        songLineBase: "«{title}» di {artist}",
        songLineAlbumYear: "«{title}» di {artist}, dall'album {album} ({year})",
        songLineAlbum: "«{title}» di {artist}, dall'album {album}",
        songLineYear: "«{title}» di {artist} ({year})",
        modeTitles: [
            "forYou": "Per te", "discover": "Scopri", "favorites": "Preferiti", "rediscover": "Riscopri",
            "mix": "Mix", "mood": "Umore", "similar": "Simile", "energy": "Energia", "chill": "Relax",
            "focus": "Concentrazione", "throwback": "Ricordi", "surprise": "Sorpresa", "custom": "Personalizzata",
        ],
        terminator: "."
    )

    // MARK: - Japanese

    static let japanese = DJVoiceLanguageTemplates(
        greetingMorning: "おはようございます",
        greetingAfternoon: "こんにちは",
        greetingEvening: "こんばんは",
        sessionIntroEnergetic: "{greeting}、さあ始めましょう",
        sessionIntroRelaxed: "{greeting}、ゆっくりいきましょう",
        sessionIntroRadio: "{greeting}、OpenTuneへようこそ",
        sessionIntroHumorous: "{greeting}、DJの登場です",
        sessionIntroDefault: "{greeting}、OpenTuneへおかえりなさい",
        sessionMode: "あなたの{mode}セッションです",
        sessionArtistsTwo: "{artist1}と{artist2}をたっぷりと",
        sessionArtistsOne: "{artist1}をたっぷりと",
        songIntroEnergetic: "次は{song}、いきましょう",
        songIntroRelaxed: "次は{song}です",
        songIntroRadio: "続いて{song}です",
        songIntroMinimal: "{song}",
        songIntroHumorous: "こちら{song}です",
        songIntroDiscoveryNew: "あなたへの新しい出会い、{song}",
        songIntroDiscovery: "次は{song}です",
        songIntroDefault: "次は{song}です",
        discoveryNewEnergetic: "あなたへの新しい一曲、{song}",
        discoveryNewDiscovery: "初めて聴くアーティストです、{song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "初めて聴く曲です、{song}",
        discoveryKnown: "次は{song}です",
        favoriteElapsedEnergetic: "お気に入りに戻りましょう、{song}、{elapsed}ぶりです",
        favoriteElapsedMinimal: "{song}、{elapsed}ぶりです",
        favoriteElapsedDefault: "{elapsed}ぶりのお気に入り、{song}",
        favoriteNoHistory: "あなたのお気に入りの一曲、{song}",
        memoryLiked: "この曲が気に入りましたね",
        memoryCompletions: "この曲を通しで{count}回聴きました",
        memoryLastPlayed: "この曲を最後に聴いたのは{elapsed}前です",
        memoryPlays: "この曲を{count}回聴きました",
        elapsedDaySingular: "1日",
        elapsedDayPlural: "{count}日",
        elapsedWeekSingular: "1週間",
        elapsedWeekPlural: "{count}週間",
        elapsedMonthSingular: "1か月",
        elapsedMonthPlural: "{count}か月",
        elapsedOverAYear: "1年以上",
        elapsedYearSingular: "1年",
        elapsedYearPlural: "{count}年",
        lateNightLate: "夜も遅いので、穏やかな曲でいきましょう",
        lateNightDay: "{song}でゆっくりしましょう",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "{song}で盛り上げていきましょう",
        transitionEnergeticDefault: "{song}でエネルギーを上げていきましょう",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "{song}へゆっくり移りましょう",
        transitionRelaxedDefault: "{song}で少し落ち着いた曲へ移りましょう",
        songTransitionFromTo: "{fromSong}から{toSong}へ",
        songTransitionGenre: "{fromGenre}から{toGenre}へ切り替わります",
        songTransitionNext: "次の曲へ、{toSong}",
        summaryWrap: "あなたの{mode}セッションはここまでです",
        summaryPlays: "これまでの再生回数は{count}回です",
        summaryThanksRadio: "OpenTuneをお聴きいただき、ありがとうございました",
        summaryThanks: "お聴きいただき、ありがとうございました",
        defaultPreview: "こんにちは、OpenTuneへおかえりなさい。気に入っていただけそうな音楽を用意しました。さあ始めましょう。",
        previewSongIntro: "次は、あなたのために選んだ曲です。",
        previewArtistDiscovery: "まだ聴いたことのないアーティストです。",
        previewFavorite: "あなたのお気に入りの一曲です。",
        previewLateNightLate: "夜も遅いので、穏やかな曲でいきましょう。",
        previewLateNightDay: "穏やかな曲でゆっくりしましょう。",
        previewEnergetic: "ここからエネルギーを上げていきます。",
        previewRelaxed: "少し落ち着いた曲へ移ります。",
        previewTransition: "次の曲へ移ります。",
        previewSummary: "セッションはここまでです。お聴きいただき、ありがとうございました。",
        songLineBase: "「{title}」{artist}",
        songLineAlbumYear: "「{title}」{artist}、アルバム『{album}』（{year}年）",
        songLineAlbum: "「{title}」{artist}、アルバム『{album}』",
        songLineYear: "「{title}」{artist}（{year}年）",
        modeTitles: [
            "forYou": "あなたのために", "discover": "発見", "favorites": "お気に入り", "rediscover": "再発見",
            "mix": "ミックス", "mood": "気分", "similar": "似た曲", "energy": "エネルギー", "chill": "チル",
            "focus": "集中", "throwback": "懐かしい曲", "surprise": "サプライズ", "custom": "カスタム",
        ],
        terminator: "。"
    )

    // MARK: - Mandarin

    static let mandarin = DJVoiceLanguageTemplates(
        greetingMorning: "早上好",
        greetingAfternoon: "下午好",
        greetingEvening: "晚上好",
        sessionIntroEnergetic: "{greeting}，我们开始吧",
        sessionIntroRelaxed: "{greeting}，慢慢来",
        sessionIntroRadio: "{greeting}，欢迎来到 OpenTune",
        sessionIntroHumorous: "{greeting}，DJ 来了",
        sessionIntroDefault: "{greeting}，欢迎回到 OpenTune",
        sessionMode: "这是你的{mode}时段",
        sessionArtistsTwo: "有很多 {artist1} 和 {artist2} 的歌",
        sessionArtistsOne: "有很多 {artist1} 的歌",
        songIntroEnergetic: "接下来，让我们听 {song}",
        songIntroRelaxed: "接下来是 {song}",
        songIntroRadio: "马上带来 {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "来听 {song}",
        songIntroDiscoveryNew: "为你准备的新歌：{song}",
        songIntroDiscovery: "接下来是 {song}",
        songIntroDefault: "接下来是 {song}",
        discoveryNewEnergetic: "为你带来一首新歌：{song}",
        discoveryNewDiscovery: "这是你没听过的歌手，{song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "一首你没听过的歌：{song}",
        discoveryKnown: "接下来是 {song}",
        favoriteElapsedEnergetic: "回到一首最爱：{song}，已经 {elapsed} 没听了",
        favoriteElapsedMinimal: "{song}，已经 {elapsed} 没听了",
        favoriteElapsedDefault: "一首你 {elapsed} 没听的最爱：{song}",
        favoriteNoHistory: "你最喜欢的歌之一：{song}",
        memoryLiked: "你喜欢这首歌",
        memoryCompletions: "这首歌你完整听过 {count} 次",
        memoryLastPlayed: "你上次听这首歌是 {elapsed} 前",
        memoryPlays: "这首歌你听过 {count} 次",
        elapsedDaySingular: "1 天",
        elapsedDayPlural: "{count} 天",
        elapsedWeekSingular: "1 周",
        elapsedWeekPlural: "{count} 周",
        elapsedMonthSingular: "1 个月",
        elapsedMonthPlural: "{count} 个月",
        elapsedOverAYear: "一年多",
        elapsedYearSingular: "1 年",
        elapsedYearPlural: "{count} 年",
        lateNightLate: "夜深了，听点舒缓的吧",
        lateNightDay: "和 {song} 一起放松一下",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "用 {song} 把气氛推上去",
        transitionEnergeticDefault: "用 {song} 提升能量",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "慢慢过渡到 {song}",
        transitionRelaxedDefault: "用 {song} 换点舒缓的",
        songTransitionFromTo: "从 {fromSong} 到 {toSong}",
        songTransitionGenre: "从 {fromGenre} 切换到 {toGenre}",
        songTransitionNext: "接下来是 {toSong}",
        summaryWrap: "你的{mode}时段到这里就结束了",
        summaryPlays: "到目前为止，你一共播放了 {count} 次",
        summaryThanksRadio: "感谢收听 OpenTune",
        summaryThanks: "感谢收听",
        defaultPreview: "你好，欢迎回到 OpenTune。我为你准备了一些音乐，相信你会喜欢。我们开始吧。",
        previewSongIntro: "接下来是为你挑选的一首歌。",
        previewArtistDiscovery: "一位你还没听过的歌手。",
        previewFavorite: "你最喜欢的歌之一。",
        previewLateNightLate: "夜深了，听点舒缓的吧。",
        previewLateNightDay: "听点舒缓的，放松一下。",
        previewEnergetic: "从这里开始提升能量。",
        previewRelaxed: "换点更舒缓的。",
        previewTransition: "接下来是下一首歌。",
        previewSummary: "本次时段到这里就结束了。感谢收听。",
        songLineBase: "《{title}》，{artist}",
        songLineAlbumYear: "《{title}》，{artist}，出自专辑《{album}》（{year}年）",
        songLineAlbum: "《{title}》，{artist}，出自专辑《{album}》",
        songLineYear: "《{title}》，{artist}（{year}年）",
        modeTitles: [
            "forYou": "为你推荐", "discover": "发现", "favorites": "最爱", "rediscover": "重温",
            "mix": "混搭", "mood": "心情", "similar": "相似", "energy": "能量", "chill": "放松",
            "focus": "专注", "throwback": "怀旧", "surprise": "惊喜", "custom": "自定义",
        ],
        terminator: "。"
    )

    // MARK: - Brazilian Portuguese

    static let portuguese = DJVoiceLanguageTemplates(
        greetingMorning: "Bom dia",
        greetingAfternoon: "Boa tarde",
        greetingEvening: "Boa noite",
        sessionIntroEnergetic: "{greeting}, vamos nessa",
        sessionIntroRelaxed: "{greeting}. Vamos com calma",
        sessionIntroRadio: "{greeting}, que bom ter você no OpenTune",
        sessionIntroHumorous: "{greeting}, o DJ chegou",
        sessionIntroDefault: "{greeting}, que bom ter você de volta no OpenTune",
        sessionMode: "Esta é a sua sessão {mode}",
        sessionArtistsTwo: "Com bastante coisa de {artist1} e {artist2}",
        sessionArtistsOne: "Com bastante coisa de {artist1}",
        songIntroEnergetic: "Vamos com {song}",
        songIntroRelaxed: "A seguir, {song}",
        songIntroRadio: "Chegando aí, {song}",
        songIntroMinimal: "{song}",
        songIntroHumorous: "Aqui está {song}",
        songIntroDiscoveryNew: "Algo novo para você: {song}",
        songIntroDiscovery: "A seguir, {song}",
        songIntroDefault: "A seguir, {song}",
        discoveryNewEnergetic: "Uma novidade para você: {song}",
        discoveryNewDiscovery: "Você nunca ouviu este artista: {song}",
        discoveryNewMinimal: "{song}",
        discoveryNewDefault: "Algo que você nunca ouviu: {song}",
        discoveryKnown: "A seguir, {song}",
        favoriteElapsedEnergetic: "De volta a um favorito: {song}, sem ouvir há {elapsed}",
        favoriteElapsedMinimal: "{song}, sem ouvir há {elapsed}",
        favoriteElapsedDefault: "Um favorito que você não ouve há {elapsed}: {song}",
        favoriteNoHistory: "Um dos seus favoritos: {song}",
        memoryLiked: "Você gostou desta",
        memoryCompletions: "Você já ouviu esta até o fim {count} vezes",
        memoryLastPlayed: "Você ouviu esta pela última vez há {elapsed}",
        memoryPlays: "Você já ouviu esta {count} vezes",
        elapsedDaySingular: "1 dia",
        elapsedDayPlural: "{count} dias",
        elapsedWeekSingular: "1 semana",
        elapsedWeekPlural: "{count} semanas",
        elapsedMonthSingular: "1 mês",
        elapsedMonthPlural: "{count} meses",
        elapsedOverAYear: "mais de um ano",
        elapsedYearSingular: "1 ano",
        elapsedYearPlural: "{count} anos",
        lateNightLate: "Já é tarde, vamos manter algo tranquilo",
        lateNightDay: "Relaxando com {song}",
        transitionEnergeticMinimal: "{song}",
        transitionEnergeticRadio: "Aumentando o ritmo com {song}",
        transitionEnergeticDefault: "Subindo a energia com {song}",
        transitionRelaxedMinimal: "{song}",
        transitionRelaxedRadio: "Indo com calma para {song}",
        transitionRelaxedDefault: "Passando para algo mais calmo com {song}",
        songTransitionFromTo: "De {fromSong} para {toSong}",
        songTransitionGenre: "Mudando de {fromGenre} para {toGenre}",
        songTransitionNext: "Passando para {toSong}",
        summaryWrap: "É isso para a sua sessão {mode}",
        summaryPlays: "Você tem {count} reproduções no seu histórico até agora",
        summaryThanksRadio: "Obrigado por ouvir o OpenTune",
        summaryThanks: "Obrigado por ouvir",
        defaultPreview: "Oi, que bom ter você de volta no OpenTune. Preparei umas músicas que acho que você vai adorar. Vamos lá.",
        previewSongIntro: "A seguir, uma música escolhida para você.",
        previewArtistDiscovery: "Um artista que você ainda não conhece.",
        previewFavorite: "Um dos seus favoritos.",
        previewLateNightLate: "Já é tarde, vamos manter algo tranquilo.",
        previewLateNightDay: "Relaxando com algo tranquilo.",
        previewEnergetic: "Subindo a energia a partir daqui.",
        previewRelaxed: "Passando para algo mais calmo.",
        previewTransition: "Passando para a próxima música.",
        previewSummary: "É isso para a sua sessão. Obrigado por ouvir.",
        songLineBase: "«{title}», de {artist}",
        songLineAlbumYear: "«{title}», de {artist}, do álbum {album} ({year})",
        songLineAlbum: "«{title}», de {artist}, do álbum {album}",
        songLineYear: "«{title}», de {artist} ({year})",
        modeTitles: [
            "forYou": "Para você", "discover": "Descobrir", "favorites": "Favoritos", "rediscover": "Redescobrir",
            "mix": "Mix", "mood": "Clima", "similar": "Parecido", "energy": "Energia", "chill": "Relax",
            "focus": "Foco", "throwback": "Lembranças", "surprise": "Surpresa", "custom": "Personalizada",
        ],
        terminator: "."
    )
}
