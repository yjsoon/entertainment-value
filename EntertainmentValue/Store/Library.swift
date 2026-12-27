import Foundation
import SwiftData

/// All writes go through here so every log follows the same rules: one log
/// per item per day, the service is worked out for the day logged, and
/// nothing is required.
///
/// Where things live:
/// - A rating and note belong to a finish log and cover that whole watch,
///   read or playthrough.
/// - Each log records who wrote it (`origin`) and whether its service or
///   free reason was named or guessed (`serviceChosen`). In-app taps may
///   guess from the service last used; agent and import writes go through
///   `record`, which never guesses.
@MainActor
struct Library {
    let context: ModelContext
    var now: () -> Date = { .now }
    var calendar: Calendar = .current
    /// Saves after every change. Turn it off to make many changes, such as
    /// an import, and call `save()` once at the end.
    var autosave = true

    enum LibraryError: LocalizedError {
        /// The item's medium was written by a newer version of the app.
        case unknownKind(String)
        /// A log id that already belongs to a different item.
        case logBelongsToAnotherItem(UUID)
        /// A service id that isn't in the library.
        case unknownService(UUID)
        /// A log that breaks the format's rules, such as a negative length.
        case invalidEntry(String)

        var errorDescription: String? {
            switch self {
            case let .unknownKind(raw): "This version doesn't know how to log \u{201C}\(raw)\u{201D}. Update the app to log it."
            case .logBelongsToAnotherItem: "That log belongs to something else in your library."
            case .unknownService: "That service isn't in your library."
            case let .invalidEntry(reason): reason
            }
        }
    }

    func save() throws {
        try context.save()
    }

    private func saveIfNeeded() throws {
        if autosave { try context.save() }
    }

    // MARK: Adding

    @discardableResult
    func add(_ result: MetadataSearchResult, status: ItemStatus) throws -> Item {
        if let existing = try existingItem(for: result) {
            if status == .active, existing.status != .active {
                existing.status = .active
                existing.lastActivityAt = now()
            }
            try saveIfNeeded()
            return existing
        }
        let kind = MediaKind(metadataType: result.mediaType)
        let item = Item(
            kind: kind,
            title: result.title,
            creator: result.creators.first,
            year: result.releaseYear,
            artworkURL: result.coverImageURL ?? result.thumbnailImageURL,
            provider: result.id.provider,
            externalID: result.id.externalID,
            runtimeMinutes: result.durationMinutes,
            pageCount: result.pageCount,
            seasonCount: result.seasonCount,
            status: status,
            now: now()
        )
        context.insert(item)
        try saveIfNeeded()
        return item
    }

