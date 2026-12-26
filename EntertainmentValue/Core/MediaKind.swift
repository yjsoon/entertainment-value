import Foundation

/// The media the app tracks. The first six match the petals on the icon,
/// clockwise from the top; music and other come after.
nonisolated enum MediaKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case comic
    case film
    case podcast
    case game
    case tv
    case book
    /// Albums, mostly; a playlist or an artist works too.
    case music
    /// Anything else you pay for or spend time on: a course, a concert, a
    /// puzzle subscription.
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .comic: "Comic"
        case .film: "Film"
        case .podcast: "Podcast"
        case .game: "Game"
        case .tv: "TV"
        case .book: "Book"
        case .music: "Music"
        case .other: "Other"
        }
    }

    var pluralName: String {
        switch self {
        case .comic: "Comics"
        case .film: "Films"
        case .podcast: "Podcasts"
        case .game: "Games"
        case .tv: "TV"
        case .book: "Books"
        case .music: "Music"
        case .other: "Other"
        }
    }

    var symbolName: String {
        switch self {
        case .comic: "text.bubble"
        case .film: "film"
        case .podcast: "mic"
        case .game: "gamecontroller"
        case .tv: "tv"
        case .book: "book"
        case .music: "music.note"
        case .other: "sparkles"
        }
    }

    /// Books and comics are logged by page; the others by episode or session.
    var isPaged: Bool { self == .book || self == .comic }

    /// TV and podcasts are logged an episode at a time.
    var isEpisodic: Bool { self == .tv || self == .podcast }

    /// Games, music and other things are logged as sittings: a tap for
    /// “did it today”, or a length of time.
    var isSessional: Bool { self == .game || self == .music || self == .other }

    /// Films, episodes and albums have a known length that logs count from.
    var hasLength: Bool { self == .film || isEpisodic || self == .music }

    /// What a sitting is called under a cover: “played”, “listened”.
    var sessionWord: String {
        switch self {
        case .music: "listened"
        case .other: "did it"
        case .film, .tv, .podcast, .book, .comic, .game: "played"
        }
    }

    /// The same, as a button: “Played”, “Listened”, “Did it”.
    var sessionButton: String {
        sessionWord.prefix(1).uppercased() + sessionWord.dropFirst()
    }
    /// Minutes assumed for one log when nothing better is known.
    var fallbackMinutes: Double {
        switch self {
        case .film: 110
        case .tv: 45
        case .podcast: 45
        case .game: 60
        case .book, .comic: 60
        case .music: 45
        case .other: 60
        }
    }

    init(metadataType: MetadataMediaType) {
        switch metadataType {
        case .book: self = .book
        case .comic: self = .comic
        case .movie: self = .film
        case .tvShow: self = .tv
        case .game: self = .game
        case .podcast: self = .podcast
        case .music: self = .music
        }
    }

    /// Nil for things that are only ever added by hand.
    var metadataType: MetadataMediaType? {
        switch self {
        case .book: .book
        case .comic: .comic
        case .film: .movie
        case .tv: .tvShow
        case .game: .game
        case .podcast: .podcast
        case .music: .music
        case .other: nil
        }
    }
}

/// Where an item sits in your life right now. Derived from logs, but stored so
/// lists can be fetched cheaply.
nonisolated enum ItemStatus: String, CaseIterable, Codable, Sendable {
    case planned
    case active
    case finished
    case shelved
}

/// How a log's minutes were known. Value shows a tilde when most of a
/// service's hours were estimated.
nonisolated enum DurationSource: String, CaseIterable, Codable, Sendable {
    /// The user picked or timed the length.
    case measured
    /// Taken from metadata, such as a film's runtime.
    case derived
    /// A default or a reading-speed guess.
    case estimated
}

nonisolated enum LogKind: String, CaseIterable, Codable, Sendable {
    /// Watched, read or played to the end.
    case finished
    /// Moved forward through a book or comic.
    case progress
    /// One episode of a show or podcast.
    case episode
    /// A sitting with no natural unit, such as a game session.
    case session
}

/// Why something cost nothing.
nonisolated enum FreeReason: String, CaseIterable, Codable, Sendable {
    case library
    case borrowed
    case gift
    case free

    var displayName: String {
        switch self {
        case .library: "Library"
        case .borrowed: "Borrowed"
        case .gift: "Gift"
        case .free: "Free"
        }
    }
}

/// Who wrote a log.
nonisolated enum LogOrigin: String, CaseIterable, Codable, Sendable {
    /// Tapped or typed in the app.
    case you
    /// Written by an agent on your behalf.
    case agent
    /// Brought in from a file.
    case `import`
}

/// What a log's hours, or an item's usual watching or reading, count
/// against. `guessed` is true when nobody named it.
nonisolated enum Payment: Equatable, Sendable {
    case service(UUID, guessed: Bool = false)
    case bought(guessed: Bool = false)
    case free(FreeReason, guessed: Bool = false)
    case unknown

    var guessed: Bool {
        switch self {
        case let .service(_, guessed), let .bought(guessed), let .free(_, guessed): guessed
        case .unknown: false
        }
    }
}
