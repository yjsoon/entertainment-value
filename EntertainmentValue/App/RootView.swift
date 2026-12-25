import SwiftUI

enum AppTab: Hashable {
    case log
    case value
    case library
}

struct RootView: View {
    @State private var tab = AppTab.log
    @State private var showingAdd = false
    @State private var addedCount = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("Log", systemImage: "calendar", value: AppTab.log) {
                NavigationStack {
                    LogView(onAdd: { showingAdd = true }, addedCount: addedCount)
                }
            }
            Tab("Value", systemImage: "chart.line.uptrend.xyaxis", value: AppTab.value) {
                NavigationStack {
                    ValueView()
                }
            }
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                NavigationStack {
                    LibraryView { showingAdd = true }
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddView {
                addedCount += 1
                tab = .log
            }
        }
    }
}
