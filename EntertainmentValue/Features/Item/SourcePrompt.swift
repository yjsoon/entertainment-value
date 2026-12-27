import SwiftData
import SwiftUI

/// Asks where something is watched, read, played or listened to, so its
/// hours count against the right thing. Shown after the first day logged on
/// something nobody has said, and from the "linked to nothing" line on
/// Value. "Not sure" leaves it as it is.
struct SourcePrompt: View {
    let item: Item
    /// From Value: that month's unlinked days take the answer too.
    var month: MonthKey?
    /// From the Log: the day just logged, which may be an earlier one.
    var day: Date?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Service.name) private var services: [Service]
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Where are you \(verb) \(item.title)?")
                        .font(.title2.weight(.heavy))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("So its hours count against the right thing. You can change it later on its edit screen.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    ForEach(subscriptions) { service in
                        row(service.name, note: service.id == guessedID ? "Last used" : nil, id: "source.\(service.name)") {
                            choose(.service(service.id))
                        }
                    }
                    row("Bought it", id: "source.bought") { choose(.bought()) }
                    ForEach(FreeReason.allCases, id: \.self) { reason in
                        row(reason.displayName, id: "source.\(reason.rawValue)") { choose(.free(reason)) }
                    }
                }
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Button("Not sure") { dismiss() }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("sourceNotSure")
            }
            .padding(20)
        }
        .paperBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var verb: String {
        switch item.kind {
        case .film, .tv: "watching"
        case .book, .comic: "reading"
        case .game: "playing"
        case .music: "listening to"
        case .other: "spending time on"
        case .podcast: "listening to"
        }
    }

    /// The service the app guessed for that day, or for the item.
    private var guessedID: UUID? {
        if let day, case let .service(id, true)? = item.log(on: day)?.paid { return id }
        if case let .service(id, true) = item.paid { return id }
        return nil
    }

    /// The stretch of time the answer is about.
    private var window: DateInterval? {
        if let month { return month.interval() }
        guard let day, !Calendar.current.isDateInToday(day) else { return nil }
        let start = Calendar.current.startOfDay(for: day)
        return DateInterval(start: start, end: Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start)
    }

    /// Subscriptions running now, or in the month being sorted out, the
    /// guess first.
    private var subscriptions: [Service] {
        let running = services.filter { service in
            guard service.kind == .subscription else { return service.id == guessedID }
            guard let window else { return service.isActive || service.id == guessedID }
            return service.startedAt < window.end && (service.cancelledAt.map { $0 > window.start } ?? true)
        }
        return running.filter { $0.id == guessedID } + running.filter { $0.id != guessedID }
    }

    private func row(_ title: String, note: String? = nil, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.callout.weight(.semibold))
                Spacer()
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func choose(_ paid: Payment) {
        do {
            try Library(context: context).setPaid(paid, for: item, filling: month?.interval())
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
