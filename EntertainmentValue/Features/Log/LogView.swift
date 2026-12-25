import Combine
import SwiftData
import SwiftUI

/// The home tab: the month at a glance, the covers of everything on the go
/// for logging today, and what you got to each day.
struct LogView: View {
    var onAdd: () -> Void = {}
    /// Goes up each time something is added, which brings back this
    /// month's covers.
    var addedCount = 0

    @Environment(\.scenePhase) private var scenePhase
    @State private var month = MonthKey(.now)
    @State private var day = Calendar.current.startOfDay(for: .now)
    /// True while a sheet or alert is open over the covers. The day doesn't
    /// turn over under it; it waits until that closes.
    @State private var presenting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                LogMonth(month: month, today: day, onAdd: onAdd) { isPresenting in
                    presenting = isPresenting
                    if !isPresenting { refreshDay() }
                }
                .id(LogMonthID(month: month, day: day))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .paperBackground()
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: addedCount) { _, _ in month = MonthKey(day) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            refreshDay()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Log")
                .font(.largeTitle.weight(.heavy))
            Spacer()
            MonthPicker(month: $month)
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 40, height: 40)
                    .background(Theme.ink, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Add something")
            .accessibilityIdentifier("addSomething")
        }
        .padding(.top, 8)
        .padding(.horizontal, 4)
    }

    /// Moves to a new day once nothing is open, and follows it into a new
    /// month when the current one was showing.
    private func refreshDay() {
        guard !presenting else { return }
        let today = Calendar.current.startOfDay(for: .now)
        guard today != day else { return }
        if month == MonthKey(day) { month = MonthKey(today) }
        day = today
    }
}

private struct LogMonthID: Hashable {
    let month: MonthKey
    let day: Date
}

/// A menu of the last two years of months.
struct MonthPicker: View {
    @Binding var month: MonthKey

    var body: some View {
        let now = MonthKey(.now)
        Menu {
            ForEach(0..<24, id: \.self) { offset in
                let option = now.adding(months: -offset)
                Button(option.title(includeYear: option.year != now.year)) { month = option }
            }
        } label: {
            HStack(spacing: 4) {
                Text(month.title(includeYear: month.year != now.year))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 6).frame(minHeight: 36)
            .background(Theme.raised, in: Capsule())
            .overlay(Capsule().stroke(Theme.line, lineWidth: 1.5))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Month")
        .accessibilityValue(month.title())
    }
}

/// One month of the log.
struct LogMonth: View {
    let month: MonthKey
    /// The day the covers log, shown when it falls in this month.
    let today: Date
    var onAdd: () -> Void = {}
    var onPresentingChange: (Bool) -> Void = { _ in }

    @Query private var logs: [Log]
    @State private var editing: Item?
    @State private var checkInDay: CheckInDay?
    /// True while the cover row has a sheet or alert open.
    @State private var rowPresenting = false
    @State private var recapMonth: MonthKey?

    init(
        month: MonthKey,
        today: Date,
        onAdd: @escaping () -> Void = {},
        onPresentingChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.month = month
        self.today = today
        self.onAdd = onAdd
        self.onPresentingChange = onPresentingChange
        let start = month.start()
        let end = month.end()
        _logs = Query(filter: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false }, sort: \Log.date, order: .reverse)
    }

    private var calendar: Calendar { .current }

    /// Anything open here holds the day still, including the fill-in sheet
    /// and everything opened from inside it.
    private var isPresenting: Bool {
        rowPresenting || editing != nil || checkInDay != nil || recapMonth != nil
    }

