import SwiftData
import SwiftUI

/// Everything about one item on one screen: its name, how progress counts,
/// where it's from, its status and its history. Changes apply on Save;
/// removing a day from the history asks first and applies straight away.
struct ItemEditor: View {
    let item: Item

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Service.name) private var services: [Service]
    @Query private var purchases: [Purchase]

    @State private var title = ""
    @State private var mode = ProgressMode.percent
    @State private var source = SourceChoice.none
    /// Where it was from when the screen opened; only a change is saved.
    @State private var loadedSource = SourceChoice.none
    @State private var status = ItemStatus.active
    @State private var lengthText = ""
    @State private var pageCountText = ""
    @State private var loadedLengthText = ""
    @State private var loadedPageCountText = ""
    @State private var editingPurchase = false
    /// A price typed in this visit, saved with everything else.
    @State private var pendingPurchase: PurchaseDraft?
    @State private var confirmingDelete = false
    @State private var ratingTarget: Log?
    @State private var loaded = false
    @State private var removalRequested = false
    @State private var confirmingPurchaseRemoval = false
    @State private var logToRemove: Log?
    @State private var errorMessage: String?

    init(item: Item) {
        self.item = item
        let id = item.id
        _purchases = Query(filter: #Predicate<Purchase> { $0.itemID == id }, sort: \Purchase.date)
    }

    private var library: Library { Library(context: context) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                topBar
                header
                if item.hasKnownKind, item.kind.isPaged { progressCard }
                if item.hasKnownKind, item.kind.hasLength { lengthCard }
                sourceCard
                statusCard
                historyCard
                Button("Remove from library", role: .destructive) { confirmingDelete = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("removeItem")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .paperBackground()
        .presentationBackground(Theme.paper)
        .onAppear(perform: load)
        .sheet(isPresented: $editingPurchase) {
            PurchaseEditor(existing: shownPurchase) { pendingPurchase = $0 }
        }
        .sheet(item: $ratingTarget) { log in
            RatingSheet(log: log, editsTime: !log.backdated && item.hasKnownKind)
        }
        .confirmationDialog("Remove \(item.title) and its history?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                // Deleted once the sheet has gone, so nothing reads it after.
                removalRequested = true
                dismiss()
            }
        }
        .confirmationDialog(
            "Remove the price you paid?",
            isPresented: $confirmingPurchaseRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove price", role: .destructive) { save(removingPurchases: true) }
            Button("Keep it") { save(removingPurchases: false) }
        } message: {
            Text("\(item.title) is no longer marked as bought. Its price can stay on record or go.")
        }
        .confirmationDialog(
            "Remove this day?",
            isPresented: logRemovalBinding,
            titleVisibility: .visible,
            presenting: logToRemove
        ) { log in
            Button("Remove", role: .destructive) { remove(log) }
            Button("Keep", role: .cancel) {}
        } message: { log in
            Text([log.backdated ? "Finished before you started logging" : dayLabel(log.date), detail(log)].filter { !$0.isEmpty }.joined(separator: ": ") + ". This can't be undone.")
        }
        .onDisappear {
            if removalRequested { try? library.delete(item) }
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    private var topBar: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.callout)
                .foregroundStyle(Theme.muted)
                .frame(minHeight: 44)
            Spacer()
            Text("Edit")
                .font(.callout.weight(.bold))
            Spacer()
            Button(action: requestSave) {
                Text("Save")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.paper)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6).frame(minHeight: 40)
                    .background(Theme.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("saveItem")
        }
        .padding(.top, 12)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 14) {
            ArtworkView(url: item.artworkURL, kind: item.kind)
                .frame(width: 72, height: 104)
            VStack(alignment: .leading, spacing: 6) {
                Text("Title")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                TextField("Title", text: $title)
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6).frame(minHeight: 44)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1.5))
                Text(byline)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
    }

    private var progressCard: some View {
        Card(title: "Count progress as") {
            Segmented(
                options: ProgressMode.allCases.map { ($0, $0.displayName) },
                selection: $mode,
                tint: item.kind.color,
                onTint: item.kind.onColor
            )
            switch mode {
            case .percent:
                let percent = item.currentPercent ?? 0
                HStack {
                    Text("Now at")
                    Spacer()
                    Text(LogDetail.percent(percent))
                        .font(.title2.weight(.heavy))
                }
                .font(.subheadline)
                ProgressBar(fraction: percent / 100, colour: item.kind.color)
            case .pages:
                HStack {
                    Text("Now on")
                    Spacer()
                    Text(item.currentPage.map { "Page \($0)" } ?? "Not started")
                        .font(.body.weight(.bold))
                }
                .font(.subheadline)
            case .read:
                Text("Each day you read is one tap, with no position to keep track of.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            HStack {
                Text("Pages in the book")
                    .font(.subheadline)
                Spacer()
                TextField("Unknown", text: $pageCountText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: 100)
            }
            .frame(minHeight: 32)
        }
    }

    private var lengthCard: some View {
        Card(title: item.kind == .film ? "Running time" : item.kind == .music ? "Album length" : "Typical episode") {
            HStack {
                TextField("Minutes", text: $lengthText)
                    .keyboardType(.numberPad)
                    .font(.body.weight(.semibold))
                Text("minutes")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 32)
        }
    }

    private var sourceCard: some View {
        Card(title: "Where it's from") {
            FlowLayout(spacing: 6) {
                ForEach(subscriptionChoices) { service in
                    chip(service.name, selected: source == .service(service.id)) { source = .service(service.id) }
                }
                chip("Bought it", selected: source == .bought) {
                    source = .bought
                    if shownPurchase == nil { editingPurchase = true }
                }
                ForEach(FreeReason.allCases, id: \.self) { reason in
                    chip(reason.displayName, selected: source == .free(reason)) { source = .free(reason) }
                }
            }
            if source == .bought {
                if let purchase = shownPurchase {
                    HStack {
                        Text(boughtLine(purchase))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Button("Change") { editingPurchase = true }
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                } else {
                    Button("Add the price") { editingPurchase = true }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var statusCard: some View {
        Card(title: "Status") {
            Segmented(
                options: [
                    (ItemStatus.planned, "Planned"),
                    (.active, activeWord),
                    (.finished, "Finished"),
                    (.shelved, "Shelved"),
                ],
                selection: $status,
                tint: Theme.ink
            )
        }
    }

    private var historyCard: some View {
        let logs = item.sortedLogs
        return Card(title: "History", trailing: historySummary(logs)) {
            if logs.isEmpty {
                Text("Nothing logged yet.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(logs) { log in
                    HStack(spacing: 8) {
                        Button { ratingTarget = log } label: {
                            HStack(spacing: 8) {
                                Text(log.backdated ? "Before you started logging" : dayLabel(log.date))
                                    .font(.subheadline)
                                Spacer()
                                if let rating = log.rating {
                                    Text(Stars.text(rating)).foregroundStyle(item.kind.color)
                                }
                                Text(rowDetail(log))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(log.backdated ? "Rate or add a note" : "Change the time, rate or add a note")
                        .accessibilityIdentifier("historyDay")
                        Button {
                            logToRemove = log
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(dayLabel(log.date))")
                    }
                    .frame(minHeight: 44)
                    if log.id != logs.last?.id {
                        Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1)
                    }
                }
            }
        }
    }

    // MARK: Helpers

    private var byline: String {
        var parts: [String] = []
        if let creator = item.creator, !creator.isEmpty { parts.append(creator) }
        if let year = item.year { parts.append(String(year)) }
        return parts.isEmpty ? item.kind.displayName : parts.joined(separator: " \u{00B7} ")
    }

    private var activeWord: String {
        switch item.kind {
        case .book, .comic: "Reading"
        case .film, .tv: "Watching"
        case .game: "Playing"
        case .music: "Listening"
        case .other: "Doing"
        case .podcast: "Listening"
        }
    }

    /// Subscriptions you can pick, plus whatever this item is linked to now.
    private var subscriptionChoices: [Service] {
        services.filter { ($0.kind == .subscription && $0.isActive) || $0.id == item.serviceID }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6).frame(minHeight: 44)
                .background {
                    let shape = Capsule()
                    if selected {
                        shape.strokeBorder(Theme.ink, lineWidth: 2)
                    } else {
                        shape.strokeBorder(Theme.line, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var shownPurchase: PurchaseDraft? {
        pendingPurchase ?? purchases.last.map { PurchaseDraft($0) }
    }

    private func boughtLine(_ purchase: PurchaseDraft) -> String {
        var line = "Bought for \(purchase.homeAmount.money())"
        if let perHour = ValueMath.lifetimeCostPerHour(homeAmount: purchase.homeAmount, lifetimeMinutes: item.totalMinutes) {
            line += " \u{00B7} \(perHour.money())/h so far"
        }
        return line
    }

    private func historySummary(_ logs: [Log]) -> String? {
        guard !logs.isEmpty else { return nil }
        let days = Set(logs.map { Calendar.current.startOfDay(for: $0.date) }).count
        let dayText = days == 1 ? "1 day" : "\(days) days"
        let minutes = item.totalMinutes
        return minutes > 0 ? "\(dayText) \u{00B7} \(minutes.hoursLabel(guessed: item.hoursMostlyGuessed))" : dayText
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// What the day held, then how long it took, with "~" for a guess.
    private func rowDetail(_ log: Log) -> String {
        let text = detail(log)
        // A timed game session already says how long.
        let timeShown = item.kind.isSessional && log.durationSource == .measured && log.kind != .finished
        guard !log.backdated, log.minutes > 0, !timeShown else { return text }
        let time = log.minutes.hoursLabel(guessed: log.durationSource == .estimated)
        return text.isEmpty ? time : "\(text) \u{00B7} \(time)"
    }

    private func detail(_ log: Log) -> String {
        LogDetail.text(
            kind: item.kind,
            logKind: log.kind,
            count: log.count,
            percent: log.percent,
            previousPercent: item.percent(before: log.date),
            page: log.page,
            previousPage: item.page(before: log.date),
            minutes: log.minutes,
            measured: log.durationSource == .measured
        ) ?? (item.kind == .film ? "watched some" : item.kind.isSessional ? item.kind.sessionWord : "")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        title = item.title
        mode = item.progressMode
        status = item.status
        lengthText = item.runtimeMinutes.map(String.init) ?? ""
        pageCountText = item.pageCount.map(String.init) ?? ""
        loadedLengthText = lengthText
        loadedPageCountText = pageCountText
        // A service or free reason kept alongside a price wins, so saving
        // again doesn't quietly drop it.
        if let id = item.serviceID {
            source = .service(id)
        } else if let reason = item.freeReason {
            source = .free(reason)
        } else if item.bought || !purchases.isEmpty {
            source = .bought
        } else {
            source = .none
        }
        loadedSource = source
    }

    private func remove(_ log: Log) {
        do {
            try library.delete(log)
            status = item.status
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks before dropping a price when the item stops being "bought".
    private func requestSave() {
        if loadedSource == .bought, source != .bought, !purchases.isEmpty {
            confirmingPurchaseRemoval = true
        } else {
            save(removingPurchases: false)
        }
    }

    private func save(removingPurchases: Bool) {
        // One save for the whole edit, so a failure leaves nothing half done.
        var library = library
        library.autosave = false
        do {
            try library.rename(item, to: title)
            // Unknown media read as film through `kind`; skip length rewrites
            // so rename, source and status can still be saved.
            // Lengths are saved only when edited, so one that arrived from
            // the catalogue while this was open isn't cleared.
            if item.hasKnownKind {
                if item.kind.isPaged, pageCountText != loadedPageCountText {
                    // Lengths first, while days are still read in the old units.
                    let pages = Int(pageCountText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
                    try library.setLengths(runtime: item.runtimeMinutes, pageCount: pages, for: item)
                }
                if item.kind.isPaged, mode != item.progressMode { try library.setProgressMode(mode, for: item) }
                if item.kind.hasLength, lengthText != loadedLengthText {
                    let runtime = Int(lengthText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
                    try library.setLengths(runtime: runtime, pageCount: item.pageCount, for: item)
                }
            }
            if source != loadedSource {
                switch source {
                case .none: try library.setPaid(.unknown, for: item)
                case .bought: try library.setPaid(.bought(), for: item)
                case let .service(id): try library.setPaid(.service(id), for: item)
                case let .free(reason): try library.setPaid(.free(reason), for: item)
                }
            }
            if source == .bought, let pendingPurchase {
                try library.savePurchase(pendingPurchase, replacing: purchases.last, for: item)
            }
            if removingPurchases {
                try library.deletePurchases(of: item)
            }
            try library.setStatus(status, for: item)
            try library.save()
            dismiss()
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }

    private var logRemovalBinding: Binding<Bool> {
        Binding(get: { logToRemove != nil }, set: { if !$0 { logToRemove = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}

enum SourceChoice: Hashable {
    case none
    case service(UUID)
    case bought
    case free(FreeReason)
}

/// A cream card with a bold label.
private struct Card<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A row of equal buttons, one picked.
struct Segmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var tint: Color = Theme.ink
    /// Text on the picked segment.
    var onTint: Color = Theme.paper

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, label in
                let selected = selection == value
                Button {
                    selection = value
                } label: {
                    Text(label)
                        .font(.subheadline.weight(selected ? .bold : .medium))
                        .foregroundStyle(selected ? onTint : Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(selected ? tint : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy(duration: 0.2), value: selection)
    }
}

struct ProgressBar: View {
    let fraction: Double
    let colour: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(colour.opacity(0.18))
                Capsule().fill(colour).frame(width: proxy.size.width * fraction.clamped(to: 0...1))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
