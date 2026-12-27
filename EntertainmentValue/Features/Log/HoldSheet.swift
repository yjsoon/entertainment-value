import SwiftData
import SwiftUI

/// Opened by holding a cover: set how many episodes or how far through,
/// log a length of time, finish, or take the day back.
struct HoldSheet: View {
    let item: Item
    let day: Date
    @Binding var errorMessage: String?
    let act: (QuickAction) -> Void

    /// The highest page the sheet accepts, well past any real book.
    static let pageCeiling = 100_000

    @Environment(\.dismiss) private var dismiss
    @Query private var dayLogs: [Log]
    @State private var draft = ""
    @State private var confirmingRemove = false
    @FocusState private var fieldFocused: Bool

    init(item: Item, day: Date, errorMessage: Binding<String?>, act: @escaping (QuickAction) -> Void) {
        self.item = item
        self.day = day
        _errorMessage = errorMessage
        self.act = act
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        _dayLogs = Query(filter: #Predicate<Log> { $0.date >= start && $0.date < end && $0.backdated == false }, sort: \Log.date)
    }

    private var log: Log? { dayLogs.last { $0.item?.id == item.id } }
    private var colour: Color { item.kind.color }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var dayName: String {
        isToday ? "today" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                controls
                footer
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .paperBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { draft = currentPosition }
        .confirmationDialog(
            "Remove \(item.title) from \(dayName)?",
            isPresented: $confirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                act(.remove)
                dismiss()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            if let log { Text(RemoveMessage.text(for: log)) }
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ArtworkView(url: item.artworkURL, kind: item.kind, cornerRadius: 8)
                .frame(width: 48, height: 72)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                Text(loggedLine)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button("Done") { dismiss() }
                .font(.body.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("hold.done")
        }
    }

    // MARK: Controls by medium

    @ViewBuilder
    private var controls: some View {
        switch item.kind {
        case .tv, .podcast:
            episodeCounter
            finishButton(item.kind == .tv ? "Finished the show" : "Stopped listening")
        case .book, .comic:
            if item.progressMode == .read {
                wideButton(log == nil ? "Read" : "Read \u{2713}", filled: log != nil, action: toggle)
                    .accessibilityIdentifier("hold.toggle")
            } else {
                positionEntry
            }
            finishButton("Finished")
        case .game, .music, .other:
            wideButton(log == nil ? item.kind.sessionButton : item.kind.sessionButton + " \u{2713}", filled: log != nil, action: toggle)
                .accessibilityIdentifier("hold.toggle")
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "How long?")
                FlowLayout(spacing: 8) {
                    ForEach([30.0, 60, 120, 180], id: \.self) { minutes in
                        let chosen = log?.durationSource == .measured && log?.minutes == minutes
                        chip(minutes.hoursLabel, filled: chosen) { act(.session(minutes)) }
                            .accessibilityIdentifier("hold.session.\(Int(minutes))")
                    }
                }
            }
            finishButton("Finished")
        case .film:
            wideButton(log?.kind == .finished ? "Watched \u{2713}" : "Watched", filled: log?.kind == .finished) { act(.watched) }
                .accessibilityIdentifier("hold.watched")
            if log == nil {
                wideButton("Watched part of it", filled: false) { act(.session(45)) }
            }
        }
    }

