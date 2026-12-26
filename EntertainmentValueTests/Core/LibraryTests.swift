import Foundation
import SwiftData
import Testing
@testable import EntertainmentValue

/// A clock the tests can move forward a day at a time.
@MainActor
final class TestClock {
    var date: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 20))!
    }

    func nextDay() {
        date = Calendar.current.date(byAdding: .day, value: 1, to: date)!
    }
}

@Suite("Library actions")
@MainActor
struct LibraryTests {
    let container: ModelContainer
    let clock = TestClock()
    var library: Library

    init() throws {
        container = try LibraryStore.makeContainer(url: nil)
        library = Library(context: container.mainContext)
        library.now = { [clock] in clock.date }
    }

    private func insert(_ item: Item) -> Item {
        container.mainContext.insert(item)
        return item
    }

    // MARK: Episodes

    @Test("Episodes on one day add up on one log")
    func episodesCount() throws {
        let show = insert(Item(kind: .tv, title: "Severance", runtimeMinutes: 50, status: .active))
        try library.addEpisodes(1, to: show)
        let log = try #require(try library.addEpisodes(1, to: show))
        #expect(log.count == 2)
        #expect(log.minutes == 100)
        #expect(log.durationSource == .derived)
        #expect(show.logs?.count == 1)

        clock.nextDay()
        try library.addEpisodes(1, to: show)
        #expect(show.logs?.count == 2)
        #expect(show.totalMinutes == 150)
    }

    @Test("Taking the last episode away removes the day")
    func episodesDown() throws {
        let show = insert(Item(kind: .podcast, title: "The Rest Is History", status: .active))
        try library.addEpisodes(1, to: show)
        let down = try library.addEpisodes(-1, to: show)
        #expect(down == nil)
        #expect(show.logs?.isEmpty == true)
        #expect(show.status == .active)
        // Nothing to take away from an empty day.
        #expect(try library.addEpisodes(-1, to: show) == nil)
    }

    // MARK: One-tap days

    @Test("Played toggles the day on and off")
    func playedToggle() throws {
        let game = insert(Item(kind: .game, title: "Hades II", status: .active))
        let on = try #require(try library.toggleDay(game))
        #expect(on.minutes == 60)
        #expect(on.durationSource == .estimated)
        #expect(try library.toggleDay(game) == nil)
        #expect(game.logs?.isEmpty == true)
    }

    @Test("A picked length replaces the one-tap guess")
    func sessionLength() throws {
        let game = insert(Item(kind: .game, title: "Elden Ring", status: .active))
        try library.toggleDay(game)
        let picked = try library.logSession(on: game, minutes: 120)
        #expect(picked.durationSource == .measured)
        #expect(game.logs?.count == 1)
        #expect(game.totalMinutes == 120)
    }

