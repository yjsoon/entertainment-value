import SwiftData
import SwiftUI

/// What a tap on a cover, or a control in its hold sheet, asks for.
enum QuickAction {
    /// Episodes up or down.
    case episodes(Int)
    /// "Played" or "Read": on, or off again.
    case toggle
    /// "+5%" or "+20 pages".
    case step
    /// A typed percentage.
    case setPercent(Double)
    /// A typed page.
    case setPage(Int)
    case finish
    /// Finishes a film, or reopens the rating of one already watched.
    case watched
    case session(Double)
    /// Removes the day's log.
    case remove
    case shelve
    case edit
}

/// The covers of everything in progress, for logging a day without a row per
/// item. Tap a cover to log it once; hold it for amounts, finishing and the
/// rest. Covers logged that day carry a badge.
struct QuickLog: View {
    enum Arrangement {
        /// One scrolling row, on the Log tab.
        case row
        /// A grid four across, when filling in an earlier day.
        case grid
    }

    let day: Date
    var arrangement: Arrangement = .row
    var onAdd: () -> Void = {}
    /// Told when a sheet or alert opens or closes, so the day doesn't turn
    /// over underneath one.
    var onPresentingChange: (Bool) -> Void = { _ in }

    @Environment(\.modelContext) private var context

    @Query(sort: \Item.addedAt) private var allItems: [Item]
    @Query private var dayLogs: [Log]

    /// Cover order, fixed when the view appears so covers never move under a
    /// finger. Items that turn up later go first.
    @State private var order: [UUID] = []
    @State private var holding: Item?
    @State private var ratingTarget: RatingTarget?
    @State private var editing: Item?
    @State private var errorMessage: String?
    /// Opened once the hold sheet has gone, since one sheet can't open over
    /// another.
    @State private var afterHold: AfterHold?
    /// Something just logged for the first time with nobody saying where
    /// it's from. Asked once the other sheets have gone.
    @State private var askingSource: Item?
    @State private var pendingSource: Item?
    @State private var tapCount = 0

    private enum AfterHold {
        case rating(RatingTarget)
        case edit(Item)
    }