    private var episodeCounter: some View {
        let count = log?.count ?? 0
        return HStack(spacing: 16) {
            roundButton("minus", enabled: count > 0) {
                // Going to zero removes the day; ask first when that loses a
                // rating or note.
                if count == 1, let log, log.kind != .finished, log.rating != nil || log.note != nil {
                    confirmingRemove = true
                } else {
                    act(.episodes(-1))
                }
            }
                .accessibilityLabel("One fewer episode")
                .accessibilityIdentifier("hold.minus")
            VStack(spacing: 0) {
                Text("\(count)")
                    .font(.largeTitle.weight(.heavy))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(count == 1 ? "episode" : "episodes")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            roundButton("plus", enabled: true) { act(.episodes(1)) }
                .accessibilityLabel("One more episode")
                .accessibilityIdentifier("hold.plus")
        }
        .animation(.snappy(duration: 0.2), value: count)
    }

    /// A typed percentage or page, nudged by the step either way.
    private var positionEntry: some View {
        let pages = item.progressMode == .pages
        let step = pages ? Double(ReadingMath.pageStep) : ReadingMath.percentStep
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: pages ? "Which page are you on?" : "How far through?")
            HStack(spacing: 10) {
                roundButton("minus", enabled: true) { nudge(by: -step) }
                    .accessibilityLabel(pages ? "\(ReadingMath.pageStep) pages back" : "\(Int(step))% less")
                HStack(spacing: 4) {
                    if pages {
                        Text("p.").foregroundStyle(Theme.muted)
                    }
                    TextField(pages ? "Page" : "Percent", text: $draft)
                        .keyboardType(pages ? .numberPad : .decimalPad)
                        .focused($fieldFocused)
                        .multilineTextAlignment(.center)
                        .font(.title2.weight(.heavy))
                        .monospacedDigit()
                        .accessibilityIdentifier("hold.position")
                    if !pages {
                        Text("%").foregroundStyle(Theme.muted)
                    }
                }
                .font(.title2.weight(.heavy))
                .padding(.horizontal, 12)
                .frame(minHeight: 52)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                roundButton("plus", enabled: true) { nudge(by: step) }
                    .accessibilityLabel(pages ? "\(ReadingMath.pageStep) pages on" : "\(Int(step))% more")
            }
            if pages, let count = item.pageCount {
                Text("\(item.title) has \(count) pages.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            wideButton("Save", filled: true, action: savePosition)
                .accessibilityIdentifier("hold.save")
            if log == nil {
                chip("Just read, no position", filled: false) { act(.toggle) }
                    .accessibilityIdentifier("hold.toggle")
            }
        }
    }

    private var footer: some View {
        FlowLayout(spacing: 8) {
            chip("Edit", filled: false) { act(.edit) }
            if item.status == .active {
                chip("Shelve", filled: false) { act(.shelve) }
            }
            if log != nil {
                Button(isToday ? "Remove from today" : "Remove this day", role: .destructive) {
                    confirmingRemove = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.danger)
                .frame(minHeight: 44)
                .accessibilityIdentifier("hold.remove")
            }
        }
        .padding(.top, 4)
    }

    // MARK: Pieces

    /// Finishes, or once finished reopens the rating, where the finish can
    /// be undone.
    private func finishButton(_ title: String) -> some View {
        let finished = log?.kind == .finished
        return wideButton(finished ? "\(title) \u{2713}" : title, filled: finished) { act(.watched) }
            .accessibilityHint(finished ? "Opens the rating, where you can undo the finish" : "")
            .accessibilityIdentifier("hold.finish")
    }

    private func wideButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(filled ? item.kind.onColor : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    if filled {
                        shape.fill(colour)
                    } else {
                        shape.fill(Theme.raised)
                        shape.strokeBorder(Theme.line, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func chip(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? item.kind.onColor : Theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    if filled {
                        shape.fill(colour)
                    } else {
                        shape.fill(Theme.raised)
                        shape.strokeBorder(Theme.line, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func roundButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.bold))
                .foregroundStyle(symbol == "plus" ? item.kind.onColor : Theme.ink)
                .frame(width: 52, height: 52)
                .background {
                    if symbol == "plus" {
                        Circle().fill(colour)
                    } else {
                        Circle().strokeBorder(Theme.line, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    // MARK: Text and entry

    private var loggedLine: String {
        guard let log else { return "Nothing logged \(dayName)" }
        let note = LogDetail.short(
            kind: item.kind, logKind: log.kind, count: log.count, percent: log.percent,
            page: log.page, minutes: log.minutes, measured: log.durationSource == .measured,
            prefersPages: item.progressMode == .pages
        )
        return isToday ? "Today: \(note)" : "\(dayName): \(note)"
    }

    /// Where the day stands, or where it stood before.
    private var currentPosition: String {
        if item.progressMode == .pages {
            return (log?.page ?? item.page(before: day)).map(String.init) ?? ""
        }
        return (log.flatMap { item.percent(of: $0) } ?? item.percent(before: day))
            .map { String(Int($0.rounded())) } ?? ""
    }

    /// A plain "read" or "played" comes off with a tap; anything more asks.
    private func toggle() {
        if let log, !Library.isPlainTap(log) {
            confirmingRemove = true
        } else {
            act(.toggle)
        }
    }

    private func nudge(by step: Double) {
        let typed = Double(normalisedDraft) ?? 0
        let current = typed.isFinite ? typed : 0
        let pages = item.progressMode == .pages
        let upper = Double(pages ? item.pageCount ?? Self.pageCeiling : 100)
        let next = min(max(0, current + step), upper)
        // Pages are whole; a percentage keeps its fraction ("48.5").
        draft = pages ? String(Int(next)) : next.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    /// The draft as a plain number: no spaces or "%", and a full stop for
    /// the decimal point.
    private var normalisedDraft: String {
        draft.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: ".")
    }

    private func savePosition() {
        let text = normalisedDraft
        if item.progressMode == .pages {
            guard let page = Int(text), (0...Self.pageCeiling).contains(page) else {
                errorMessage = "Type a page number, like 120."
                return
            }
            act(.setPage(page))
        } else {
            guard let value = Double(text), (0...100).contains(value) else {
                errorMessage = "Type a percentage from 0 to 100."
                return
            }
            act(.setPercent(value))
        }
        fieldFocused = false
        if log?.kind != .finished { dismiss() }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
