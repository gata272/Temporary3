import SwiftUI

@main
struct ListeningArchaeologyApp: App {
    @StateObject private var store = ListeningStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Theme.accent)
        }
    }
}