    /// Every day in the month up to today, newest first.
    private var days: [Date] {
        let start = month.start()
        let today = calendar.startOfDay(for: .now)
        var result: [Date] = []
        var day = start
        while day < month.end() && day <= today {
            result.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result.reversed()
    }

    private var logsByDay: [Date: [Log]] {
        Dictionary(grouping: logs) { calendar.startOfDay(for: $0.date) }
            .mapValues { $0.sorted { $0.date < $1.date } }
    }

    var body: some View {
        let byDay = logsByDay
        let days = self.days
        VStack(alignment: .leading, spacing: 18) {
            if month == MonthKey(today), MonthRecap.promptsLastMonth(today: today) {
                RecapPrompt(month: month.previous) { recapMonth = month.previous }
            }
            Button { recapMonth = month } label: {
                MonthCard(month: month, days: days.reversed(), logsByDay: byDay)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the month's recap")
            .accessibilityIdentifier("monthCard")
            if month == MonthKey(today) {
                VStack(alignment: .leading, spacing: 2) {
                    QuickLog(day: today, onAdd: onAdd) { rowPresenting = $0 }
                    Text("Tap a cover to log it. Hold for more.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 4)
                }
            }
            ForEach(LogSection.build(days: days, logsByDay: byDay)) { section in
                switch section.content {
                case let .day(day, dayLogs):
                    DaySection(day: day, logs: dayLogs, onOpen: { editing = $0 }) {
                        checkInDay = CheckInDay(date: day)
                    }
                case let .gap(first, last):
                    EmptyRun(first: first, last: last) { day in
                        checkInDay = CheckInDay(date: day)
                    }
                }
            }
        }
        .sheet(item: $editing) { item in
            ItemEditor(item: item)
        }
        .sheet(item: $recapMonth) { month in
            RecapView(month: month)
        }
        .sheet(item: $checkInDay) { target in
            BackfillSheet(day: target.date)
        }
        .onChange(of: isPresenting) { _, value in onPresentingChange(value) }
    }
}

struct CheckInDay: Identifiable {
    let date: Date
    var id: Date { date }
}

/// Either a day with logs or a run of empty days.
struct LogSection: Identifiable {
    enum Content {
        case day(Date, [Log])
        case gap(first: Date, last: Date)
    }

    let id: Date
    let content: Content

    /// Days are newest first. Today always gets its own section, even when
    /// empty, so there is somewhere to tap.
    static func build(days: [Date], logsByDay: [Date: [Log]], calendar: Calendar = .current) -> [LogSection] {
        var sections: [LogSection] = []
        var gap: [Date] = []
        func flushGap() {
            guard let newest = gap.first, let oldest = gap.last else { return }
            sections.append(LogSection(id: oldest, content: .gap(first: oldest, last: newest)))
            gap = []
        }
        for day in days {
            if let dayLogs = logsByDay[day], !dayLogs.isEmpty {
                flushGap()
                sections.append(LogSection(id: day, content: .day(day, dayLogs)))
            } else if calendar.isDateInToday(day) {
                sections.append(LogSection(id: day, content: .day(day, [])))
            } else {
                gap.append(day)
            }
        }
        flushGap()
        return sections
    }
}

/// "Your November": a way into last month's recap for the first week of a
/// new one, shown only when that month had anything logged.
private struct RecapPrompt: View {
    let month: MonthKey
    let onOpen: () -> Void

    @Query private var logs: [Log]

    init(month: MonthKey, onOpen: @escaping () -> Void) {
        self.month = month
        self.onOpen = onOpen
        let start = month.start()
        let end = month.end()
        var descriptor = FetchDescriptor<Log>(predicate: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false })
        descriptor.fetchLimit = 1
        _logs = Query(descriptor)
    }

    var body: some View {
        if !logs.isEmpty {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.title3.weight(.bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your \(month.title(includeYear: month.year != MonthKey(.now).year))")
                            .font(.body.weight(.bold))
                        Text("See how the month went")
                            .font(.subheadline)
                            .foregroundStyle(Theme.onInkMuted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(Theme.onInk)
                .padding(14)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recapPrompt")
        }
    }
}

/// "October so far · 14 of 21 days", the month's flower, and a strip of days.
private struct MonthCard: View {
    let month: MonthKey
    /// Oldest first.
    let days: [Date]
    let logsByDay: [Date: [Log]]

    var body: some View {
        let logged = days.filter { !(logsByDay[$0]?.isEmpty ?? true) }.count
        let isCurrent = month == MonthKey(.now)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isCurrent ? "\(month.title(includeYear: false)) so far" : month.title())
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 4) {
                        Text("\(logged) of \(days.count) days")
                        Text("\u{00B7}")
                        Text("Recap")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.ink)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.ink)
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                }
                Spacer()
                FlowerView(shares: shares)
                    .frame(width: 48, height: 48)
            }
            DayStrip(month: month, logsByDay: logsByDay)
                .frame(height: 22)
        }
        .padding(14)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var shares: [MediaKind: Double] {
        var minutes: [MediaKind: Double] = [:]
        for log in logsByDay.values.joined() {
            guard let kind = log.item?.kind else { continue }
            // A day with no minutes still earns a sliver of petal.
            minutes[kind, default: 0] += max(log.minutes, 5)
        }
        return ValueMath.flowerShares(minutes)
    }
}

/// One cell per day of the month, coloured by that day's main medium.
private struct DayStrip: View {
    let month: MonthKey
    let logsByDay: [Date: [Log]]

