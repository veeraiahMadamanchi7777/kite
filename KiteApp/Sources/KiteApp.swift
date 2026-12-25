import SwiftUI

@main struct KiteApp: App {
    @State private var model = AppModel.shared
    var body: some Scene {
        WindowGroup { HomeView().environment(model) }
    }
}
