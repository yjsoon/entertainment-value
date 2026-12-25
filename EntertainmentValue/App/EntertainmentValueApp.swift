import SwiftData
import SwiftUI

@main
struct EntertainmentValueApp: App {
    @State private var services = AppServices.live()
    @State private var store = LibraryStore.forApp()

    init() {
        #if DEBUG
        if DemoData.isRequested, let container = store.container { DemoData.seed(into: container.mainContext) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let container = store.container {
                    RootView()
                        .modelContainer(container)
                } else {
                    StoreProblemView(store: store)
                }
            }
            .environment(services)
            .tint(Theme.ink)
            .fontDesign(.rounded)
        }
    }
}
