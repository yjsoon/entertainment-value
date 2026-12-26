import Foundation
import SwiftData

/// One item on one day: "Andor ×2", "Piranesi 38 → 43%", "Hades II".
/// There is at most one log per item per day; logging again updates it.
/// Logs are the record everything else is worked out from.
@Model
final class Log {
    var id: UUID = UUID()
    var date: Date = Date.now
    var kindRaw: String = LogKind.session.rawValue
    var minutes: Double = 0
    var durationSourceRaw: String = DurationSource.estimated.rawValue
    /// Page reached, for books and comics counted in pages.
    var page: Int?
    /// Position reached, 0 to 100, for books and comics counted in percent.
    var percent: Double?
    /// Episodes that day, for TV and podcasts. 1 for everything else.
    var count: Int = 1
    var season: Int?
    var episode: Int?
    /// Half-star steps from 0.5 to 5.
    var rating: Double?
    var note: String?
    var serviceID: UUID?
    var freeReasonRaw: String?
    /// A finish recorded for something done before you started logging. It
    /// carries no hours and stays out of the day-by-day views.
    var backdated: Bool = false
    /// Who wrote it: you in the app, an agent, or an import.
    var originRaw: String = LogOrigin.you.rawValue
    /// True when the service or free reason was named rather than guessed
    /// from the service last used. Older logs read as guessed.
    var serviceChosen: Bool = false
    /// Bought outright, with no service or free reason. Tells a bought day
    /// apart from one nobody said anything about.
    var bought: Bool = false
    var item: Item?

    init(
        item: Item,
        kind: LogKind,
        date: Date = .now,
        minutes: Double,
        durationSource: DurationSource,
        page: Int? = nil,
        percent: Double? = nil,
        count: Int = 1,
        episode: EpisodeRef? = nil,
        serviceID: UUID? = nil,
        freeReason: FreeReason? = nil
    ) {
        self.id = UUID()
        self.item = item
        self.kindRaw = kind.rawValue
        self.date = date
        self.minutes = max(0, minutes)
        self.durationSourceRaw = durationSource.rawValue
        self.page = page
        self.percent = percent
        self.count = count
        self.season = episode?.season
        self.episode = episode?.episode
        self.serviceID = serviceID
        self.freeReasonRaw = freeReason?.rawValue
    }

    var kind: LogKind {
        get { LogKind(rawValue: kindRaw) ?? .session }
        set { kindRaw = newValue.rawValue }
    }

    var durationSource: DurationSource {
        get { DurationSource(rawValue: durationSourceRaw) ?? .estimated }
        set { durationSourceRaw = newValue.rawValue }
    }

    var origin: LogOrigin {
        get { LogOrigin(rawValue: originRaw) ?? .you }
        set { originRaw = newValue.rawValue }
    }

    /// A service, free reason or purchase that nobody named.
    var serviceGuessed: Bool { paid.guessed }

    /// What this day's hours count against.
    var paid: Payment {
        if let serviceID { return .service(serviceID, guessed: !serviceChosen) }
        if let freeReason { return .free(freeReason, guessed: !serviceChosen) }
        if bought { return .bought(guessed: !serviceChosen) }
        return .unknown
    }

    var freeReason: FreeReason? {
        get { freeReasonRaw.flatMap(FreeReason.init(rawValue:)) }
        set { freeReasonRaw = newValue?.rawValue }
    }

    var episodeRef: EpisodeRef? {
        guard let episode else { return nil }
        return EpisodeRef(season: season ?? 1, episode: episode)
    }

    /// A note that starts with a quotation mark is shown as a quote.
    var isQuote: Bool {
        guard let first = note?.trimmingCharacters(in: .whitespacesAndNewlines).first else { return false }
        return "\"“‘'«".contains(first)
    }

    var usage: UsageEntry? {
        guard let item, !backdated else { return nil }
        return UsageEntry(
            date: date,
            minutes: minutes,
            source: durationSource,
            serviceID: serviceID,
            purchaseItemID: bought ? item.id : nil,
            freeReason: freeReason,
            rating: runRating,
            kind: item.kind,
            finishedSomething: kind == .finished,
            itemID: item.id
        )
    }

    /// The rating that covers this day: the one on the finish that ends its
    /// watch, read or playthrough, so every hour of it counts, not only the
    /// last day's. A day not yet finished keeps its own, if it has one.
    var runRating: Double? {
        guard kind != .finished, let item else { return rating }
        let finish = (item.logs ?? [])
            .filter { $0.kind == .finished && $0.date > date }
            .min { $0.date < $1.date }
        // A finish from before you started logging ends no logged days.
        guard let finish, !finish.backdated else { return rating }
        return finish.rating ?? rating
    }
}
