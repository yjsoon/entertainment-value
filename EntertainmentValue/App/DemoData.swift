#if DEBUG
import Foundation
import SwiftData

/// Sample library for screenshots and the recorded demo. Only loaded when the
/// app is launched with `-demoData` (and `-inMemoryStore`, so nothing sticks).
enum DemoData {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-demoData")
    }

    static func seed(into context: ModelContext, now: Date = .now, calendar: Calendar = .current) {
        let monthStart = MonthKey(now, calendar: calendar).start(calendar: calendar)
        let longAgo = calendar.date(byAdding: .month, value: -8, to: monthStart) ?? monthStart

        /// A time `daysAgo` days back. Nothing is logged today, so the tour
        /// starts with no covers logged.
        func day(_ daysAgo: Int, hour: Int = 21) -> Date {
            let start = calendar.startOfDay(for: now)
            let base = calendar.date(byAdding: .day, value: -daysAgo, to: start) ?? start
            return calendar.date(byAdding: .hour, value: hour, to: base) ?? base
        }

        func price(_ amount: Decimal) -> PricePoint {
            PricePoint(from: longAgo, amount: amount, currencyCode: "SGD", homeRate: 1)
        }

        // Services
        let netflix = Service(name: "Netflix", primaryKind: .film, price: price(19.98), startedAt: longAgo)
        let disney = Service(name: "Disney+", primaryKind: .tv, cycle: .annual, price: price(143.76), startedAt: longAgo)
        let spotify = Service(name: "Spotify Family", primaryKind: .podcast, price: price(26), share: 0.25, startedAt: longAgo)
        let kindle = Service(name: "Kindle Unlimited", primaryKind: .book, price: price(14.98), startedAt: longAgo)
        let crunchyroll = Service(name: "Crunchyroll", primaryKind: .tv, price: price(10.98), startedAt: longAgo)
        let steam = Service(name: "Steam", kind: .shop, primaryKind: .game, startedAt: longAgo)
        for service in [netflix, disney, spotify, kindle, crunchyroll, steam] { context.insert(service) }

        func item(
            _ kind: MediaKind, _ title: String, creator: String? = nil, year: Int? = nil,
            runtime: Int? = nil, pages: Int? = nil, status: ItemStatus,
            service: Service? = nil, free: FreeReason? = nil, guessed: Bool = false, cover: String? = nil
        ) -> Item {
            let item = Item(
                kind: kind, title: title, creator: creator, year: year,
                artworkURL: cover.flatMap(URL.init(string:)),
                runtimeMinutes: runtime, pageCount: pages, status: status, now: longAgo
            )
            item.serviceID = service?.id
            item.freeReason = free
            item.serviceChosen = (service != nil || free != nil) && !guessed
            context.insert(item)
            return item
        }

        @discardableResult
        func log(
            _ item: Item, _ kind: LogKind, _ date: Date, minutes: Double, _ source: DurationSource,
            count: Int = 1, percent: Double? = nil, page: Int? = nil, rating: Double? = nil, note: String? = nil
        ) -> Log {
            let log = Log(
                item: item, kind: kind, date: date, minutes: minutes, durationSource: source,
                page: page, percent: percent, count: count, serviceID: item.serviceID,
                freeReason: item.serviceID == nil ? item.freeReason : nil
            )
            log.rating = rating
            log.note = note
            log.serviceChosen = item.serviceChosen
            log.bought = item.bought
            context.insert(log)
            item.lastActivityAt = max(item.lastActivityAt, date)
            item.updatedAt = item.lastActivityAt
            return log
        }

        // In the middle of
        let andor = item(.tv, "Andor", creator: "Tony Gilroy", year: 2025, runtime: 50, status: .active, service: disney)
        for (daysAgo, count) in [(15, 2), (12, 1), (9, 3), (6, 1), (3, 2), (1, 1)] {
            log(andor, .episode, day(daysAgo), minutes: Double(count * 50), .derived, count: count)
        }

        let piranesi = item(
            .book, "Piranesi", creator: "Susanna Clarke", year: 2020, pages: 272, status: .active,
            service: kindle, cover: "https://covers.openlibrary.org/b/isbn/9781635575637-L.jpg"
        )
        for (percent, daysAgo, minutes) in [(12.0, 10, 49.0), (24, 7, 49), (31, 5, 29), (38, 2, 29)] {
            log(piranesi, .progress, day(daysAgo, hour: 23), minutes: minutes, .estimated, percent: percent)
        }

        // Bought on Steam: the purchase names the shop.
        let hades = item(.game, "Hades II", creator: "Supergiant Games", year: 2025, status: .active)
        hades.bought = true
        hades.serviceChosen = true
        for (minutes, daysAgo, source) in [(90.0, 14, DurationSource.measured), (60, 8, .estimated), (120, 4, .measured), (60, 1, .estimated)] {
            log(hades, .session, day(daysAgo, hour: 22), minutes: minutes, source)
        }
        context.insert(Purchase(itemID: hades.id, serviceID: steam.id, amount: 42, currencyCode: "SGD", homeRate: 1, date: longAgo))

        let history = item(.podcast, "The Rest Is History", creator: "Goalhanger", runtime: 60, status: .active, service: spotify)
        for (daysAgo, count) in [(11, 1), (5, 2)] {
            log(history, .episode, day(daysAgo, hour: 8), minutes: Double(count * 60), .derived, count: count)
        }

        let saga = item(.comic, "Saga, Vol. 1", creator: "Brian K. Vaughan", pages: 160, status: .active, free: .library)
        log(saga, .progress, day(6, hour: 20), minutes: 30, .estimated, percent: 38)

        // Linked to Netflix by guess, so its first log asks where it's from.
        let sinners = item(.film, "Sinners", creator: "Ryan Coogler", year: 2025, runtime: 137, status: .active, service: netflix, guessed: true)
        sinners.lastActivityAt = day(2, hour: 18)

        // An album on Spotify, played through most evenings.
        let album = item(
            .music, "Blue Lines", creator: "Massive Attack", year: 1991, runtime: 45, status: .active,
            service: spotify
        )
        for daysAgo in [13, 10, 7, 2] {
            log(album, .session, day(daysAgo, hour: 19), minutes: 45, .derived)
        }

        // Something else: a pottery class, timed.
        let pottery = item(.other, "Pottery class", status: .active, free: .gift)
        for daysAgo in [12, 5] {
            log(pottery, .session, day(daysAgo, hour: 10), minutes: 120, .measured)
        }

        // Finished this month
        let glassOnion = item(.film, "Glass Onion", creator: "Rian Johnson", year: 2022, runtime: 139, status: .finished, service: netflix)
        log(glassOnion, .finished, day(13), minutes: 139, .derived, rating: 4,
            note: "\u{201C}It's a dangerous thing to mistake speaking without thought for speaking your truth.\u{201D}")

        let hailMary = item(.book, "Project Hail Mary", creator: "Andy Weir", year: 2021, pages: 476, status: .finished, service: kindle)
        log(hailMary, .progress, day(17, hour: 23), minutes: 300, .estimated, percent: 84)
        log(hailMary, .finished, day(16, hour: 23), minutes: 114, .estimated, percent: 100, rating: 4.5,
            note: "Rocky is the best friend in fiction.")

        // Up next
        _ = item(.film, "Dune: Part Two", creator: "Denis Villeneuve", year: 2024, runtime: 166, status: .planned)
        _ = item(.game, "Blue Prince", year: 2025, status: .planned)
        // A paperback from somewhere, never said where: Value lists it as
        // linked to nothing.
        let beeSting = item(.book, "The Bee Sting", creator: "Paul Murray", year: 2023, pages: 656, status: .active)
        // The later day stays in this month, so Value lists it even early on.
        let recent = max(0, min(4, calendar.component(.day, from: now) - 1))
        for (percent, daysAgo, hour, minutes) in [(4.0, 9, 21, 66.0), (9, recent, recent == 0 ? 0 : 21, 82)] {
            log(beeSting, .progress, day(daysAgo, hour: hour), minutes: minutes, .estimated, percent: percent)
        }

        try? context.save()
    }
}
#endif
