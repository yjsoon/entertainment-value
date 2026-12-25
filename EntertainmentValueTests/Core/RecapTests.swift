import Foundation
import Testing
@testable import EntertainmentValue

@Suite("Monthly recap")
struct RecapTests {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }

    static func date(_ month: Int, _ day: Int, hour: Int = 21) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    static let november = MonthKey(year: 2026, month: 11)

    @Test("Days and runs count only this month")
    func days() {
        let show = UUID(), book = UUID()
        let entries = [
            // 31 October and 1 December are neighbours, not part of November.
            RecapEntry(itemID: show, date: Self.date(10, 31), minutes: 500, count: 10, finished: false),
            RecapEntry(itemID: show, date: Self.date(11, 3), minutes: 50, count: 1, finished: false),
            RecapEntry(itemID: book, date: Self.date(11, 4), minutes: 30, count: 1, finished: false),
            RecapEntry(itemID: show, date: Self.date(11, 4, hour: 23), minutes: 100, count: 2, finished: false),
            RecapEntry(itemID: book, date: Self.date(11, 5), minutes: 20, count: 1, finished: false),
            // A gap on the 6th breaks the run of three.
            RecapEntry(itemID: book, date: Self.date(11, 7), minutes: 40, count: 1, finished: true),
            RecapEntry(itemID: show, date: Self.date(11, 30), minutes: 50, count: 1, finished: false),
            RecapEntry(itemID: book, date: Self.date(12, 1), minutes: 999, count: 1, finished: false),
            // Midnight on the 1st belongs to December.
            RecapEntry(itemID: book, date: Self.date(12, 1, hour: 0), minutes: 999, count: 1, finished: false),
        ]
        let recap = MonthRecap.make(month: Self.november, entries: entries, today: Self.date(12, 5), calendar: Self.calendar)
        #expect(recap.daysSoFar == 30)
        #expect(recap.daysLogged == 5)
        #expect(recap.longestRun == 3)
        #expect(recap.tallies.map(\.itemID) == [show, book])
        #expect(recap.tallies.first?.minutes == 200)
        #expect(recap.tallies.first?.episodes == 4)
        #expect(recap.tallies.first?.days == 3)
        #expect(recap.finished == [book])
    }

    @Test("Equal time goes to the thing on more days, and a month in progress counts days so far")
    func ties() {
        let binge = UUID(), steady = UUID()
        let entries = [
            RecapEntry(itemID: binge, date: Self.date(11, 2), minutes: 120, count: 1, finished: false),
            RecapEntry(itemID: steady, date: Self.date(11, 5), minutes: 60, count: 1, finished: false),
            RecapEntry(itemID: steady, date: Self.date(11, 9), minutes: 60, count: 1, finished: false),
            RecapEntry(itemID: steady, date: Self.date(11, 10), minutes: 0, count: 1, finished: false),
        ]
        let recap = MonthRecap.make(month: Self.november, entries: entries, today: Self.date(11, 12), calendar: Self.calendar)
        #expect(recap.tallies.map(\.itemID) == [steady, binge])
        #expect(recap.daysSoFar == 12)
        // A day logged with no minutes still counts towards the run.
        #expect(recap.longestRun == 2)
    }

    @Test("A month not started yet has no days so far")
    func future() {
        let recap = MonthRecap.make(month: Self.november, entries: [], today: Self.date(10, 20), calendar: Self.calendar)
        #expect(recap.daysSoFar == 0)
    }

    @Test("An empty month says so")
    func empty() {
        let recap = MonthRecap.make(month: Self.november, entries: [], today: Self.date(12, 1), calendar: Self.calendar)
        #expect(recap.isEmpty)
        #expect(recap.longestRun == 0)
    }

    @Test("Last month's recap shows for the first week")
    func prompt() {
        #expect(MonthRecap.promptsLastMonth(today: Self.date(12, 7), calendar: Self.calendar))
        #expect(!MonthRecap.promptsLastMonth(today: Self.date(12, 8), calendar: Self.calendar))
    }
}