    @Test("Read with no position counts half an hour")
    func plainRead() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", status: .active))
        let log = try #require(try library.toggleDay(book))
        #expect(log.kind == .progress)
        #expect(log.percent == nil)
        #expect(log.minutes == 30)
    }

    // MARK: Reading

    @Test("Percentages count from where the day began")
    func percentages() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        let first = try library.setPercent(20, on: book)
        #expect(first.minutes == 90)

        clock.nextDay()
        var today = try library.setPercent(30, on: book)
        #expect(today.minutes == 45)
        // A second change on the same day updates the same log from the same start.
        today = try library.setPercent(35, on: book)
        #expect(today.minutes == 67.5)
        #expect(book.logs?.count == 2)
        #expect(book.percent(before: clock.date) == 20)
        #expect(book.currentPercent == 35)
    }

    @Test("Plus five per cent steps from today's position")
    func percentStep() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", status: .active))
        try library.setPercent(38, on: book)
        clock.nextDay()
        let step = try library.addPercent(to: book)
        #expect(step.percent == 43)
        let again = try library.addPercent(to: book)
        #expect(again.percent == 48)
        #expect(again.id == step.id)
    }

    @Test("Reaching 100% or the last page finishes the book")
    func finishByPosition() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 272, status: .active))
        try library.setPercent(90, on: book)
        clock.nextDay()
        let done = try library.setPercent(100, on: book)
        #expect(done.kind == .finished)
        #expect(book.status == .finished)

        let comic = insert(Item(kind: .comic, title: "Saga", pageCount: 160, status: .active))
        let last = try library.setPage(400, on: comic)
        #expect(last.kind == .finished)
        #expect(last.page == 160)
        #expect(comic.status == .finished)
    }

    @Test("Pages convert to a percentage when the length is known")
    func pagesToPercent() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 200, status: .active))
        let log = try library.setPage(50, on: book)
        #expect(log.percent == 25)
        #expect(log.minutes == 75)
    }

    @Test("Finishing a book with no page count still counts some time")
    func bookWithoutPages() throws {
        let book = insert(Item(kind: .book, title: "Unknown length", status: .active))
        let log = try library.finish(book)
        #expect(log.minutes > 0)
        #expect(log.durationSource == .estimated)
    }

    // MARK: Films

    @Test("Finishing a film uses its runtime")
    func film() throws {
        let film = insert(Item(kind: .film, title: "Sinners", runtimeMinutes: 137, status: .active))
        let log = try library.finish(film)
        #expect(log.minutes == 137)
        #expect(log.durationSource == .derived)
        #expect(film.status == .finished)
    }

    @Test("Part-watches on earlier days count towards a film's runtime")
    func partWatch() throws {
        let film = insert(Item(kind: .film, title: "Sinners", runtimeMinutes: 137, status: .active))
        let part = try library.logSession(on: film, minutes: 45)
        #expect(part.durationSource == .estimated)
        clock.nextDay()
        let finish = try library.finish(film)
        #expect(finish.minutes == 92)
        #expect(film.totalMinutes == 137)
    }

    @Test("Undoing a finish puts the item back in progress")
    func undoFinish() throws {
        let film = insert(Item(kind: .film, title: "Sinners", status: .active))
        let finish = try library.finish(film)
        #expect(film.status == .finished)
        try library.delete(finish)
        #expect(film.status == .active)
    }

    @Test("Logging again after a finish is a rewatch, and undoing a tap keeps it going")
    func rewatch() throws {
        let film = insert(Item(kind: .film, title: "Heat", status: .active))
        try library.finish(film)
        clock.nextDay()
        let session = try library.logSession(on: film, minutes: 30)
        #expect(film.status == .active)
        try library.delete(session)
        #expect(film.status == .active)
    }

    @Test("A second tap never wipes a day that holds more than a tap")
    func toggleKeepsDetail() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        let day = try library.setPercent(40, on: book)
        let tapped = try library.toggleDay(book)
        #expect(tapped?.id == day.id)
        #expect(book.logs?.count == 1)

        let game = insert(Item(kind: .game, title: "Hades II", status: .active))
        let finish = try library.finish(game)
        try library.rate(finish, rating: 4, note: nil)
        #expect(try library.toggleDay(game) != nil)
        #expect(game.logs?.count == 1)
    }

    @Test("Marking finished from the edit screen reuses today's log")
    func statusFinishedReusesToday() throws {
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 50, status: .active))
        try library.addEpisodes(2, to: show)
        try library.setStatus(.finished, for: show)
        #expect(show.logs?.count == 1)
        #expect(show.logs?.first?.kind == .finished)
        #expect(show.totalMinutes == 100)
        #expect(show.status == .finished)
    }

    @Test("A reread starts from nothing")
    func reread() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        try library.setPercent(100, on: book)
        #expect(book.status == .finished)
        clock.nextDay()
        try library.start(book)
        let step = try library.addPercent(to: book)
        #expect(step.percent == 5)
        #expect(step.kind == .progress)
        #expect(step.minutes == 22.5)
        #expect(book.status == .active)
    }

    @Test("Filling in an earlier day moves the next day's minutes")
    func backfill() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        let first = clock.date
        try library.setPercent(20, on: book)
        clock.nextDay()
        let middle = clock.date
        clock.nextDay()
        let last = try library.setPercent(40, on: book)
        #expect(last.minutes == 90)

        try library.setPercent(30, on: book, day: middle)
        #expect(last.minutes == 45)
        #expect(book.totalMinutes == ReadingMath.minutes(fromPercent: nil, toPercent: 40, pageCount: 300, kind: .book))

        // Removing the middle day puts the minutes back.
        if let log = book.log(on: middle) { try library.delete(log) }
        #expect(last.minutes == 90)
        _ = first
    }

    @Test("Removing a plain reading day leaves the finish at one sitting")
    func plainReadFinish() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", status: .active))
        book.progressMode = .read
        try library.toggleDay(book)
        clock.nextDay()
        let middle = clock.date
        try library.toggleDay(book)
        clock.nextDay()
        try library.toggleDay(book)
        clock.nextDay()
        let finish = try library.finish(book)
        #expect(finish.minutes == ReadingMath.plainReadMinutes)
        if let log = book.log(on: middle) { try library.delete(log) }
        #expect(finish.minutes == ReadingMath.plainReadMinutes)
    }

    @Test("Plain reading days after a position aren't counted twice by the finish")
    func plainReadAfterPosition() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        try library.setPercent(40, on: book)
        clock.nextDay()
        book.progressMode = .read
        try library.toggleDay(book)
        clock.nextDay()
        let finish = try library.finish(book)
        #expect(finish.minutes == ReadingMath.plainReadMinutes)
    }

    @Test("Removing an old finish leaves the reread's days alone")
    func rereadAfterRemovingFinish() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        try library.setPercent(90, on: book)
        clock.nextDay()
        let finish = try library.finish(book)
        clock.nextDay()
        let reread = try library.setPercent(30, on: book)
        let minutes = reread.minutes
        try library.delete(finish)
        #expect(reread.minutes == minutes)
    }

    @Test("Undoing a finish puts the day back as it was")
    func undoRestoresDay() throws {
        let game = insert(Item(kind: .game, title: "Hades II", status: .active))
        try library.logSession(on: game, minutes: 120)
        let state = library.dayState(of: game)
        let finish = try library.finish(game)
        try library.undoFinish(finish, restoring: state)
        #expect(game.logs?.count == 1)
        #expect(finish.kind == .session)
        #expect(finish.minutes == 120)
        #expect(game.status == .active)

        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        try library.setPercent(40, on: book)
        clock.nextDay()
        let day = try library.setPercent(45, on: book)
        let before = library.dayState(of: book)
        let minutes = day.minutes
        let done = try library.finish(book)
        try library.undoFinish(done, restoring: before)
        #expect(day.percent == 45)
        #expect(day.kind == .progress)
        #expect(day.minutes == minutes)
        #expect(done.id == day.id)
    }

    @Test("Undoing a stray Watched on a rewatch keeps it in progress")
    func undoRewatch() throws {
        let film = insert(Item(kind: .film, title: "Heat", runtimeMinutes: 170, status: .active))
        try library.finish(film)
        clock.nextDay()
        try library.setStatus(.active, for: film)
        let state = library.dayState(of: film)
        let stray = try library.finish(film)
        try library.undoFinish(stray, restoring: state)
        #expect(film.status == .active)
        #expect(film.logs?.count == 1)

        // Without the earlier state, the stray tap is still taken back.
        let again = try library.finish(film)
        try library.undoFinish(again)
        #expect(film.status == .active)
        #expect(film.logs?.count == 1)
    }

    @Test("Undoing a book's finish later leaves one plain sitting")
    func undoBookLater() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 300, status: .active))
        try library.setPercent(40, on: book)
        clock.nextDay()
        let done = try library.finish(book)
        // Done again on a day that's already finished: nothing to go back to.
        let state = library.dayState(of: book)
        let again = try library.finish(book)
        try library.undoFinish(again, restoring: state)
        #expect(done.kind == .progress)
        #expect(done.minutes == ReadingMath.plainReadMinutes)
        #expect(book.status == .active)
    }

    @Test("A new service moves this month's days, not earlier months")
    func serviceKeepsEarlierMonths() throws {
        let spotify = Service(name: "Spotify", startedAt: .distantPast)
        let apple = Service(name: "Apple Podcasts", startedAt: .distantPast)
        container.mainContext.insert(spotify)
        container.mainContext.insert(apple)
        let show = insert(Item(kind: .podcast, title: "Search Engine", status: .active))
        try library.setPaid(.service(spotify.id), for: show)
        let september = try #require(try library.addEpisodes(1, to: show, on: clock.date.addingTimeInterval(-30 * 86_400)))
        let october = try #require(try library.addEpisodes(1, to: show))
        try library.setPaid(.service(apple.id), for: show)
        #expect(october.serviceID == apple.id)
        #expect(september.serviceID == spotify.id)
    }

    @Test("Changing the running time or page count works guessed days out again")
    func lengthsRederive() throws {
        let show = insert(Item(kind: .tv, title: "Andor", status: .active))
        let log = try #require(try library.addEpisodes(2, to: show))
        #expect(log.minutes == 2 * MediaKind.tv.fallbackMinutes)
        try library.setLengths(runtime: 24, pageCount: nil, for: show)
        #expect(log.minutes == 48)

        let film = insert(Item(kind: .film, title: "Sinners", status: .active))
        let watched = try library.finish(film)
        try library.setLengths(runtime: 137, pageCount: nil, for: film)
        #expect(watched.minutes == 137)

        let book = insert(Item(kind: .book, title: "Piranesi", status: .active))
        let day = try library.setPercent(10, on: book)
        try library.setLengths(runtime: nil, pageCount: 600, for: book)
        #expect(day.minutes == ReadingMath.minutes(fromPercent: nil, toPercent: 10, pageCount: 600, kind: .book))
        #expect(day.page == 60)

        let game = insert(Item(kind: .game, title: "Hades II", status: .active))
        let session = try library.logSession(on: game, minutes: 95)
        try library.setLengths(runtime: 30, pageCount: nil, for: game)
        #expect(session.minutes == 95)
    }

    // MARK: Status

    @Test("Logging a shelved or planned item starts it again")
    func shelvedRestarts() throws {
        let show = insert(Item(kind: .tv, title: "Andor", status: .shelved))
        try library.addEpisodes(1, to: show)
        #expect(show.status == .active)

        let planned = insert(Item(kind: .game, title: "Blue Prince", status: .planned))
        try library.toggleDay(planned)
        #expect(planned.status == .active)
    }

    @Test("Removing a day from a shelved item leaves it shelved")
    func shelvedStays() throws {
        let show = insert(Item(kind: .tv, title: "Andor", status: .active))
        let log = try #require(try library.addEpisodes(1, to: show))
        try library.shelve(show)
        try library.delete(log)
        #expect(show.status == .shelved)
    }

    @Test("Marking something never logged finished adds no hours")
    func statusFinished() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 600, status: .active))
        try library.setStatus(.finished, for: book)
        #expect(book.status == .finished)
        #expect(book.totalMinutes == 0)
        #expect(book.logs?.count == 1)
    }

    @Test("Marking something part-way finished counts the rest today")
    func statusFinishedCountsRest() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 600, status: .active))
        try library.setPercent(40, on: book)
        clock.nextDay()
        try library.setStatus(.finished, for: book)
        #expect(book.logs?.count == 2)
        #expect(abs(book.totalMinutes - ReadingMath.minutes(fromPercent: nil, toPercent: 100, pageCount: 600, kind: .book)) < 0.01)

        let film = insert(Item(kind: .film, title: "Sinners", runtimeMinutes: 137, status: .active))
        try library.logSession(on: film, minutes: 45)
        clock.nextDay()
        try library.setStatus(.finished, for: film)
        #expect(film.totalMinutes == 137)
    }

    @Test("Adding something already finished adds no hours and isn't today's activity")
    func pastFinish() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 600, status: .active))
        let log = try library.recordPastFinish(book)
        #expect(log.minutes == 0)
        #expect(log.serviceID == nil)
        #expect(log.backdated)
        #expect(log.usage == nil)
        #expect(book.log(on: clock.date) == nil)
        #expect(book.status == .finished)

        // A reread after it starts from nothing.
        clock.nextDay()
        let step = try library.addPercent(to: book)
        #expect(step.percent == 5)
        #expect(book.status == .active)
    }

    // MARK: Recording from an agent or an import

    private var today: Date { Calendar.current.startOfDay(for: clock.date) }
    private func daysAgo(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: today)! }

    @Test("A recorded day merges with a tapped one without adding up")
    func recordMerges() throws {
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 50, status: .active))
        try library.addEpisodes(1, to: show)
        let entry = LogEntry(day: today, kind: .episode, count: 3, minutes: 120, durationSource: .measured)
        try library.record(entry, for: show, paid: .unknown, by: .agent)
        let log = try library.record(entry, for: show, paid: .unknown, by: .agent)
        #expect(show.logs?.count == 1)
        #expect(log.count == 3)
        #expect(log.minutes == 120)
        #expect(log.durationSource == .measured)
        #expect(log.origin == .you)

        // A better source wins over a bigger number.
        try library.record(LogEntry(day: today, kind: .episode, count: 2, minutes: 400, durationSource: .estimated), for: show, paid: .unknown, by: .agent)
        #expect(log.count == 3)
        #expect(log.minutes == 120)
    }

    @Test("The same id replaces the log; another item's id is refused")
    func recordReplaces() throws {
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 50, status: .active))
        let other = insert(Item(kind: .tv, title: "Severance", runtimeMinutes: 50, status: .active))
        let id = UUID()
        try library.record(LogEntry(id: id, day: daysAgo(2), kind: .episode, count: 3, minutes: 150, durationSource: .measured), for: show, paid: .free(.gift), by: .agent)
        let log = try library.record(LogEntry(id: id, day: daysAgo(2), kind: .episode, count: 1), for: show, paid: .unknown, by: .agent)
        #expect(log.id == id)
        #expect(log.count == 1)
        #expect(log.minutes == 50)
        #expect(log.durationSource == .derived)
        #expect(log.paid == .unknown)
        #expect(log.origin == .agent)

        #expect(throws: Library.LibraryError.self) {
            try library.record(LogEntry(id: id, day: daysAgo(2), kind: .episode, count: 5), for: other, paid: .unknown, by: .agent)
        }
        #expect(log.item?.id == show.id)
        #expect(other.logs?.isEmpty ?? true)
    }

    @Test("Without an id, a log is matched by item and day and gets a new id")
    func recordWithoutID() throws {
        let film = insert(Item(kind: .film, title: "Paddington 2", runtimeMinutes: 104))
        let log = try library.record(LogEntry(day: daysAgo(3), kind: .finished), for: film, paid: .unknown, by: .import)
        let again = try library.record(LogEntry(day: daysAgo(3), kind: .finished, rating: 5), for: film, paid: .unknown, by: .import)
        #expect(again.id == log.id)
        #expect(film.logs?.count == 1)
        #expect(log.minutes == 104)
        #expect(log.durationSource == .derived)
        #expect(log.rating == 5)
        #expect(film.status == .finished)
    }

    @Test("Paid is stored as given: bought, guessed and unknown stay apart")
    func recordPaid() throws {
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        container.mainContext.insert(netflix)
        let seen = insert(Item(kind: .film, title: "One", status: .active))
        try library.setPaid(.service(netflix.id), for: seen)
        try library.finish(seen)

        let bought = insert(Item(kind: .game, title: "Hades II"))
        let boughtLog = try library.record(LogEntry(day: daysAgo(1), kind: .session), for: bought, paid: .bought(), by: .agent)
        #expect(boughtLog.paid == .bought(guessed: false))

        // No guessing from the service used last.
        let unknown = insert(Item(kind: .film, title: "Two"))
        let unknownLog = try library.record(LogEntry(day: daysAgo(1), kind: .finished), for: unknown, paid: .unknown, by: .agent)
        #expect(unknownLog.paid == .unknown)
        #expect(unknown.serviceID == nil)

        let guessed = insert(Item(kind: .film, title: "Three"))
        let guessedLog = try library.record(LogEntry(day: daysAgo(1), kind: .finished), for: guessed, paid: .service(netflix.id, guessed: true), by: .agent)
        #expect(guessedLog.serviceGuessed)

        // Paid only fills a gap.
        try library.record(LogEntry(day: daysAgo(1), kind: .finished), for: guessed, paid: .free(.gift), by: .agent)
        #expect(guessedLog.paid == .service(netflix.id, guessed: true))

        #expect(throws: Library.LibraryError.self) {
            try library.record(LogEntry(day: daysAgo(1), kind: .finished), for: guessed, paid: .service(UUID()), by: .agent)
        }
    }

    @Test("An item's paid can be set as a guess")
    func setPaidGuessed() throws {
        let disney = Service(name: "Disney+", startedAt: .distantPast)
        container.mainContext.insert(disney)
        let show = insert(Item(kind: .tv, title: "Andor"))
        try library.setPaid(.service(disney.id, guessed: true), for: show)
        #expect(show.paid == .service(disney.id, guessed: true))
        #expect(!show.serviceChosen)
        try library.setPaid(.bought(), for: show)
        #expect(show.paid == .bought(guessed: false))
        #expect(show.serviceID == nil)
    }

    @Test("A backdated finish only meets another backdated finish")
    func recordBackdated() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 272, status: .active))
        try library.record(LogEntry(day: daysAgo(4), kind: .progress, percent: 40), for: book, paid: .unknown, by: .import)
        let entry = LogEntry(day: daysAgo(4), kind: .finished, rating: 4.5, backdated: true)
        try library.record(entry, for: book, paid: .unknown, by: .import)
        let finish = try library.record(entry, for: book, paid: .unknown, by: .import)
        #expect(book.logs?.count == 2)
        #expect(finish.backdated)
        #expect(finish.minutes == 0)
        #expect(finish.percent == 100)
        #expect(book.status == .finished)
    }

    @Test("Old history doesn't bring a shelved item back")
    func recordKeepsShelved() throws {
        let game = insert(Item(kind: .game, title: "Outer Wilds", status: .active))
        try library.toggleDay(game)
        try library.shelve(game)
        try library.record(LogEntry(day: daysAgo(10), kind: .session, minutes: 90, durationSource: .measured), for: game, paid: .unknown, by: .import)
        #expect(game.status == .shelved)
    }

    @Test("Entries that break the format are refused")
    func recordRefuses() throws {
        let book = insert(Item(kind: .book, title: "Piranesi"))
        let bad = [
            LogEntry(day: daysAgo(1), kind: .progress, percent: 140),
            LogEntry(day: daysAgo(1), kind: .progress, minutes: 30),
            LogEntry(day: daysAgo(1), kind: .progress, rating: 4),
            LogEntry(day: daysAgo(1), kind: .finished, rating: 4.3),
            LogEntry(day: Calendar.current.date(byAdding: .day, value: 2, to: today)!, kind: .progress),
        ]
        for entry in bad {
            #expect(throws: Library.LibraryError.self) { try library.record(entry, for: book, paid: .unknown, by: .agent) }
        }
        #expect(book.logs?.isEmpty ?? true)
    }

    @Test("A medium from a newer version is never logged or rewritten")
    func unknownKind() throws {
        let item = insert(Item(kind: .film, title: "Blue"))
        item.kindRaw = "audiobook"
        #expect(throws: Library.LibraryError.self) { try library.toggleDay(item) }
        #expect(throws: Library.LibraryError.self) {
            try library.record(LogEntry(day: today, kind: .session), for: item, paid: .unknown, by: .agent)
        }
        #expect(throws: Library.LibraryError.self) {
            try library.setLengths(runtime: 120, pageCount: nil, for: item)
        }
        #expect(item.kindRaw == "audiobook")
        #expect(item.logs?.isEmpty ?? true)

        try library.rename(item, to: "Blue Album")
        try library.setPaid(.free(.gift), for: item)
        try library.setStatus(.shelved, for: item)
        #expect(item.title == "Blue Album")
        #expect(item.paid == .free(.gift, guessed: false))
        #expect(item.status == .shelved)
        try library.setStatus(.finished, for: item)
        #expect(item.status == .finished)
        #expect(item.logs?.isEmpty ?? true)
        #expect(item.kindRaw == "audiobook")
    }

    @Test("A past finish lands on its day and only finishes when nothing came later")
    func pastFinishOnDay() throws {
        let film = insert(Item(kind: .film, title: "Heat"))
        let log = try library.recordPastFinish(film, on: daysAgo(30))
        #expect(Calendar.current.isDate(log.date, inSameDayAs: daysAgo(30)))
        #expect(film.status == .finished)

        let show = insert(Item(kind: .tv, title: "Andor", status: .active))
        try library.addEpisodes(1, to: show)
        try library.recordPastFinish(show, on: daysAgo(30))
        #expect(show.status == .active)
    }

    @Test("Typing the same title twice finds the first one")
    func manualDedupe() throws {
        let first = try library.addManually(kind: .tv, title: "The Bear", status: .planned)
        let again = try library.addManually(kind: .tv, title: "  the bear! ", status: .active)
        let film = try library.addManually(kind: .film, title: "The Bear", status: .planned)
        #expect(again.id == first.id)
        #expect(first.status == .active)
        #expect(film.id != first.id)
    }

    @Test("Sending a log again keeps a rating added in the app and leaves the item alone")
    func resendKeepsRatingAndStatus() throws {
        let film = insert(Item(kind: .film, title: "Heat", runtimeMinutes: 170))
        let id = UUID()
        let entry = LogEntry(id: id, day: daysAgo(2), kind: .finished)
        let log = try library.record(entry, for: film, paid: .unknown, by: .agent)
        try library.rate(log, rating: 4, note: "Great")
        try library.start(film)
        try library.record(entry, for: film, paid: .unknown, by: .agent)
        #expect(log.rating == 4)
        #expect(log.note == "Great")
        #expect(film.status == .active)
    }

    @Test("Timed reading isn't recalculated when an earlier day arrives later")
    func measuredReadingKept() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 272, status: .active))
        let finish = try library.record(LogEntry(day: daysAgo(1), kind: .finished, minutes: 140, durationSource: .measured), for: book, paid: .unknown, by: .agent)
        try library.record(LogEntry(day: daysAgo(4), kind: .progress, percent: 38), for: book, paid: .unknown, by: .agent)
        #expect(finish.minutes == 140)
    }

    @Test("Running the same reading days twice changes nothing")
    func readingRerun() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 300, status: .active))
        let entries = [
            LogEntry(day: daysAgo(3), kind: .progress, percent: 20, minutes: 30, durationSource: .estimated),
            LogEntry(day: daysAgo(2), kind: .progress, percent: 40, minutes: 30, durationSource: .estimated),
        ]
        for entry in entries { try library.record(entry, for: book, paid: .unknown, by: .import) }
        let first = book.dayLogs.map(\.minutes)
        for entry in entries { try library.record(entry, for: book, paid: .unknown, by: .import) }
        #expect(book.dayLogs.map(\.minutes) == first)
        #expect(first == [30, 30])
    }

    @Test("A part-watch recorded after the finish takes its time off the finish")
    func filmPartWatchLater() throws {
        let film = insert(Item(kind: .film, title: "Heat", runtimeMinutes: 104))
        let finish = try library.record(LogEntry(day: daysAgo(1), kind: .finished), for: film, paid: .unknown, by: .agent)
        try library.record(LogEntry(day: daysAgo(3), kind: .session, minutes: 40, durationSource: .measured), for: film, paid: .unknown, by: .agent)
        #expect(finish.minutes == 64)
        #expect(film.totalMinutes == 104)
    }

    @Test("Moving a log by id works out the day after its old place again")
    func moveRecalculatesOldPlace() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 400, status: .active))
        let id = UUID()
        try library.record(LogEntry(id: id, day: daysAgo(5), kind: .progress, percent: 40), for: book, paid: .unknown, by: .agent)
        let middle = try library.record(LogEntry(day: daysAgo(3), kind: .progress, percent: 60), for: book, paid: .unknown, by: .agent)
        let before = middle.minutes
        try library.record(LogEntry(id: id, day: daysAgo(1), kind: .progress, percent: 70), for: book, paid: .unknown, by: .agent)
        // Nothing comes before the middle day now, so it covers 0 to 60%.
        #expect(middle.minutes > before)
    }

    @Test("An agent never brings a shelved item back")
    func recordNeverUnshelves() throws {
        let game = insert(Item(kind: .game, title: "Outer Wilds", status: .active))
        try library.shelve(game)
        try library.record(LogEntry(day: daysAgo(1), kind: .session, minutes: 60, durationSource: .measured), for: game, paid: .unknown, by: .agent)
        #expect(game.status == .shelved)
    }

    @Test("Changing an item's service leaves days that named their own")
    func setPaidKeepsNamedDays() throws {
        let disney = Service(name: "Disney+", startedAt: .distantPast)
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        container.mainContext.insert(disney)
        container.mainContext.insert(netflix)
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 45, status: .active))
        try library.setPaid(.service(disney.id), for: show)
        let borrowed = try library.record(LogEntry(day: daysAgo(1), kind: .episode), for: show, paid: .free(.borrowed), by: .agent)
        let tapped = try #require(try library.addEpisodes(1, to: show))
        try library.setPaid(.service(netflix.id), for: show)
        #expect(borrowed.paid == .free(.borrowed, guessed: false))
        #expect(tapped.serviceID == netflix.id)
    }

    @Test("Filling in an old day doesn't pin a service that has since ended")
    func backfillDoesNotPin() throws {
        let calendar = Calendar.current
        let disney = Service(name: "Disney+", startedAt: .distantPast)
        disney.cancelledAt = daysAgo(20)
        let netflix = Service(name: "Netflix", startedAt: daysAgo(19))
        container.mainContext.insert(disney)
        container.mainContext.insert(netflix)
        let old = insert(Item(kind: .tv, title: "Old", status: .active))
        try library.setPaid(.service(disney.id), for: old)
        try library.addEpisodes(1, to: old, on: daysAgo(30))
        let recent = insert(Item(kind: .tv, title: "Recent", status: .active))
        try library.setPaid(.service(netflix.id), for: recent)
        try library.addEpisodes(1, to: recent, on: daysAgo(2))

        let show = insert(Item(kind: .tv, title: "New", status: .active))
        let past = try #require(try library.addEpisodes(1, to: show, on: daysAgo(25)))
        #expect(past.serviceID == disney.id)
        #expect(show.serviceID == nil)
        let today = try #require(try library.addEpisodes(1, to: show))
        #expect(today.serviceID == netflix.id)
        #expect(calendar.isDate(today.date, inSameDayAs: clock.date))
    }

    @Test("Titles with no letters or digits aren't treated as the same thing")
    func symbolTitles() throws {
        let first = try library.addManually(kind: .film, title: "!!!", status: .planned)
        let second = try library.addManually(kind: .film, title: "???", status: .planned)
        #expect(first.id != second.id)
    }

    @Test("A backdated finish dropped between reading days starts the next one afresh")
    func backdatedFinishRecalculates() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 400, status: .active))
        try library.record(LogEntry(day: daysAgo(6), kind: .progress, percent: 20), for: book, paid: .unknown, by: .import)
        let later = try library.record(LogEntry(day: daysAgo(2), kind: .progress, percent: 40), for: book, paid: .unknown, by: .import)
        let before = later.minutes
        try library.record(LogEntry(day: daysAgo(4), kind: .finished, backdated: true), for: book, paid: .unknown, by: .import)
        #expect(later.minutes == before * 2)
    }

    @Test("A finish moved before later days leaves the item in progress")
    func movedFinishStatus() throws {
        let game = insert(Item(kind: .game, title: "Hades II"))
        let id = UUID()
        try library.record(LogEntry(day: daysAgo(4), kind: .session, minutes: 60, durationSource: .measured), for: game, paid: .unknown, by: .import)
        try library.record(LogEntry(id: id, day: daysAgo(2), kind: .finished, backdated: true), for: game, paid: .unknown, by: .import)
        #expect(game.status == .finished)
        try library.record(LogEntry(id: id, day: daysAgo(6), kind: .finished, backdated: true), for: game, paid: .unknown, by: .import)
        #expect(game.status == .active)
    }

    @Test("A page from an import moves a percentage day forward")
    func mergePageAndPercent() throws {
        let book = insert(Item(kind: .book, title: "Dune", pageCount: 400, status: .active))
        let log = try library.setPercent(20, on: book)
        try library.record(LogEntry(day: today, kind: .progress, page: 200), for: book, paid: .unknown, by: .agent)
        #expect(log.page == 200)
        #expect(log.percent == 50)
    }

    // MARK: Honest value

    @Test("A rating covers every day of that read, and only that read")
    func ratingCoversTheRun() throws {
        let book = insert(Item(kind: .book, title: "Piranesi", pageCount: 272, status: .active))
        let first = try library.setPercent(30, on: book, day: daysAgo(3))
        let second = try library.setPercent(60, on: book, day: daysAgo(2))
        let finish = try library.finish(book, on: daysAgo(1))
        try library.rate(finish, rating: 5, note: nil)
        let reread = try library.setPercent(10, on: book)
        #expect(first.usage?.rating == 5)
        #expect(second.usage?.rating == 5)
        #expect(finish.usage?.rating == 5)
        #expect(reread.usage?.rating == nil)
    }

    @Test("A time you set is kept as yours, and a film's finish counts the rest")
    func editMinutes() throws {
        let film = insert(Item(kind: .film, title: "Heat", runtimeMinutes: 170, status: .active))
        let part = try library.logSession(on: film, minutes: 60, on: daysAgo(2))
        let finish = try library.finish(film, on: daysAgo(1))
        #expect(finish.minutes == 110)
        try library.setMinutes(90, for: part)
        #expect(part.minutes == 90)
        #expect(part.durationSource == .measured)
        #expect(finish.minutes == 80)
    }

    @Test("Saying where something's from fills that month's unlinked days")
    func fillUnlinkedMonth() throws {
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        container.mainContext.insert(netflix)
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 45, status: .active))
        let old = try #require(try library.addEpisodes(1, to: show, on: daysAgo(40)))
        try library.addEpisodes(1, to: show)
        #expect(old.paid == .unknown)
        let month = MonthKey(old.date)
        try library.setPaid(.service(netflix.id), for: show, filling: month.interval())
        #expect(old.paid == .service(netflix.id, guessed: false))
    }

    @Test("An answer for an earlier month leaves a named source and this month alone")
    func fillLeavesNamedSource() throws {
        let disney = Service(name: "Disney+", startedAt: .distantPast)
        container.mainContext.insert(disney)
        let show = insert(Item(kind: .tv, title: "Andor", runtimeMinutes: 45, status: .active))
        let old = try #require(try library.addEpisodes(1, to: show, on: daysAgo(40)))
        let current = try #require(try library.addEpisodes(1, to: show))
        try library.setPaid(.service(disney.id), for: show)
        #expect(old.paid == .unknown)
        try library.setPaid(.free(.borrowed), for: show, filling: MonthKey(old.date).interval())
        #expect(old.paid == .free(.borrowed, guessed: false))
        #expect(current.paid == .service(disney.id, guessed: false))
        #expect(show.paid == .service(disney.id, guessed: false))
    }

    @Test("A finish from before you started logging doesn't rate the days logged since")
    func backdatedRatingStaysPut() throws {
        let film = insert(Item(kind: .film, title: "Heat", runtimeMinutes: 170))
        let past = try library.recordPastFinish(film, on: daysAgo(1))
        try library.rate(past, rating: 5, note: nil)
        let earlier = try library.logSession(on: film, minutes: 30, on: daysAgo(3))
        #expect(earlier.usage?.rating == nil)
    }

    @Test("A service only takes the days it was running on")
    func setPaidSkipsDaysOutsideService() throws {
        let hbo = Service(name: "HBO", startedAt: .distantPast)
        hbo.cancelledAt = daysAgo(20)
        container.mainContext.insert(hbo)
        let show = insert(Item(kind: .tv, title: "Succession", runtimeMinutes: 60, status: .active))
        let early = try #require(try library.addEpisodes(1, to: show, on: daysAgo(30)))
        let late = try #require(try library.addEpisodes(1, to: show, on: daysAgo(2)))
        try library.setPaid(.service(hbo.id), for: show, filling: MonthKey(early.date).interval())
        #expect(early.paid == .service(hbo.id, guessed: false))
        #expect(late.paid == .unknown)
    }

    // MARK: Music and other

    @Test("A listen counts the album's length, and follows it when the length changes")
    func musicListen() throws {
        let album = insert(Item(kind: .music, title: "Blue Lines", runtimeMinutes: 38, status: .active))
        let log = try #require(try library.toggleDay(album))
        #expect(log.minutes == 38)
        #expect(log.durationSource == .derived)
        #expect(LogDetail.short(kind: .music, logKind: log.kind, count: log.count, percent: nil, page: nil, minutes: log.minutes, measured: false) == "listened")
        // A part-listen from an agent keeps its time when the length changes.
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let part = try library.record(
            LogEntry(day: yesterday, kind: .session, minutes: 12, durationSource: .estimated),
            for: album, paid: .unknown, by: .agent
        )
        try library.setLengths(runtime: 52, pageCount: nil, for: album)
        #expect(log.minutes == 52)
        #expect(part.minutes == 12)
        // Passing through its length doesn't capture it either.
        try library.setLengths(runtime: 12, pageCount: nil, for: album)
        try library.setLengths(runtime: 52, pageCount: nil, for: album)
        #expect(part.minutes == 12)
        #expect(part.durationSource == .estimated)
        // A second tap takes the day back.
        #expect(try library.toggleDay(album) == nil)
        #expect(album.logs?.map(\.minutes) == [12])
    }

    @Test("Finishing an album the day you listened follows a later length")
    func musicFinishFollowsLength() throws {
        let album = insert(Item(kind: .music, title: "Blue Lines", status: .active))
        _ = try library.toggleDay(album)
        let before = library.dayState(of: album)
        let finish = try library.finish(album)
        #expect(finish.minutes == 45)
        try library.setLengths(runtime: 38, pageCount: nil, for: album)
        #expect(finish.minutes == 38)
        #expect(finish.durationSource == .derived)
        // Undoing the finish keeps the new length, not the old guess.
        try library.undoFinish(finish, restoring: before)
        #expect(finish.kind == .session)
        #expect(finish.minutes == 38)
        #expect(finish.durationSource == .derived)
    }

    @Test("Other things log like a game, and a timed session stays")
    func otherSession() throws {
        let other = insert(Item(kind: .other, title: "Pottery class", status: .active))
        let tap = try #require(try library.toggleDay(other))
        #expect(tap.minutes == 60)
        #expect(tap.durationSource == .estimated)
        let timed = try library.logSession(on: other, minutes: 120)
        #expect(timed.minutes == 120)
        #expect(timed.durationSource == .measured)
        #expect(LogDetail.short(kind: .other, logKind: .session, count: 1, percent: nil, page: nil, minutes: 120, measured: true) == "did it 2h")
    }

    // MARK: Services

    @Test("A new item takes the service last used for its medium")
    func lastUsedService() throws {
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        container.mainContext.insert(netflix)
        let first = insert(Item(kind: .film, title: "One", status: .active))
        try library.setPaid(.service(netflix.id), for: first)
        try library.finish(first)

        let second = insert(Item(kind: .film, title: "Two", status: .active))
        let log = try library.finish(second)
        #expect(log.serviceID == netflix.id)
        #expect(second.serviceID == netflix.id)

        let book = insert(Item(kind: .book, title: "Three", status: .active))
        let bookLog = try library.addPercent(to: book)
        #expect(bookLog.serviceID == nil)
    }

    @Test("Free items keep their reason on each log")
    func freeReason() throws {
        let book = insert(Item(kind: .book, title: "Tomorrow", status: .active))
        try library.setPaid(.free(.library), for: book)
        let log = try library.setPercent(10, on: book)
        #expect(log.freeReason == .library)
        #expect(log.usage?.freeReason == .library)
    }

    @Test("A free item is never linked to the last-used subscription")
    func freeItemNotAutoLinked() throws {
        let kindle = Service(name: "Kindle Unlimited", startedAt: .distantPast)
        container.mainContext.insert(kindle)
        let paid = insert(Item(kind: .book, title: "Paid", status: .active))
        try library.setPaid(.service(kindle.id), for: paid)
        try library.setPercent(10, on: paid)

        let borrowed = insert(Item(kind: .book, title: "Borrowed", status: .active))
        try library.setPaid(.free(.library), for: borrowed)
        let log = try library.setPercent(10, on: borrowed)
        #expect(log.serviceID == nil)
        #expect(log.freeReason == .library)
        #expect(borrowed.serviceID == nil)
    }

    @Test("Changing the service moves the current watch with it")
    func serviceRelinks() throws {
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        let disney = Service(name: "Disney+", startedAt: .distantPast)
        container.mainContext.insert(netflix)
        container.mainContext.insert(disney)
        let older = insert(Item(kind: .film, title: "Heat", status: .active))
        try library.setPaid(.service(netflix.id), for: older)
        try library.finish(older)

        let film = insert(Item(kind: .film, title: "Sinners", status: .active))
        let watched = try library.finish(film)
        #expect(watched.serviceID == netflix.id)
        try library.setPaid(.service(disney.id), for: film)
        #expect(watched.serviceID == disney.id)
        try library.setPaid(.free(.library), for: film)
        #expect(watched.serviceID == nil)
        #expect(watched.freeReason == .library)

        // A rewatch moves; the first watch keeps its link.
        clock.nextDay()
        let second = try library.logSession(on: older, minutes: 30)
        try library.setPaid(.service(disney.id), for: older)
        #expect(second.serviceID == disney.id)
        #expect(older.dayLogs.first?.serviceID == netflix.id)
    }

    @Test("A deleted service is unlinked and a cancelled one is not reused")
    func staleService() throws {
        let netflix = Service(name: "Netflix", startedAt: .distantPast)
        container.mainContext.insert(netflix)
        let film = insert(Item(kind: .film, title: "Heat", status: .active))
        try library.setPaid(.service(netflix.id), for: film)
        try library.logSession(on: film, minutes: 30)
        try library.delete(netflix)
        #expect(film.serviceID == nil)
        #expect(film.logs?.allSatisfy { $0.serviceID == nil } == true)

        let disney = Service(name: "Disney+", startedAt: .distantPast)
        disney.cancelledAt = .distantPast
        container.mainContext.insert(disney)
        let show = insert(Item(kind: .tv, title: "Andor", status: .active))
        try library.setPaid(.service(disney.id), for: show)
        let log = try #require(try library.addEpisodes(1, to: show))
        #expect(log.serviceID == nil)
    }

    @Test("Something bought outright is not linked to a subscription")
    func purchasedNotLinked() throws {
        let pass = Service(name: "Game Pass", startedAt: .distantPast)
        container.mainContext.insert(pass)
        let first = insert(Item(kind: .game, title: "Halo", status: .active))
        try library.setPaid(.service(pass.id), for: first)
        try library.logSession(on: first, minutes: 60)

        let bought = insert(Item(kind: .game, title: "Hades II", status: .active))
        container.mainContext.insert(Purchase(itemID: bought.id, serviceID: nil, amount: 42, currencyCode: "SGD", homeRate: 1))
        let log = try library.logSession(on: bought, minutes: 60)
        #expect(log.serviceID == nil)
    }

    // MARK: Ratings and prices

    @Test("Ratings snap to half stars")
    func ratings() throws {
        let film = insert(Item(kind: .film, title: "Sinners", status: .active))
        let log = try library.finish(film)
        try library.rate(log, rating: 4.3, note: "  ")
        #expect(log.rating == 4.5)
        #expect(log.note == nil)
        try library.rate(log, rating: 0.1, note: "\u{201C}Stack the deck.\u{201D}")
        #expect(log.rating == 0.5)
        #expect(log.isQuote)
    }

    @Test("Service prices keep their history")
    func priceHistory() {
        let service = Service(name: "Netflix", price: PricePoint(from: .distantPast, amount: 18, currencyCode: "SGD", homeRate: 1))
        service.setPrice(PricePoint(from: Date(timeIntervalSince1970: 1_700_000_000), amount: 20, currencyCode: "SGD", homeRate: 1))
        #expect(service.prices.map(\.amount) == [18, 20])
        #expect(service.currentPrice?.amount == 20)
    }

    // MARK: The log screen

    @Test("Empty days fold into runs and today always shows")
    func logSections() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = (0..<5).map { calendar.date(byAdding: .day, value: -$0, to: today)! }
        let show = insert(Item(kind: .tv, title: "Andor", status: .active))
        let log = Log(item: show, kind: .episode, date: days[3], minutes: 50, durationSource: .derived)
        container.mainContext.insert(log)
        let sections = LogSection.build(days: days, logsByDay: [days[3]: [log]])
        // Today (empty), a gap of two days, the logged day, a gap of one.
        #expect(sections.count == 4)
        if case let .gap(first, last) = sections[1].content {
            #expect(first == days[2])
            #expect(last == days[1])
        } else {
            Issue.record("Expected a gap")
        }
    }

    @Test("Best value comes first, idle and free services last")
    func ranking() {
        let cheap = ServiceValue(serviceID: UUID(), charge: 10, minutes: 600, estimatedMinutes: 0, finishes: 0)
        let dear = ServiceValue(serviceID: UUID(), charge: 20, minutes: 60, estimatedMinutes: 0, finishes: 0)
        let idle = ServiceValue(serviceID: UUID(), charge: 11, minutes: 0, estimatedMinutes: 0, finishes: 0)
        let trial = ServiceValue(serviceID: UUID(), charge: 0, minutes: 300, estimatedMinutes: 0, finishes: 0)
        let ranked = ValueRanking.sorted([trial, idle, dear, cheap]).map(\.serviceID)
        #expect(ranked == [cheap.serviceID, dear.serviceID, idle.serviceID, trial.serviceID])
    }
}
