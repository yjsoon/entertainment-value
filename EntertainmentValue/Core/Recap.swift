import Foundation

/// One day's log, as the recap counts it.
nonisolated struct RecapEntry: Hashable, Sendable {
    var itemID: UUID
    var date: Date
    var minutes: Double
    var count: Int
    var finished: Bool
}

/// Everything about one thing in a month: how long, on how many days, and
/// how many episodes.
nonisolated struct ItemTally: Hashable, Sendable, Identifiable {
    let itemID: UUID
    var minutes: Double
    var days: Int
    var episodes: Int
    var id: UUID { itemID }
}

/// A month looked back on: which days had anything, the longest run of
/// them, the busiest day, what took the most time and what got finished.
nonisolated struct MonthRecap: Hashable, Sendable {
    let month: MonthKey
    /// Days in the month so far (all of them, once it's over).
    let daysSoFar: Int
    let daysLogged: Int
    /// The most days in a row with something logged.
    let longestRun: Int
    /// The day with the most minutes, if any day had some.
    let busiestDay: Date?
    /// Most minutes first; equal minutes go to the one with more days.
    let tallies: [ItemTally]
    /// Items finished this month, in the order they were finished.
    let finished: [UUID]

    var isEmpty: Bool { daysLogged == 0 }

    static func make(
        month: MonthKey,
        entries: [RecapEntry],
        today: Date = .now,
        calendar: Calendar = .current
    ) -> MonthRecap {
        let interval = month.interval(calendar: calendar)
        let inMonth = entries.filter { interval.contains($0.date) }.sorted { $0.date < $1.date }

        let start = month.start(calendar: calendar)
        let monthLength = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let daysSoFar: Int
        if today >= interval.end {
            daysSoFar = monthLength
        } else if today < start {
            daysSoFar = 0
        } else {
            daysSoFar = calendar.component(.day, from: today)
        }

        // Minutes per day, keyed by day of the month.
        var minutesByDay: [Int: Double] = [:]
        for entry in inMonth {
            minutesByDay[calendar.component(.day, from: entry.date), default: 0] += entry.minutes
        }
        var longest = 0
        var run = 0
        for day in 1...max(monthLength, 1) {
            if minutesByDay[day] != nil {
                run += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
        }
        let busiest = minutesByDay
            .filter { $0.value > 0 }
            .max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
            .flatMap { calendar.date(byAdding: .day, value: $0.key - 1, to: start) }

        var tallies: [UUID: ItemTally] = [:]
        var daysByItem: [UUID: Set<Int>] = [:]
        var finished: [UUID] = []
        for entry in inMonth {
            var tally = tallies[entry.itemID] ?? ItemTally(itemID: entry.itemID, minutes: 0, days: 0, episodes: 0)
            tally.minutes += entry.minutes
            tally.episodes += entry.count
            daysByItem[entry.itemID, default: []].insert(calendar.component(.day, from: entry.date))
            tally.days = daysByItem[entry.itemID]?.count ?? 0
            tallies[entry.itemID] = tally
            if entry.finished, !finished.contains(entry.itemID) { finished.append(entry.itemID) }
        }
        let ranked = tallies.values.sorted { lhs, rhs in
            if lhs.minutes != rhs.minutes { return lhs.minutes > rhs.minutes }
            if lhs.days != rhs.days { return lhs.days > rhs.days }
            return lhs.itemID.uuidString < rhs.itemID.uuidString
        }

        return MonthRecap(
            month: month,
            daysSoFar: daysSoFar,
            daysLogged: minutesByDay.count,
            longestRun: longest,
            busiestDay: busiest,
            tallies: ranked,
            finished: finished
        )
    }

    /// Show last month's recap on the Log for the first week of a month.
    static func promptsLastMonth(today: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.component(.day, from: today) <= 7
    }
}
