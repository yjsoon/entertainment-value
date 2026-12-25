import SwiftData
import SwiftUI

/// A month looked back on: how much, on how many days, what took the time,
/// what got finished, what it cost and the notes you left.
struct RecapView: View {
    let month: MonthKey

    @Environment(\.dismiss) private var dismiss
    @Query private var logs: [Log]
    @Query(sort: \Service.name) private var services: [Service]
    @Query private var purchases: [Purchase]
    @State private var editing: Item?

    init(month: MonthKey) {
        self.month = month
        let start = month.start()
        let end = month.end()
        _logs = Query(filter: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false }, sort: \Log.date)
    }

    private var isCurrent: Bool { month == MonthKey(.now) }

    private var recap: MonthRecap {
        MonthRecap.make(
            month: month,
            entries: logs.compactMap { log in
                guard let id = log.item?.id else { return nil }
                return RecapEntry(itemID: id, date: log.date, minutes: log.minutes, count: log.count, finished: log.kind == .finished)
            }
        )
    }

    private var summary: MonthSummary {
        ValueMath.summarise(
            month: month,
            services: Dictionary(
                services.filter { $0.kind == .subscription }.map { ($0.id, $0.terms) },
                uniquingKeysWith: { first, _ in first }
            ),
            usage: logs.compactMap(\.usage),
            purchases: purchases.map(\.record)
        )
    }

    private var itemsByID: [UUID: Item] {
        var result: [UUID: Item] = [:]
        for log in logs { if let item = log.item { result[item.id] = item } }
        return result
    }

    var body: some View {
        let recap = self.recap
        let summary = self.summary
        let items = itemsByID
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if recap.isEmpty {
                    Text(isCurrent ? "Nothing logged yet this month." : "Nothing was logged in \(month.title(includeYear: false)).")
                        .font(.body)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    headline(recap, summary: summary)
                    stats(recap)
                    timeByMedium(summary)
                    mostTime(recap, items: items)
                    finished(recap, items: items)
                    value(summary)
                    notes
                }
            }
            .padding(20)
        }
        .paperBackground()
        .presentationDragIndicator(.visible)
        .sheet(item: $editing) { item in
            ItemEditor(item: item)
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isCurrent ? "\(month.title(includeYear: false)) so far" : month.title(includeYear: false))
                    .font(.largeTitle.weight(.heavy))
                Text(isCurrent ? "Your month, up to today" : "Your month, looked back on")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Done") { dismiss() }
                .font(.body.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("recap.done")
        }
    }

    private func headline(_ recap: MonthRecap, summary: MonthSummary) -> some View {
        VStack(spacing: 10) {
            FlowerView(shares: ValueMath.flowerShares(summary.minutesByKind))
                .frame(width: 150, height: 150)
            Text(summary.minutes.hoursLabel)
                .font(.largeTitle.weight(.heavy))
            Text(recap.daysLogged == 1 ? "on 1 day" : "across \(recap.daysLogged) days")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func stats(_ recap: MonthRecap) -> some View {
        HStack(spacing: 8) {
            StatTile(value: "\(recap.daysLogged)", label: "of \(recap.daysSoFar) days")
            StatTile(value: "\(recap.longestRun)", label: recap.longestRun == 1 ? "day in a row, at most" : "days in a row")
            StatTile(value: "\(recap.finished.count)", label: "finished")
        }
    }

    @ViewBuilder
    private func timeByMedium(_ summary: MonthSummary) -> some View {
        let rows = summary.minutesByKind.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        if let peak = rows.first?.value, peak > 0 {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Where the time went")
                ForEach(rows, id: \.key) { kind, minutes in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(kind.displayName)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(minutes.hoursLabel)
                                .font(.subheadline)
                                .foregroundStyle(Theme.muted)
                        }
                        GeometryReader { proxy in
                            Capsule()
                                .fill(kind.color)
                                .frame(width: max(8, proxy.size.width * minutes / peak))
                        }
                        .frame(height: 8)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private func mostTime(_ recap: MonthRecap, items: [UUID: Item]) -> some View {
        let top = recap.tallies.prefix(3).compactMap { tally in items[tally.itemID].map { (tally, $0) } }
        if !top.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Most time with")
                ForEach(top, id: \.0.itemID) { tally, item in
                    Button { editing = item } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 7)
                                .frame(width: 40, height: 60)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                Text(tallyLine(tally, kind: item.kind))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func finished(_ recap: MonthRecap, items: [UUID: Item]) -> some View {
        let done = recap.finished.compactMap { items[$0] }
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Finished")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4), spacing: 12) {
                    ForEach(done) { item in
                        Button { editing = item } label: {
                            VStack(spacing: 4) {
                                ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 8, fallbackTitle: item.title)
                                    .aspectRatio(2 / 3, contentMode: .fit)
                                Text(rating(of: item).map(Stars.text) ?? "No rating")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(rating(of: item) == nil ? Theme.muted : item.kind.color)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(item.title + (rating(of: item).map { ", \($0.formatted()) stars" } ?? ""))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func value(_ summary: MonthSummary) -> some View {
        let byID = Dictionary(services.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let ranked = ValueRanking.sorted(summary.services)
        let best = ranked.first { $0.costPerHour != nil && !$0.isIdle }
        let idle = ranked.filter(\.isIdle).compactMap { byID[$0.serviceID] }
        if summary.subscriptionSpend > 0 {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "What it cost")
                VStack(alignment: .leading, spacing: 6) {
                    if let perHour = summary.subscriptionCostPerHour {
                        Text("\(summary.subscriptionsMostlyEstimated ? "About " : "")\(perHour.money()) an hour on subscriptions")
                            .font(.title3.weight(.bold))
                    }
                    Text("\(summary.subscriptionSpend.money()) on subscriptions, \(summary.subscriptionMinutes.hoursLabel) of use.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.onInkMuted)
                    if let best, let name = byID[best.serviceID], let rate = best.costPerHour {
                        Text("Best value: \(name) at \(rate.money()) an hour.")
                            .font(.subheadline)
                    }
                    if !idle.isEmpty {
                        Text("Not used: \(idle.formatted(.list(type: .and))).")
                            .font(.subheadline)
                            .foregroundStyle(Theme.onInkMuted)
                    }
                }
                .foregroundStyle(Theme.onInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var notes: some View {
        let noted = logs.filter { $0.note != nil && $0.item != nil }
        if !noted.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "What you wrote")
                ForEach(noted) { log in
                    if let note = log.note, let item = log.item {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note)
                                .font(.body.italic())
                            Text(item.title)
                                .font(.footnote)
                                .foregroundStyle(Theme.muted)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: Text

    /// "6 episodes · 5h", "4 days · 2h 40m".
    private func tallyLine(_ tally: ItemTally, kind: MediaKind) -> String {
        let first: String
        if kind.isEpisodic {
            first = tally.episodes == 1 ? "1 episode" : "\(tally.episodes) episodes"
        } else {
            first = tally.days == 1 ? "1 day" : "\(tally.days) days"
        }
        return first + " \u{00B7} " + tally.minutes.hoursLabel
    }

    private func rating(of item: Item) -> Double? {
        logs.last { $0.item?.id == item.id && $0.kind == .finished }?.rating
    }
}

private struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title.weight(.heavy))
                .monospacedDigit()
            Text(label)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(.horizontal, 6)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