    var body: some View {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: month.start())?.count ?? 30
        let today = calendar.startOfDay(for: .now)
        HStack(spacing: 2.5) {
            ForEach(0..<count, id: \.self) { offset in
                let day = calendar.date(byAdding: .day, value: offset, to: month.start()) ?? month.start()
                let kind = DayStrip.topKind(logsByDay[day] ?? [])
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(kind?.color ?? Theme.line)
                    .opacity(day > today ? 0.35 : 1)
                    .overlay {
                        if day == today {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .stroke(Theme.ink, lineWidth: 1.5)
                                .padding(-2)
                        }
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Days with logs this month")
    }

    static func topKind(_ logs: [Log]) -> MediaKind? {
        var minutes: [MediaKind: Double] = [:]
        for log in logs {
            guard let kind = log.item?.kind else { continue }
            minutes[kind, default: 0] += max(log.minutes, 5)
        }
        return minutes.max { $0.value < $1.value }?.key
    }
}

/// "Yesterday Thu 24" and a cover for each thing logged that day, with a few
/// words under it, then any notes.
private struct DaySection: View {
    let day: Date
    let logs: [Log]
    let onOpen: (Item) -> Void
    let onCheckIn: () -> Void

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.title3.weight(.bold))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if !isToday {
                    Button(action: onCheckIn) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change \(title)")
                    .accessibilityIdentifier("change.\(dayKey)")
                }
            }
            .frame(minHeight: 44)
            if logs.isEmpty {
                Text(isToday ? "Nothing yet today." : "Nothing logged.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            } else {
                FlowLayout(spacing: 10) {
                    ForEach(logs) { log in
                        if let item = log.item {
                            Button { onOpen(item) } label: {
                                LogThumb(log: log, item: item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("thumb.\(item.title)")
                        }
                    }
                }
                ForEach(logs.filter { $0.note != nil }) { log in
                    if let note = log.note, let item = log.item {
                        Text(log.isQuote ? note : "\(item.title): \(note)")
                            .font(.subheadline.italic())
                            .foregroundStyle(Theme.muted)
                            .padding(.leading, 2)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    /// "2026-12-24" in the current time zone, for the demo tour.
    private var dayKey: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    private var subtitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) || calendar.isDateInYesterday(day) {
            return day.formatted(.dateTime.weekday(.abbreviated).day())
        }
        return day.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// A small cover and what happened: "×2", "→ 43%", "played", or the stars
/// it got.
struct LogThumb: View {
    let log: Log
    let item: Item

    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 60

    var body: some View {
        VStack(spacing: 4) {
            ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 7, fallbackTitle: item.title)
                .frame(width: width - 8, height: (width - 8) * 1.5)
            Text(note)
                .font(.caption.weight(.bold))
                .foregroundStyle(log.rating == nil ? Theme.ink : item.kind.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(spokenNote)")
    }

    private var short: String {
        LogDetail.short(
            kind: item.kind, logKind: log.kind, count: log.count, percent: log.percent,
            page: log.page, minutes: log.minutes, measured: log.durationSource == .measured,
            prefersPages: item.progressMode == .pages
        )
    }

    private var note: String {
        log.rating.map(Stars.text) ?? short
    }

    private var spokenNote: String {
        guard let rating = log.rating else { return short }
        return "\(short), \(rating.formatted()) stars"
    }
}

/// An earlier day's covers, four across, for filling in a day you missed.
private struct BackfillSheet: View {
    let day: Date

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.wide)))
                            .font(.largeTitle.weight(.heavy))
                        Text(day.formatted(.dateTime.day().month(.wide)))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                }
                Text("Tap a cover to log it for this day. Hold for more.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                QuickLog(day: day, arrangement: .grid)
            }
            .padding(20)
        }
        .paperBackground()
        .presentationDragIndicator(.visible)
    }
}

/// "Wed 15: nothing logged [Add]", or a run of quiet days whose Add button
/// asks which day.
private struct EmptyRun: View {
    let first: Date
    let last: Date
    let onAdd: (Date) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Theme.line).frame(height: 1)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .layoutPriority(1)
            if Calendar.current.isDate(first, inSameDayAs: last) {
                Button { onAdd(last) } label: { addLabel }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add to \(last.formatted(.dateTime.weekday(.wide).day().month()))")
            } else {
                Menu {
                    ForEach(days, id: \.self) { day in
                        Button(day.formatted(.dateTime.weekday(.wide).day().month())) { onAdd(day) }
                    }
                } label: { addLabel }
                .accessibilityLabel("Add to one of these days")
            }
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private var addLabel: some View {
        Text("Add")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6).frame(minHeight: 32)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line, lineWidth: 1.5))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    /// Newest first.
    private var days: [Date] {
        let calendar = Calendar.current
        var result: [Date] = []
        var day = calendar.startOfDay(for: last)
        while day >= calendar.startOfDay(for: first) {
            result.append(day)
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return result
    }

    private var label: String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day()
        if Calendar.current.isDate(first, inSameDayAs: last) {
            return "\(first.formatted(style)): nothing logged"
        }
        return "\(first.formatted(style)) to \(last.formatted(style)): nothing"
    }
}

enum Stars {
    /// "★★★★½"
    static func text(_ rating: Double) -> String {
        let whole = Int(rating.rounded(.down))
        let half = rating - Double(whole) >= 0.5
        return String(repeating: "★", count: whole) + (half ? "½" : "")
    }
}

/// Lays children out left to right, wrapping onto new lines.
nonisolated struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
                )
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
