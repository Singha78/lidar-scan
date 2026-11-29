import SwiftUI

@main
struct LiDARScanApp: App {
    @StateObject private var store = ScanStore()
    @StateObject private var server = WebServer()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(server)
        }
    }
}