    init(
        day: Date,
        arrangement: Arrangement = .row,
        onAdd: @escaping () -> Void = {},
        onPresentingChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.day = day
        self.arrangement = arrangement
        self.onAdd = onAdd
        self.onPresentingChange = onPresentingChange
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        _dayLogs = Query(filter: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false }, sort: \Log.date)
    }

    private var library: Library { Library(context: context) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// Today: everything in progress, plus anything logged today (a film
    /// finished today stays until tomorrow). An earlier day: anything in
    /// progress now or logged on or after that day, so a show finished since
    /// can still be filled in.
    private var candidates: [Item] {
        let start = Calendar.current.startOfDay(for: day)
        let loggedThatDay = Set(dayLogs.compactMap { $0.item?.id })
        return allItems.filter { item in
            if loggedThatDay.contains(item.id) { return true }
            if isToday { return item.status == .active }
            return item.status == .active || item.dayLogs.contains { $0.date >= start }
        }
    }

    private var items: [Item] {
        var byID: [UUID: Item] = [:]
        for item in candidates { byID[item.id] = item }
        let known = order.compactMap { byID[$0] }
        let newcomers = byID.values
            .filter { !order.contains($0.id) }
            .sorted { $0.lastActivityAt > $1.lastActivityAt }
        return newcomers + known
    }

    private var logsByItem: [UUID: Log] {
        var result: [UUID: Log] = [:]
        for log in dayLogs {
            if let id = log.item?.id { result[id] = log }
        }
        return result
    }

    var body: some View {
        let items = self.items
        let logs = logsByItem
        Group {
            if items.isEmpty {
                emptyState
            } else {
                switch arrangement {
                case .row:
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(items) { item in cover(item, log: logs[item.id]) }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                    }
                    .scrollClipDisabled()
                    .padding(.horizontal, -16)
                case .grid:
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4),
                        spacing: 14
                    ) {
                        ForEach(items) { item in cover(item, log: logs[item.id]) }
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: logs.count)
        .sensoryFeedback(.impact(weight: .light), trigger: tapCount)
        .onAppear { snapshotOrder() }
        .onChange(of: isPresenting) { _, value in onPresentingChange(value) }
        .sheet(item: $holding, onDismiss: openAfterHold) { item in
            HoldSheet(item: item, day: day, errorMessage: $errorMessage) { perform($0, on: item) }
        }
        .sheet(item: $ratingTarget, onDismiss: askPendingSource) { target in
            RatingSheet(log: target.log, onUndo: { undoFinish(target) })
        }
        .sheet(item: $askingSource) { item in
            SourcePrompt(item: item, day: day)
        }
        .sheet(item: $editing) { item in
            ItemEditor(item: item)
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func cover(_ item: Item, log: Log?) -> some View {
        QuickCover(
            item: item,
            log: log,
            day: day,
            inRow: arrangement == .row,
            onTap: { tap(item) },
            onHold: { holding = item }
        )
    }

    private var emptyState: some View {
        HStack(spacing: 12) {
            Text(isToday ? "Nothing on the go. Add what you're watching, reading, playing or listening to." : "Nothing in progress.")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            if isToday {
                Button(action: onAdd) {
                    Text("Add")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.paper)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Theme.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Actions

    private var isPresenting: Bool {
        holding != nil || afterHold != nil || ratingTarget != nil || editing != nil || errorMessage != nil
            || askingSource != nil || pendingSource != nil
    }

    /// One tap logs once: another episode, another 5% or 20 pages, "played"
    /// or "read". A second tap on a plain "played" or "read" takes it back.
    /// A day that holds more than a tap opens the hold sheet instead, so a
    /// tap never wipes it.
    private func tap(_ item: Item) {
        let log = item.log(on: day)
        switch item.kind {
        case .tv, .podcast:
            if log?.kind == .finished { holding = item } else { perform(.episodes(1), on: item) }
        case .film:
            perform(.watched, on: item)
        case .game, .music, .other:
            if let log, !Library.isPlainTap(log) { holding = item } else { perform(.toggle, on: item) }
        case .book, .comic:
            if log?.kind == .finished {
                holding = item
            } else if item.progressMode == .read {
                if let log, !Library.isPlainTap(log) { holding = item } else { perform(.toggle, on: item) }
            } else {
                perform(.step, on: item)
            }
        }
    }

    private func perform(_ action: QuickAction, on item: Item) {
        // How the day stood before this tap, so a finish can be undone to it.
        let before = library.dayState(of: item, on: day)
        let hadNoDays = item.dayLogs.isEmpty
        do {
            switch action {
            case let .episodes(delta):
                try library.addEpisodes(delta, to: item, on: day)
            case .toggle:
                // Only ever reached for a plain tap; the store leaves a
                // richer day alone in any case.
                try library.toggleDay(item, on: day)
            case .step:
                if item.progressMode == .pages {
                    let current = item.log(on: day)?.page ?? item.page(before: day) ?? 0
                    rateIfFinished(try library.setPage(current + ReadingMath.pageStep, on: item, day: day), before: before)
                } else {
                    rateIfFinished(try library.addPercent(to: item, on: day), before: before)
                }
            case let .setPercent(value):
                rateIfFinished(try library.setPercent(value, on: item, day: day), before: before)
            case let .setPage(page):
                rateIfFinished(try library.setPage(min(page, HoldSheet.pageCeiling), on: item, day: day), before: before)
            case .finish:
                rate(RatingTarget(log: try library.finish(item, on: day), before: before))
            case .watched:
                if let log = item.log(on: day), log.kind == .finished {
                    rate(RatingTarget(log: log, before: nil))
                    return
                }
                rate(RatingTarget(log: try library.finish(item, on: day), before: before))
            case let .session(minutes):
                try library.logSession(on: item, minutes: minutes, on: day)
            case .remove:
                if let log = item.log(on: day) { try library.delete(log) }
            case .shelve:
                try library.shelve(item)
                holding = nil
            case .edit:
                if holding != nil {
                    afterHold = .edit(item)
                    holding = nil
                } else {
                    editing = item
                }
                return
            }
            tapCount += 1
            // Only the action that made the item's first day asks; later
            // taps that day, and "Not sure", leave it be.
            if hadNoDays, item.dayLogs.count == 1 {
                askSourceIfFirst(item)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rateIfFinished(_ log: Log, before: Library.DayState) {
        if log.kind == .finished { rate(RatingTarget(log: log, before: before)) }
    }

    private func rate(_ target: RatingTarget) {
        if holding != nil {
            afterHold = .rating(target)
            holding = nil
        } else {
            ratingTarget = target
        }
    }

    private func openAfterHold() {
        switch afterHold {
        case let .rating(target): ratingTarget = target
        case let .edit(item):
            editing = item
            pendingSource = nil
        case nil: askPendingSource()
        }
        afterHold = nil
    }

    /// After the first day logged on something, asks where it's from unless
    /// someone has already said.
    private func askSourceIfFirst(_ item: Item) {
        guard item.hasKnownKind else { return }
        guard item.paid == .unknown || item.paid.guessed else { return }
        if holding != nil || ratingTarget != nil || afterHold != nil {
            pendingSource = item
        } else {
            askingSource = item
        }
    }

    private func askPendingSource() {
        guard let item = pendingSource else { return }
        pendingSource = nil
        // Undoing the finish may have taken the day away again.
        if item.dayLogs.count == 1 { askingSource = item }
    }

    private func undoFinish(_ target: RatingTarget) {
        // Undoing the finish that made the first day takes the question back too.
        pendingSource = nil
        do { try library.undoFinish(target.log, restoring: target.before) } catch { errorMessage = error.localizedDescription }
    }

    private func snapshotOrder() {
        // Logged covers first, in the order they were logged, then the rest by
        // when they last moved.
        let logs = logsByItem
        order = candidates.sorted { lhs, rhs in
            switch (logs[lhs.id], logs[rhs.id]) {
            case let (l?, r?): return l.date < r.date
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.lastActivityAt > rhs.lastActivityAt
            }
        }.map(\.id)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil && holding == nil }, set: { if !$0 { errorMessage = nil } })
    }
}

/// A finish to rate. `before` is the day as it stood before the tap that
/// finished it, when that tap just happened.
struct RatingTarget: Identifiable {
    let log: Log
    let before: Library.DayState?
    var id: UUID { log.id }
}

/// "This removes ×2 and its rating and note."
enum RemoveMessage {
    static func text(for log: Log) -> String {
        guard let item = log.item else { return "" }
        let detail = LogDetail.text(
            kind: item.kind, logKind: log.kind, count: log.count, percent: log.percent,
            previousPercent: item.percent(before: log.date), page: log.page,
            previousPage: item.page(before: log.date), minutes: log.minutes,
            measured: log.durationSource == .measured
        )
        var parts: [String] = []
        if let detail { parts.append(detail) }
        if log.rating != nil || log.note != nil { parts.append("its rating and note") }
        return parts.isEmpty ? "This day's entry will be removed." : "This removes " + parts.joined(separator: " and ") + "."
    }
}

/// A cover with its title on one line. Once logged that day it lifts a
/// badge in the medium's colour: "×2", "43%", or a tick.
struct QuickCover: View {
    let item: Item
    let log: Log?
    let day: Date
    /// A fixed width in the row; the grid sets its own.
    let inRow: Bool
    let onTap: () -> Void
    let onHold: () -> Void

    @ScaledMetric(relativeTo: .caption) private var rowWidth: CGFloat = 72

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 10)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(log == nil ? .clear : item.kind.color, lineWidth: 3)
                }
                .overlay(alignment: .topTrailing) {
                    if log != nil {
                        badge
                            .offset(x: 6, y: -6)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
            Text(item.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(log == nil ? Theme.muted : Theme.ink)
        }
        .frame(width: inRow ? rowWidth : nil)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onLongPressGesture(minimumDuration: 0.4, perform: onHold)
        .animation(.spring(duration: 0.3, bounce: 0.4), value: log != nil)
        .animation(.snappy(duration: 0.2), value: badgeText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(tapHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onTap)
        .accessibilityAction(named: "More options", onHold)
        .accessibilityIdentifier("\(inRow ? "quick" : "fill").\(item.title)")
    }

    @ViewBuilder
    private var badge: some View {
        Group {
            if let badgeText {
                Text(badgeText)
                    .font(.caption.weight(.heavy))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .padding(.horizontal, 7)
            } else {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.heavy))
            }
        }
        .foregroundStyle(item.kind.onColor)
        .frame(minWidth: 24, minHeight: 24)
        .background(item.kind.color, in: Capsule())
        .overlay(Capsule().stroke(Theme.paper, lineWidth: 2))
    }

    /// "×2", "43%" or "p. 120"; nil means a tick.
    private var badgeText: String? {
        guard let log, log.kind != .finished else { return nil }
        if item.kind.isEpisodic, log.count > 0 { return "\u{00D7}\(log.count)" }
        if item.progressMode == .pages, let page = log.page { return "p. \(page)" }
        if let percent = log.percent { return LogDetail.percent(percent) }
        if let page = log.page { return "p. \(page)" }
        return nil
    }

    private var accessibilityValue: String {
        guard let log else { return "Not logged" }
        return "Logged: " + LogDetail.short(
            kind: item.kind, logKind: log.kind, count: log.count, percent: log.percent,
            page: log.page, minutes: log.minutes, measured: log.durationSource == .measured,
            prefersPages: item.progressMode == .pages
        )
    }

    /// Matches what `QuickLog.tap` does, including when a tap opens the
    /// hold sheet instead of logging.
    private var tapHint: String {
        let opensSheet = "Opens more options"
        let richer = log.map { !Library.isPlainTap($0) } ?? false
        switch item.kind {
        case .tv, .podcast:
            return log?.kind == .finished ? opensSheet : "Logs one episode"
        case .film:
            return log?.kind == .finished ? "Opens the rating" : "Logs it as watched"
        case .game, .music, .other:
            if richer { return opensSheet }
            return log == nil ? "Logs that you \(item.kind.sessionWord)" : "Removes this day"
        case .book, .comic:
            if log?.kind == .finished { return opensSheet }
            switch item.progressMode {
            case .read:
                if richer { return opensSheet }
                return log == nil ? "Logs that you read" : "Removes this day"
            case .percent: return "Adds \(Int(ReadingMath.percentStep))%"
            case .pages: return "Adds \(ReadingMath.pageStep) pages"
            }
        }
    }
}
