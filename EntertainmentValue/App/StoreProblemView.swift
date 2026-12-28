import SwiftUI

/// Shown when the library on the phone can't be opened. Nothing has been
/// deleted; starting fresh only moves the old files aside.
struct StoreProblemView: View {
    let store: LibraryStore

    @State private var confirmingFresh = false
    @State private var errorMessage: String?
    @State private var showingDetails = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your library didn't open")
                    .font(.largeTitle.weight(.heavy))
                Text("Nothing has been deleted. This can happen after an update that couldn't read the library. Try again, or start a new library and keep the old one on the phone so it can be recovered.")
                    .font(.body)
                    .foregroundStyle(Theme.muted)
                Button {
                    store.open()
                } label: {
                    Text("Try again")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.paper)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("store.retry")
                Button {
                    confirmingFresh = true
                } label: {
                    Text("Start a new library")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                DisclosureGroup("What went wrong", isExpanded: $showingDetails) {
                    Text(store.failure ?? "")
                        .font(.footnote.monospaced())
                        .foregroundStyle(Theme.muted)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.subheadline)
            }
            .padding(24)
        }
        .paperBackground()
        .confirmationDialog("Start a new library?", isPresented: $confirmingFresh, titleVisibility: .visible) {
            Button("Start a new library", role: .destructive) {
                do { try store.startFresh() } catch { errorMessage = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The old library is moved to a folder named \u{201C}Set aside\u{201D} in the app's files. It isn't deleted.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
