import SwiftUI

@main
struct FanyimiaoApp: App {
    @StateObject private var viewModel = TranslatorViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
        }
    }
}
