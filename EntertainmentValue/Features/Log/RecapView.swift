import SwiftData
import SwiftUI

/// A month looked back on: how much, on how many days, what took the time,
/// what got finished, what it cost and the notes you left.
struct RecapView: View {
    let month: MonthKey

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var logs: [Log]
    @Query(sort: \Service.name) private var services: [Service]
    @State private var editing: Item?

    init(month: MonthKey) {
        self.month = month
        let start = month.start()
        let end = month.end()
        _logs = Query(filter: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false }, sort: \Log.date)
    }

    private var isCurrent: Bool { month == MonthKey(.now) }
    /// "November", or "November 2025" for another year.
    private var name: String { month.title(includeYear: month.year != MonthKey(.now).year) }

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
            // The recap shows only subscriptions.
            purchases: []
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
                    Text(isCurrent ? "Nothing logged yet this month." : "Nothing was logged in \(name).")
                        .font(.body)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    // Subscriptions still cost something in a quiet month.
                    value(summary)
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

    /// Done sits beside the title, or above it at the largest text sizes
    /// so the month's name keeps the full width.
    private var header: some View {
        let title = VStack(alignment: .leading, spacing: 2) {
            Text(isCurrent ? "\(name) so far" : name)
                .font(.largeTitle.weight(.heavy))
            Text(isCurrent ? "Your month, up to today" : "Your month, looked back on")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
        }
        let done = Button("Done") { dismiss() }
            .font(.body.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier("recap.done")
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Spacer(); done }
                    title
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer()
                    done
                }
            }
        }
    }

    private func headline(_ recap: MonthRecap, summary: MonthSummary) -> some View {
        VStack(spacing: 10) {
            FlowerView(shares: MonthFlower.shares(logs))
                .frame(width: 150, height: 150)
            Text(summary.minutes.hoursLabel(guessed: summary.isMostlyEstimated))
                .font(.largeTitle.weight(.heavy))
            Text(recap.daysLogged == 1 ? "on 1 day" : "across \(recap.daysLogged) days")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func stats(_ recap: MonthRecap) -> some View {
        // Side by side, or stacked once the text is too big for three across.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            StatTile(value: "\(recap.daysLogged)", label: "of \(recap.daysSoFar) days")
            StatTile(value: "\(recap.longestRun)", label: recap.longestRun == 1 ? "day in a row, at most" : "days in a row")
            StatTile(value: "\(recap.finished.count)", label: "finished")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func timeByMedium(_ summary: MonthSummary) -> some View {
        let order = MediaKind.allCases
        let rows = summary.minutesByKind.filter { $0.value > 0 }.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return (order.firstIndex(of: lhs.key) ?? 0) < (order.firstIndex(of: rhs.key) ?? 0)
        }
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
        let top = recap.tallies.filter { $0.minutes > 0 }.prefix(3).compactMap { tally in items[tally.itemID].map { (tally, $0) } }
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
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text(tallyLine(tally, kind: item.kind))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                                    .multilineTextAlignment(.leading)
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 12) {
                    ForEach(done) { item in
                        Button { editing = item } label: {
                            VStack(spacing: 4) {
                                ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 8, fallbackTitle: item.title)
                                    .aspectRatio(2 / 3, contentMode: .fit)
                                Text(rating(of: item).map(Stars.text) ?? "No rating")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(rating(of: item) == nil ? Theme.muted : item.kind.color)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title + (rating(of: item).map { ", \($0.formatted()) stars" } ?? ", No rating"))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func value(_ summary: MonthSummary) -> some View {
        let byID = Dictionary(services.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let ranked = ValueRanking.sorted(summary.services)
        // Only a paid, used service has a rate worth comparing.
        let best = ranked.first { $0.charge > 0 && $0.minutes > 0 }
        let idle = ranked.filter(\.isIdle).compactMap { byID[$0.serviceID] }
        if summary.subscriptionSpend > 0 {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "What it cost")
                VStack(alignment: .leading, spacing: 6) {
                    if let perHour = summary.subscriptionCostPerHour {
                        Text("\(summary.subscriptionsMostlyEstimated ? "About " : "")\(perHour.money()) an hour on subscriptions")
                            .font(.title3.weight(.bold))
                    }
                    Text("\(summary.subscriptionSpend.money()) on subscriptions, \(summary.subscriptionMinutes.hoursLabel(guessed: summary.subscriptionsMostlyEstimated)) of use.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.onInkMuted)
                    if let best, let name = byID[best.serviceID], let rate = best.costPerHour {
                        Text("Best value: \(name) at \(best.isMostlyEstimated ? "about " : "")\(rate.money()) an hour.")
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
        // The latest rating given at a finish this month, so a rewatch with
        // the rating skipped doesn't hide the first one.
        logs.last { $0.item?.id == item.id && $0.kind == .finished && $0.rating != nil }?.rating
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
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity)
        .padding(.horizontal, 6)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
