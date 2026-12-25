import SwiftUI

enum AppTab: Hashable {
    case log
    case value
    case library
}

struct RootView: View {
    @State private var tab = AppTab.log
    @State private var showingAdd = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Log", systemImage: "calendar", value: AppTab.log) {
                NavigationStack {
                    LogView { showingAdd = true }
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
            AddView { tab = .log }
        }
    }
}