    @discardableResult
    func addManually(kind: MediaKind, title: String, status: ItemStatus) throws -> Item {
        // The same title typed twice is the same thing.
        let key = Self.matchKey(title)
        let kindRaw = kind.rawValue
        let sameKind = try context.fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.kindRaw == kindRaw }))
        if !key.isEmpty, let existing = sameKind.first(where: { Self.matchKey($0.title) == key }) {
            if status == .active, existing.status != .active {
                existing.status = .active
                existing.lastActivityAt = now()
            }
            try saveIfNeeded()
            return existing
        }
        let item = Item(kind: kind, title: title, status: status, now: now())
        context.insert(item)
        try saveIfNeeded()
        return item
    }

    /// A title with case, spacing and punctuation ignored.
    static func matchKey(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    func rename(_ item: Item, to title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.title else { return }
        item.title = trimmed
        item.updatedAt = now()
        try saveIfNeeded()
    }

    /// Fills in runtime, page count and seasons once details arrive.
    func applyDetails(_ details: MetadataItemDetails, to item: Item) throws {
        let result = details.result
        if item.seasonCount == nil { item.seasonCount = result.seasonCount }
        if item.creator == nil { item.creator = result.creators.first }
        try setLengths(
            runtime: item.runtimeMinutes ?? result.durationMinutes,
            pageCount: item.pageCount ?? result.pageCount,
            for: item
        )
    }

    /// Sets the running time (or typical episode) and page count. Days logged
    /// with a guessed length are worked out again; timed sessions stay.
    func setLengths(runtime: Int?, pageCount: Int?, for item: Item) throws {
        try requireKnownKind(item)
        let changed = item.runtimeMinutes != runtime || item.pageCount != pageCount
        let oldPlain = plainTapMinutes(for: item)
        item.runtimeMinutes = runtime
        item.pageCount = pageCount
        item.updatedAt = now()
        if changed { rederiveMinutes(of: item, oldPlain: oldPlain) }
        try saveIfNeeded()
    }

    private func existingItem(for result: MetadataSearchResult) throws -> Item? {
        let provider: String? = result.id.provider.rawValue
        let externalID: String? = result.id.externalID
        var descriptor = FetchDescriptor<Item>(
            predicate: #Predicate { $0.providerRaw == provider && $0.externalID == externalID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: Logging a day

    /// Adds or takes away episodes on a day. Going to zero removes the day.
    @discardableResult
    func addEpisodes(_ delta: Int, to item: Item, on day: Date? = nil) throws -> Log? {
        try requireKnownKind(item)
        let day = day ?? now()
        let existing = item.log(on: day, calendar: calendar)
        guard existing != nil || delta > 0 else { return nil }
        let log = existing ?? makeLog(item, kind: .episode, on: day, minutes: 0, source: .estimated, count: 0)
        log.count = max(0, log.count + delta)
        if log.count == 0, log.kind != .finished {
            try delete(log)
            return nil
        }
        let runtime = item.runtimeMinutes.map(Double.init)
        log.minutes = Double(log.count) * (runtime ?? item.kind.fallbackMinutes)
        log.durationSource = runtime == nil ? .estimated : .derived
        try touch(item, logged: day)
        return log
    }

    /// "Played" and "read" with no position: one tap logs the day, a second
    /// tap removes it.
    @discardableResult
    func toggleDay(_ item: Item, on day: Date? = nil) throws -> Log? {
        try requireKnownKind(item)
        let day = day ?? now()
        if let existing = item.log(on: day, calendar: calendar) {
            // Only a plain "read" or "played" is undone by a second tap. A day
            // with a position, a finish, a rating, a note or a timed length is
            // left alone; the screen asks before removing it.
            guard Self.isPlainTap(existing) else { return existing }
            try delete(existing)
            return nil
        }
        let (minutes, source) = plainTapMinutes(for: item)
        let kind: LogKind = item.kind.isPaged ? .progress : .session
        let log = makeLog(item, kind: kind, on: day, minutes: minutes, source: source)
        try touch(item, logged: day)
        return log
    }

    /// A one-tap day: a plain read, a typical sitting, or one play of an
    /// album whose length is known.
    private func plainTapMinutes(for item: Item) -> (Double, DurationSource) {
        if item.kind.isPaged { return (ReadingMath.plainReadMinutes, .estimated) }
        if item.kind == .music, let runtime = item.runtimeMinutes, runtime > 0 { return (Double(runtime), .derived) }
        return (item.kind.fallbackMinutes, .estimated)
    }

    /// True when a day's log holds nothing but a one-tap "read" or "played".
    static func isPlainTap(_ log: Log) -> Bool {
        log.kind != .finished && log.percent == nil && log.page == nil
            && log.rating == nil && log.note == nil && log.durationSource != .measured
    }

    /// A sitting of a chosen length. Replaces a one-tap guess on the same day.
    @discardableResult
    func logSession(on item: Item, minutes: Double, on day: Date? = nil) throws -> Log {
        try requireKnownKind(item)
        let day = day ?? now()
        let log = item.log(on: day, calendar: calendar)
            ?? makeLog(item, kind: .session, on: day, minutes: 0, source: .measured)
        log.minutes = max(0, minutes)
        // A film's "part of it" is a guess, not a timed session.
        log.durationSource = item.kind == .film ? .estimated : .measured
        try touch(item, logged: day)
        return log
    }

    /// Sets how long a day took, as you remember or timed it. The day keeps
    /// what else it holds; a film's later finish counts what's left.
    func setMinutes(_ minutes: Double, for log: Log) throws {
        guard let item = log.item else { return }
        try requireKnownKind(item)
        guard minutes.isFinite else { throw LibraryError.invalidEntry("That isn't a length of time.") }
        log.minutes = max(0, minutes)
        log.durationSource = .measured
        item.updatedAt = now()
        recalculateNext(of: item, after: log.date)
        try saveIfNeeded()
    }

    /// Sets how far through a book or comic you got on a day. Reaching 100%
    /// finishes it.
    @discardableResult
    func setPercent(_ percent: Double, on item: Item, day: Date? = nil) throws -> Log {
        try requireKnownKind(item)
        let day = day ?? now()
        let target = percent.clamped(to: 0...100)
        if target >= 100 { return try finish(item, on: day) }
        let log = item.log(on: day, calendar: calendar)
            ?? makeLog(item, kind: .progress, on: day, minutes: 0, source: .estimated)
        if log.kind == .finished { log.kind = .progress }
        log.percent = target
        log.page = item.pageCount.flatMap { $0 > 0 ? Int((target / 100 * Double($0)).rounded()) : nil }
        log.minutes = max(
            ReadingMath.minimumMinutes,
            ReadingMath.minutes(
                fromPercent: item.percent(before: day, calendar: calendar),
                toPercent: target,
                pageCount: item.pageCount,
                kind: item.kind
            )
        )
        log.durationSource = .estimated
        recalculateNext(of: item, after: log.date)
        try touch(item, logged: day)
        return log
    }

    /// The "+5%" button: from today's position, or where you were before.
    @discardableResult
    func addPercent(_ step: Double = ReadingMath.percentStep, to item: Item, on day: Date? = nil) throws -> Log {
        let day = day ?? now()
        let current = item.log(on: day, calendar: calendar).flatMap { item.percent(of: $0) }
            ?? item.percent(before: day, calendar: calendar)
            ?? 0
        return try setPercent(current + step, on: item, day: day)
    }

    /// Sets the page reached on a day. The last page finishes it.
    @discardableResult
    func setPage(_ page: Int, on item: Item, day: Date? = nil) throws -> Log {
        try requireKnownKind(item)
        let day = day ?? now()
        let target = max(0, page)
        if let pageCount = item.pageCount, pageCount > 0, target >= pageCount {
            return try finish(item, on: day)
        }
        let log = item.log(on: day, calendar: calendar)
            ?? makeLog(item, kind: .progress, on: day, minutes: 0, source: .estimated)
        if log.kind == .finished { log.kind = .progress }
        log.page = target
        log.percent = item.pageCount.flatMap { $0 > 0 ? Double(target) / Double($0) * 100 : nil }
        log.minutes = max(
            ReadingMath.minimumMinutes,
            ReadingMath.minutes(fromPage: item.page(before: day, calendar: calendar), toPage: target, kind: item.kind)
        )
        log.durationSource = .estimated
        recalculateNext(of: item, after: log.date)
        try touch(item, logged: day)
        return log
    }

    /// Marks something finished on a day: a film watched, a book done, a
    /// show or game over.
    @discardableResult
    func finish(_ item: Item, on day: Date? = nil) throws -> Log {
        try requireKnownKind(item)
        let day = day ?? now()
        let existing = item.log(on: day, calendar: calendar)
        let log = existing ?? makeLog(
            item, kind: .finished, on: day, minutes: 0, source: .estimated,
            count: item.kind.isEpisodic ? 0 : 1
        )
        log.kind = .finished
        switch item.kind {
        case .film:
            log.minutes = filmFinishMinutes(for: log, of: item)
            log.durationSource = item.runtimeMinutes == nil ? .estimated : .derived
        case .book, .comic:
            log.minutes = readingFinishMinutes(for: log, of: item)
            log.percent = 100
            log.page = item.pageCount
            log.durationSource = .estimated
        case .tv, .podcast, .game, .music, .other:
            // The hours are already in the episode and session days.
            break
        }
        try touch(item, logged: day)
        return log
    }

    func rate(_ log: Log, rating: Double?, note: String?) throws {
        log.rating = rating.map { ($0 * 2).rounded() / 2 }.map { $0.clamped(to: 0.5...5) }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        log.note = (trimmed?.isEmpty ?? true) ? nil : trimmed
        try saveIfNeeded()
    }

    func start(_ item: Item) throws {
        item.status = .active
        item.updatedAt = now()
        item.lastActivityAt = now()
        try saveIfNeeded()
    }

    func shelve(_ item: Item) throws {
        item.status = .shelved
        item.updatedAt = now()
        try saveIfNeeded()
    }

    /// Sets the status from the edit screen. Finished means finished today
    /// when there are days logged since the last finish, so the rest of the
    /// film or book counts. Something never logged gets a finish with no
    /// hours, like adding something you finished before you started logging.
    /// With nothing logged since an earlier finish, only the status changes
    /// back.
    func setStatus(_ status: ItemStatus, for item: Item) throws {
        guard status != item.status else { return }
        // Finishing logs the day, which unknown media can't do. The status
        // itself can still change.
        if !item.hasKnownKind {
            item.status = status
            item.updatedAt = now()
            if status == .active { item.lastActivityAt = now() }
            try saveIfNeeded()
            return
        }
        switch status {
        case .finished:
            let logs = item.logs ?? []
            let lastFinish = logs.filter { $0.kind == .finished }.map(\.date).max()
            let sinceLastFinish = logs.filter { $0.kind != .finished && $0.date > (lastFinish ?? .distantPast) }
            if logs.isEmpty {
                try recordPastFinish(item)
            } else if sinceLastFinish.isEmpty {
                item.status = .finished
                item.updatedAt = now()
                try saveIfNeeded()
            } else {
                try finish(item)
            }
        case .active:
            try start(item)
        case .planned, .shelved:
            item.status = status
            item.updatedAt = now()
            try saveIfNeeded()
        }
    }

    func setProgressMode(_ mode: ProgressMode, for item: Item) throws {
        item.progressMode = mode
        item.updatedAt = now()
        try saveIfNeeded()
    }

    /// Removes a day's log. Removing a finish works the status out again;
    /// removing anything else leaves it as it was, so undoing a stray tap on
    /// something you restarted keeps it on the Log.
    func delete(_ log: Log) throws {
        let item = log.item
        let wasFinish = log.kind == .finished
        let date = log.date
        detach(log)
        if let item {
            if wasFinish {
                // A finish ended a read-through; the days after it started a
                // new one from nothing, so they aren't worked out again.
                try refreshStatus(of: item)
                return
            }
            recalculateNext(of: item, after: date)
        }
        try saveIfNeeded()
    }

    private func detach(_ log: Log) {
        log.item?.logs?.removeAll { $0.id == log.id }
        context.delete(log)
    }

    // MARK: Recording from an agent or an import

    /// Writes one log from an agent or an import, following the data
    /// format's merge rules. Nothing is guessed: `paid` is stored as given.
    ///
    /// - The same id: the entry replaces that log. An id that already belongs
    ///   to a different item is refused, so a bad file can't move history.
    /// - The same item and day: merged into that day's log. A finish wins;
    ///   the larger count, page and percent win; minutes go to the better
    ///   source (measured, then derived, then estimated), then the larger
    ///   number; a rating, note or paid only fills a gap.
    /// - Otherwise a log is added. A backdated finish only meets another
    ///   backdated finish on the same day.
    ///
    /// Minutes left out are worked out the way a tap would. Saves unless
    /// `autosave` is off.
    @discardableResult
    func record(_ entry: LogEntry, for item: Item, paid: Payment, by origin: LogOrigin) throws -> Log {
        try requireKnownKind(item)
        try validate(entry, paid: paid)
        var entry = entry
        let log: Log
        let before: DaySnapshot?
        var movedFrom: Date?
        if let id = entry.id, let existing = try storedLog(withID: id) {
            guard existing.item?.id == item.id else { throw LibraryError.logBelongsToAnotherItem(id) }
            // A corrected copy keeps a rating or note it leaves out.
            if entry.rating == nil, entry.kind == .finished { entry.rating = existing.rating }
            if entry.note == nil { entry.note = existing.note }
            if !calendar.isDate(existing.date, inSameDayAs: entry.day) || existing.backdated != entry.backdated {
                movedFrom = existing.date
            }
            if let other = matchingLog(for: entry, of: item, excluding: id) {
                // The corrected copy moved onto a day that already has a log.
                before = DaySnapshot(other)
                detach(existing)
                merge(entry, paid: paid, into: other, of: item)
                log = other
            } else {
                before = DaySnapshot(existing)
                overwrite(existing, with: entry, paid: paid, origin: origin, of: item)
                log = existing
            }
        } else if let match = matchingLog(for: entry, of: item, excluding: nil) {
            before = DaySnapshot(match)
            merge(entry, paid: paid, into: match, of: item)
            log = match
        } else {
            before = nil
            log = Log(item: item, kind: entry.kind, date: timestamp(for: entry.day), minutes: 0, durationSource: .estimated)
            if let id = entry.id { log.id = id }
            context.insert(log)
            if item.logs?.contains(where: { $0.id == log.id }) != true {
                item.logs = (item.logs ?? []) + [log]
            }
            overwrite(log, with: entry, paid: paid, origin: origin, of: item)
        }

        // Sending the same log again leaves the item as it is: no status
        // change, no reordering, no minutes worked out again.
        guard movedFrom != nil || before != DaySnapshot(log) else {
            try saveIfNeeded()
            return log
        }
        if let movedFrom { recalculateNext(of: item, after: movedFrom, skipping: log.id) }
        // An agent or import never brings a shelved item back.
        let wasShelved = item.status == .shelved
        recalculateNext(of: item, after: log.date)
        if log.backdated {
            // A later log means it's been picked up again since. A finish moved
            // to before later days leaves the item in progress.
            let pickedUpSince = (item.logs ?? []).contains { !$0.backdated && $0.date > log.date }
            if !wasShelved {
                if !pickedUpSince {
                    item.status = .finished
                } else if movedFrom != nil, item.status == .finished {
                    item.status = .active
                }
            }
            item.updatedAt = now()
            item.lastActivityAt = max(item.lastActivityAt, log.date)
            try saveIfNeeded()
        } else {
            try touch(item, logged: log.date, keepingShelf: wasShelved)
        }
        return log
    }

    /// What about a day's log decides the item's status and the days after it.
    private struct DaySnapshot: Equatable {
        let date: Date
        let kind: LogKind
        let backdated: Bool
        let count: Int
        let page: Int?
        let percent: Double?
        let minutes: Double
        let source: DurationSource

        init(_ log: Log) {
            date = log.date
            kind = log.kind
            backdated = log.backdated
            count = log.count
            page = log.page
            percent = log.percent
            minutes = log.minutes
            source = log.durationSource
        }
    }

    private func validate(_ entry: LogEntry, paid: Payment) throws {
        if let minutes = entry.minutes {
            guard minutes >= 0, minutes.isFinite else { throw LibraryError.invalidEntry("Minutes can't be negative.") }
            guard entry.durationSource != nil else { throw LibraryError.invalidEntry("Minutes need to say how they were worked out.") }
        }
        if let percent = entry.percent, !(0...100).contains(percent) {
            throw LibraryError.invalidEntry("A percentage has to be from 0 to 100.")
        }
        if let count = entry.count, count < 0 { throw LibraryError.invalidEntry("A count can't be negative.") }
        if let page = entry.page, page < 0 { throw LibraryError.invalidEntry("A page can't be negative.") }
        if let rating = entry.rating {
            guard entry.kind == .finished else { throw LibraryError.invalidEntry("Only a finish can have a rating.") }
            guard (0.5...5).contains(rating), (rating * 2).rounded() == rating * 2 else {
                throw LibraryError.invalidEntry("A rating is half stars from 0.5 to 5.")
            }
        }
        if entry.backdated, entry.kind != .finished {
            throw LibraryError.invalidEntry("Only a finish can be backdated.")
        }
        if calendar.startOfDay(for: entry.day) > calendar.startOfDay(for: now()) {
            throw LibraryError.invalidEntry("That day hasn't happened yet.")
        }
        if case let .service(id, _) = paid, !allServiceIDs().contains(id) {
            throw LibraryError.unknownService(id)
        }
    }

    private func storedLog(withID id: UUID) throws -> Log? {
        var descriptor = FetchDescriptor<Log>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func matchingLog(for entry: LogEntry, of item: Item, excluding id: UUID?) -> Log? {
        (item.logs ?? []).filter { log in
            log.id != id
                && log.backdated == entry.backdated
                && (!entry.backdated || log.kind == .finished)
                && calendar.isDate(log.date, inSameDayAs: entry.day)
        }.max { $0.date < $1.date }
    }

    /// Sets every field from the entry, as a corrected copy of the record.
    private func overwrite(_ log: Log, with entry: LogEntry, paid: Payment, origin: LogOrigin, of item: Item) {
        if !calendar.isDate(log.date, inSameDayAs: entry.day) || log.backdated != entry.backdated {
            log.date = timestamp(for: entry.day)
        }
        log.kind = entry.kind
        log.backdated = entry.backdated
        log.count = entry.count ?? Self.defaultCount(for: entry.kind, of: item)
        log.season = entry.episode == nil ? nil : (entry.season ?? 1)
        log.episode = entry.episode
        log.page = entry.page
        log.percent = entry.percent
        log.rating = entry.rating
        log.note = Self.cleanNote(entry.note)
        finishReading(log, of: item)
        apply(paid, to: log)
        log.origin = origin
        if log.backdated {
            log.minutes = 0
            log.durationSource = .estimated
        } else if let minutes = entry.minutes, let source = entry.durationSource {
            log.minutes = minutes
            log.durationSource = source
        } else {
            (log.minutes, log.durationSource) = workedOutMinutes(for: log, of: item)
        }
    }

    /// Combines an entry into the day's log without adding numbers together,
    /// so running the same file twice changes nothing.
    private func merge(_ entry: LogEntry, paid: Payment, into log: Log, of item: Item) {
        if entry.kind == .finished { log.kind = .finished }
        log.count = max(log.count, entry.count ?? Self.defaultCount(for: entry.kind, of: item))
        if let pageCount = item.pageCount, pageCount > 0 {
            // Compare positions in the same units, and keep page and percent in step.
            let toPercent = { (page: Int?, percent: Double?) -> Double? in
                percent ?? page.map { Double($0) / Double(pageCount) * 100 }
            }
            let current = toPercent(log.page, log.percent)
            if let incoming = toPercent(entry.page, entry.percent), incoming > (current ?? -1) {
                log.percent = incoming
                log.page = entry.page ?? Int((incoming / 100 * Double(pageCount)).rounded())
            }
        } else {
            log.page = [log.page, entry.page].compactMap { $0 }.max()
            log.percent = [log.percent, entry.percent].compactMap { $0 }.max()
        }
        if let episode = entry.episode {
            let season = entry.season ?? 1
            if log.episode == nil || (season, episode) > (log.season ?? 1, log.episode ?? 0) {
                log.season = season
                log.episode = episode
            }
        }
        finishReading(log, of: item)
        if log.rating == nil { log.rating = entry.rating }
        if log.note == nil { log.note = Self.cleanNote(entry.note) }
        if log.paid == .unknown { apply(paid, to: log) }
        guard !log.backdated else { return }
        let (minutes, source) = entry.minutes.flatMap { minutes in entry.durationSource.map { (minutes, $0) } }
            ?? workedOutMinutes(for: log, of: item)
        let rank: (DurationSource) -> Int = { [.estimated, .derived, .measured].firstIndex(of: $0) ?? 0 }
        if rank(source) > rank(log.durationSource)
            || (source == log.durationSource && minutes > log.minutes) {
            log.minutes = minutes
            log.durationSource = source
        }
    }

    /// A finished book or comic is at the end, as a tapped finish is.
    private func finishReading(_ log: Log, of item: Item) {
        guard log.kind == .finished, item.kind.isPaged else { return }
        log.percent = 100
        log.page = item.pageCount ?? log.page
    }

    private static func defaultCount(for kind: LogKind, of item: Item) -> Int {
        kind == .finished && item.kind.isEpisodic ? 0 : 1
    }

    private static func cleanNote(_ note: String?) -> String? {
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    /// The minutes a tap would give a log like this one.
    private func workedOutMinutes(for log: Log, of item: Item) -> (Double, DurationSource) {
        let runtime = item.runtimeMinutes.map(Double.init)
        let fromRuntime: DurationSource = runtime == nil ? .estimated : .derived
        switch item.kind {
        case .tv, .podcast:
            return (Double(log.count) * (runtime ?? item.kind.fallbackMinutes), log.count == 0 ? .estimated : fromRuntime)
        case .film:
            if log.kind == .finished { return (filmFinishMinutes(for: log, of: item), fromRuntime) }
            return (runtime ?? item.kind.fallbackMinutes, fromRuntime)
        case .book, .comic:
            if log.kind == .finished { return (readingFinishMinutes(for: log, of: item), .estimated) }
            if let percent = log.percent {
                return (max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                    fromPercent: item.percent(before: log.date, calendar: calendar),
                    toPercent: percent, pageCount: item.pageCount, kind: item.kind
                )), .estimated)
            }
            if let page = log.page {
                return (max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                    fromPage: item.page(before: log.date, calendar: calendar), toPage: page, kind: item.kind
                )), .estimated)
            }
            return (ReadingMath.plainReadMinutes, .estimated)
        case .game, .music, .other:
            return log.kind == .finished ? (0, .estimated) : plainTapMinutes(for: item)
        }
    }

    // MARK: Undoing a finish

    /// How an item's day stood before a tap, so a finish can be undone back
    /// to exactly that.
    struct DayState {
        fileprivate let logID: UUID?
        fileprivate let kind: LogKind
        fileprivate let minutes: Double
        fileprivate let source: DurationSource
        fileprivate let percent: Double?
        fileprivate let page: Int?
        fileprivate let count: Int
        fileprivate let status: ItemStatus
    }

    func dayState(of item: Item, on day: Date? = nil) -> DayState {
        let log = item.log(on: day ?? now(), calendar: calendar)
        return DayState(
            logID: log?.id,
            kind: log?.kind ?? .session,
            minutes: log?.minutes ?? 0,
            source: log?.durationSource ?? .estimated,
            percent: log?.percent,
            page: log?.page,
            count: log?.count ?? 1,
            status: item.status
        )
    }

    /// Takes back a finish. With the day as it was before, that day goes back
    /// to exactly that. Without it, the day keeps its time as an ordinary
    /// day (a film's "Watched" is simply removed) and the item is back in
    /// progress.
    func undoFinish(_ log: Log, restoring state: DayState? = nil) throws {
        guard let item = log.item, log.kind == .finished else { return }
        // A day that was already finished before the tap has nothing to go
        // back to, so it's treated as if there were no saved state.
        let state = state.flatMap { $0.logID == log.id && $0.kind == .finished ? nil : $0 }
        if let state {
            if state.logID == log.id {
                log.kind = state.kind
                // Only films and books change a day's time on finishing. For
                // the rest the time is current, and may have followed a new
                // length since the finish.
                if item.kind == .film || item.kind.isPaged {
                    log.minutes = state.minutes
                    log.durationSource = state.source
                }
                log.percent = state.percent
                log.page = state.page
                log.count = state.count
            } else {
                detach(log)
            }
            item.status = state.status
        } else {
            switch item.kind {
            case .film:
                detach(log)
            case .book, .comic:
                log.kind = .progress
                log.percent = nil
                log.page = nil
                log.minutes = ReadingMath.plainReadMinutes
                log.durationSource = .estimated
            case .tv, .podcast:
                if log.count > 0 { log.kind = .episode } else { detach(log) }
            case .game, .music, .other:
                log.kind = .session
            }
            if item.status != .shelved { item.status = .active }
        }
        item.updatedAt = now()
        try saveIfNeeded()
    }

    // MARK: Purchases and services

    /// Writes what you paid into an existing purchase, or adds one.
    func savePurchase(_ draft: PurchaseDraft, replacing purchase: Purchase?, for item: Item) throws {
        if let purchase {
            purchase.amount = draft.amount
            purchase.currencyCode = draft.currencyCode.uppercased()
            purchase.homeRate = draft.homeRate
            purchase.date = draft.date
            purchase.serviceID = draft.shopID
        } else {
            context.insert(Purchase(
                itemID: item.id, serviceID: draft.shopID, amount: draft.amount,
                currencyCode: draft.currencyCode, homeRate: draft.homeRate, date: draft.date
            ))
        }
        // Days linked to nothing were on the copy you bought.
        for log in item.dayLogs where log.paid == .unknown { apply(.bought(), to: log) }
        item.updatedAt = now()
        try saveIfNeeded()
    }

    func deletePurchases(of item: Item) throws {
        let id = item.id
        for purchase in try context.fetch(FetchDescriptor<Purchase>(predicate: #Predicate { $0.itemID == id })) {
            context.delete(purchase)
        }
        item.updatedAt = now()
        try saveIfNeeded()
    }

    /// Adds a service, or saves changes made to one. `edit` sets its fields.
    @discardableResult
    func saveService(_ existing: Service?, named name: String, edit: (Service) -> Void) throws -> Service {
        let service = existing ?? Service(name: name)
        if existing == nil { context.insert(service) }
        service.name = name.trimmingCharacters(in: .whitespaces)
        edit(service)
        try saveIfNeeded()
        return service
    }

    func delete(_ item: Item) throws {
        let id = item.id
        for purchase in (try? context.fetch(FetchDescriptor<Purchase>())) ?? [] where purchase.itemID == id {
            context.delete(purchase)
        }
        context.delete(item)
        try saveIfNeeded()
    }

    /// Changes how an item is usually paid for. This month's days in the
    /// current watch or read-through move with it (including one just
    /// finished), so a guessed link that was wrong is fixed where it counts
    /// now. Earlier months and earlier read-throughs keep theirs. An import
    /// can set a guessed default; the edit screen always names one. Days in
    /// `filling` that count against nothing take it too, for sorting out an
    /// earlier month from Value.
    func setPaid(_ paid: Payment, for item: Item, filling interval: DateInterval? = nil) throws {
        if case let .service(id, _) = paid, !allServiceIDs().contains(id) {
            throw LibraryError.unknownService(id)
        }
        let old = item.paid
        // A service only takes days it was running on, as a tap does.
        let fits: (Log) -> Bool = { log in
            guard case let .service(id, _) = paid else { return true }
            return activeServiceIDs(on: log.date).contains(id)
        }
        // An answer for an earlier month only fills that month, unless nobody
        // had named a source for the item at all.
        if let interval, old != .unknown, !old.guessed {
            for log in item.dayLogs where interval.contains(log.date) && log.paid == .unknown && fits(log) {
                apply(paid, to: log)
            }
            item.updatedAt = now()
            try saveIfNeeded()
            return
        }
        apply(paid, toItem: item)
        if old != paid {
            // A day that named its own payment, such as a borrowed copy, keeps it.
            for log in currentRun(of: item) where (log.paid == old || log.paid == .unknown || log.paid.guessed) && fits(log) {
                apply(paid, to: log)
            }
        }
        if let interval {
            for log in item.dayLogs where interval.contains(log.date) && log.paid == .unknown && fits(log) {
                apply(paid, to: log)
            }
        }
        item.updatedAt = now()
        try saveIfNeeded()
    }

    private func apply(_ paid: Payment, toItem item: Item) {
        item.serviceID = nil
        item.freeReason = nil
        item.bought = false
        switch paid {
        case let .service(id, _): item.serviceID = id
        case let .free(reason, _): item.freeReason = reason
        case .bought: item.bought = true
        case .unknown: break
        }
        item.serviceChosen = paid != .unknown && !paid.guessed
    }

    private func apply(_ paid: Payment, to log: Log) {
        log.serviceID = nil
        log.freeReason = nil
        log.bought = false
        switch paid {
        case let .service(id, _): log.serviceID = id
        case let .free(reason, _): log.freeReason = reason
        case .bought: log.bought = true
        case .unknown: break
        }
        log.serviceChosen = paid != .unknown && !paid.guessed
    }

    /// The logs since the finish before the latest log, within the latest
    /// log's month.
    private func currentRun(of item: Item) -> [Log] {
        let logs = item.dayLogs
        guard let latest = logs.last else { return [] }
        let lastFinish = logs.dropLast().last(where: { $0.kind == .finished })?.date ?? .distantPast
        let monthStart = calendar.dateInterval(of: .month, for: latest.date)?.start ?? .distantPast
        let boundary = max(lastFinish, monthStart.addingTimeInterval(-1))
        return logs.filter { $0.date > boundary && $0.date <= latest.date }
    }

    // MARK: Helpers

    /// When a log on a day is dated: now for today, otherwise midday.
    private func timestamp(for day: Date) -> Date {
        if calendar.isDate(day, inSameDayAs: now()) { return now() }
        return calendar.date(byAdding: .hour, value: 12, to: calendar.startOfDay(for: day)) ?? day
    }

    private func makeLog(
        _ item: Item,
        kind: LogKind,
        on day: Date,
        minutes: Double,
        source: DurationSource,
        count: Int = 1
    ) -> Log {
        let running = activeServiceIDs(on: day)
        // A link to a service that's gone is dropped and worked out again.
        if let id = item.serviceID, !allServiceIDs().contains(id) {
            item.serviceID = nil
            item.serviceChosen = false
        }
        // Something marked free (library, borrowed, gift) or bought outright is
        // never auto-linked to a subscription. A guessed link that wasn't
        // running that day is guessed again for the day. Only a guess for
        // today is kept on the item, so filling in an old day doesn't pin a
        // service that has since ended.
        let hasPurchase = hasPurchase(item)
        var linked = item.serviceID
        if let id = linked, !item.serviceChosen, !running.contains(id) { linked = nil }
        if linked == nil, item.freeReason == nil, !item.bought, !hasPurchase,
           let id = ServiceLinker.resolve(
               existing: nil,
               providerMatches: [],
               lastUsedForKind: lastUsedService(for: item.kind, excluding: item.id, before: day),
               activeServiceIDs: running
           ).serviceID {
            linked = id
            if calendar.isDate(day, inSameDayAs: now()) {
                item.serviceID = id
                item.serviceChosen = false
            }
        }
        // The day counts against the item's service only if that service was
        // running that day; a day before it started or after it ended is
        // left unlinked rather than charged to it.
        let serviceID = linked.flatMap { running.contains($0) ? $0 : nil }
        let freeReason = linked == nil ? item.freeReason : nil
        let log = Log(
            item: item,
            kind: kind,
            date: timestamp(for: day),
            minutes: minutes,
            durationSource: source,
            count: count,
            serviceID: serviceID,
            freeReason: freeReason
        )
        log.serviceChosen = serviceID != nil && serviceID == item.serviceID && item.serviceChosen
            || freeReason != nil && item.serviceChosen
        if serviceID == nil, freeReason == nil, linked == nil, item.bought || hasPurchase {
            // A purchase on the item is a fact, so a day it covers counts as
            // named, and the item is marked bought to match.
            if hasPurchase, !item.bought, item.serviceID == nil, item.freeReason == nil {
                item.bought = true
                item.serviceChosen = true
            }
            log.bought = true
            log.serviceChosen = item.serviceChosen
        }
        context.insert(log)
        if item.logs?.contains(where: { $0.id == log.id }) != true {
            item.logs = (item.logs ?? []) + [log]
        }
        return log
    }

    /// A day written before others changes where the next one started from:
    /// the next reading day, or a film's next finish, which counts only what
    /// was left. That day's minutes are worked out again, unless they were
    /// timed.
    private func recalculateNext(of item: Item, after date: Date, skipping skipped: UUID? = nil) {
        guard item.hasKnownKind else { return }
        let end = calendar.startOfDay(for: date).addingTimeInterval(1)
        let later = (item.logs ?? [])
            .filter { $0.id != skipped && $0.date > end && !calendar.isDate($0.date, inSameDayAs: date) }
            .sorted { $0.date < $1.date }
        if item.kind == .film {
            guard let finish = later.first(where: { $0.kind == .finished }),
                  !finish.backdated, finish.durationSource != .measured
            else { return }
            finish.minutes = filmFinishMinutes(for: finish, of: item)
            return
        }
        guard item.kind.isPaged,
              let next = later.first(where: { $0.percent != nil || $0.page != nil || $0.kind == .finished }),
              !next.backdated, next.durationSource != .measured
        else { return }
        if next.kind == .finished {
            next.minutes = readingFinishMinutes(for: next, of: item)
        } else if let percent = next.percent {
            next.minutes = max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                fromPercent: item.percent(before: next.date, calendar: calendar),
                toPercent: percent, pageCount: item.pageCount, kind: item.kind
            ))
        } else if let page = next.page {
            next.minutes = max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                fromPage: item.page(before: next.date, calendar: calendar), toPage: page, kind: item.kind
            ))
        }
    }

    /// A film's finish: its running time, less any part-watches since the
    /// last time you finished it.
    private func filmFinishMinutes(for log: Log, of item: Item) -> Double {
        let lastFinish = (item.logs ?? [])
            .filter { $0.kind == .finished && $0.id != log.id && $0.date < log.date }
            .map(\.date).max() ?? .distantPast
        let earlier = (item.logs ?? [])
            .filter { $0.id != log.id && $0.kind == .session && $0.date > lastFinish && $0.date < log.date }
            .reduce(0) { $0 + $1.minutes }
        let runtime = item.runtimeMinutes.map(Double.init) ?? item.kind.fallbackMinutes
        return max(0, runtime - earlier)
    }

    /// A book or comic's finish: from the last position in this read-through
    /// to the end. If the last day before it was a plain "read", those days
    /// already hold their time, so the finish counts one more sitting.
    private func readingFinishMinutes(for log: Log, of item: Item) -> Double {
        let start = calendar.startOfDay(for: log.date)
        let earlier = (item.logs ?? [])
            .filter { $0.id != log.id && $0.date < start }
            .sorted { $0.date < $1.date }
        let boundary = earlier.last(where: { $0.kind == .finished })?.date ?? .distantPast
        guard let last = earlier.last(where: { $0.date > boundary }) else {
            return ReadingMath.minutes(fromPercent: nil, toPercent: 100, pageCount: item.pageCount, kind: item.kind)
        }
        if let percent = item.percent(of: last) {
            return ReadingMath.minutes(fromPercent: percent, toPercent: 100, pageCount: item.pageCount, kind: item.kind)
        }
        if let page = last.page {
            let end = item.pageCount ?? ReadingMath.assumedPageCount(for: item.kind)
            return ReadingMath.minutes(fromPage: page, toPage: end, kind: item.kind)
        }
        return ReadingMath.plainReadMinutes
    }

    /// Works out every guessed length again after the running time or page
    /// count changed. Timed sessions and part-watches keep what you said.
    private func rederiveMinutes(of item: Item, oldPlain: (minutes: Double, source: DurationSource)) {
        let runtime = item.runtimeMinutes.map(Double.init)
        let pageCount = item.pageCount.flatMap { $0 > 0 ? $0 : nil }
        for log in item.dayLogs {
            let timed = log.durationSource == .measured
            // A time you set stays; a book's position still follows the page count.
            if timed, !item.kind.isPaged { continue }
            switch item.kind {
            case .tv, .podcast:
                guard log.count > 0 else { continue }
                log.minutes = Double(log.count) * (runtime ?? item.kind.fallbackMinutes)
                log.durationSource = runtime == nil ? .estimated : .derived
            case .film:
                guard log.kind == .finished else { continue }
                log.minutes = filmFinishMinutes(for: log, of: item)
                log.durationSource = runtime == nil ? .estimated : .derived
            case .book, .comic:
                if log.kind == .finished {
                    log.percent = 100
                    log.page = pageCount
                    if !timed { log.minutes = readingFinishMinutes(for: log, of: item) }
                } else if item.progressMode == .pages, let page = log.page {
                    log.percent = pageCount.map { Double(page) / Double($0) * 100 }
                    if !timed {
                        log.minutes = max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                            fromPage: item.page(before: log.date, calendar: calendar), toPage: page, kind: item.kind
                        ))
                    }
                } else if let percent = log.percent {
                    log.page = pageCount.map { Int((percent / 100 * Double($0)).rounded()) }
                    if !timed {
                        log.minutes = max(ReadingMath.minimumMinutes, ReadingMath.minutes(
                            fromPercent: item.percent(before: log.date, calendar: calendar),
                            toPercent: percent, pageCount: pageCount, kind: item.kind
                        ))
                    }
                }
            case .music:
                // A whole-album listen, or a finish that folded one in,
                // follows the album's length. Other times keep what was said.
                guard !timed, log.durationSource == oldPlain.source,
                      abs(log.minutes - oldPlain.minutes) < 0.5 else { continue }
                (log.minutes, log.durationSource) = plainTapMinutes(for: item)
            case .game, .other:
                continue
            }
        }
    }

    private func requireKnownKind(_ item: Item) throws {
        guard item.hasKnownKind else { throw LibraryError.unknownKind(item.kindRaw) }
    }

    /// Saves after a log changed, moving the item's status to match.
    private func touch(_ item: Item, logged day: Date, keepingShelf: Bool = false) throws {
        item.updatedAt = now()
        if calendar.isDate(day, inSameDayAs: now()) || day > item.lastActivityAt {
            item.lastActivityAt = max(item.lastActivityAt, timestamp(for: day))
        }
        if item.status == .planned || item.status == .shelved && !keepingShelf { item.status = .active }
        try refreshStatus(of: item)
    }

    /// The latest log decides: a finish means finished, anything else means
    /// in progress. Shelved items stay shelved until you log them again, and
    /// an item with no logs left keeps its status unless it was finished.
    private func refreshStatus(of item: Item) throws {
        let logs = item.logs ?? []
        if item.status != .shelved {
            if let latest = logs.max(by: { $0.date < $1.date }) {
                item.status = latest.kind == .finished ? .finished : .active
            } else if item.status == .finished {
                item.status = .active
            }
        }
        try saveIfNeeded()
    }

    func resolveService(for item: Item, on day: Date? = nil) -> ServiceResolution {
        let day = day ?? now()
        return ServiceLinker.resolve(
            existing: item.serviceID,
            providerMatches: [],
            lastUsedForKind: lastUsedService(for: item.kind, excluding: item.id, before: day),
            activeServiceIDs: activeServiceIDs(on: day)
        )
    }

    /// Subscriptions running on a day: started by its end and not cancelled
    /// before it began. Shops are never auto-linked.
    func activeServiceIDs(on day: Date) -> Set<UUID> {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let services = (try? context.fetch(FetchDescriptor<Service>())) ?? []
        return Set(services.filter { service in
            service.kind == .subscription
                && service.startedAt < end
                && (service.cancelledAt.map { $0 > start } ?? true)
        }.map(\.id))
    }

    private func allServiceIDs() -> Set<UUID> {
        Set(((try? context.fetch(FetchDescriptor<Service>())) ?? []).map(\.id))
    }

    private func hasPurchase(_ item: Item) -> Bool {
        let purchases = (try? context.fetch(FetchDescriptor<Purchase>())) ?? []
        return purchases.contains { $0.itemID == item.id }
    }

    /// Removes a service and the links pointing at it. Logs keep their hours.
    func delete(_ service: Service) throws {
        let id = service.id
        for item in (try? context.fetch(FetchDescriptor<Item>())) ?? [] where item.serviceID == id {
            item.serviceID = nil
        }
        for log in (try? context.fetch(FetchDescriptor<Log>())) ?? [] where log.serviceID == id {
            log.serviceID = nil
        }
        for purchase in (try? context.fetch(FetchDescriptor<Purchase>())) ?? [] where purchase.serviceID == id {
            purchase.serviceID = nil
        }
        context.delete(service)
        try saveIfNeeded()
    }

    /// Adds something you finished before you started logging. It's kept as
    /// a backdated finish on the day you finished it (today when you don't
    /// say): no hours, and not shown in the day-by-day views.
    @discardableResult
    func recordPastFinish(_ item: Item, on day: Date? = nil) throws -> Log {
        try requireKnownKind(item)
        let finishedOn = day.map(timestamp(for:)) ?? now()
        // Today already has a log: that day becomes the finish, keeping its hours.
        if day == nil || calendar.isDate(finishedOn, inSameDayAs: now()),
           let today = item.log(on: now(), calendar: calendar) {
            today.kind = .finished
            if item.kind.isPaged {
                today.percent = 100
                today.page = item.pageCount ?? today.page
            }
            item.status = .finished
            item.updatedAt = now()
            try saveIfNeeded()
            return today
        }
        let log = Log(item: item, kind: .finished, date: finishedOn, minutes: 0, durationSource: .estimated)
        log.backdated = true
        if item.kind.isPaged {
            log.page = item.pageCount
            log.percent = 100
        }
        if item.kind.isEpisodic { log.count = 0 }
        context.insert(log)
        if item.logs?.contains(where: { $0.id == log.id }) != true {
            item.logs = (item.logs ?? []) + [log]
        }
        // A later log means it's been picked up again since.
        if !(item.logs ?? []).contains(where: { !$0.backdated && $0.date > finishedOn }) {
            item.status = .finished
        }
        recalculateNext(of: item, after: finishedOn)
        item.updatedAt = now()
        item.lastActivityAt = max(item.lastActivityAt, finishedOn)
        try saveIfNeeded()
        return log
    }

    private func lastUsedService(for kind: MediaKind, excluding itemID: UUID, before day: Date) -> UUID? {
        // Other is a catch-all, so one class says nothing about the next.
        guard kind != .other else { return nil }
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day
        var descriptor = FetchDescriptor<Log>(
            predicate: #Predicate { $0.serviceID != nil && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 50
        let recent = (try? context.fetch(descriptor)) ?? []
        return recent.first { $0.item?.kind == kind && $0.item?.id != itemID }?.serviceID
    }
}

/// One log as an agent or an import describes it. `day` is any moment in
/// that local calendar day. Leave `id` out and the log is matched by item and
/// day only, with a new id made when it's added.
nonisolated struct LogEntry: Sendable {
    var id: UUID?
    var day: Date
    var kind: LogKind
    /// Episodes that day. Defaults to 1, or 0 on a TV or podcast finish.
    var count: Int?
    var season: Int?
    var episode: Int?
    var page: Int?
    var percent: Double?
    /// Leave out to have it worked out like a tap. Needs `durationSource`.
    var minutes: Double?
    var durationSource: DurationSource?
    var rating: Double?
    var note: String?
    var backdated = false
}
