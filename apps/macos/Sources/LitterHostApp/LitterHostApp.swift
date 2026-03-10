import SwiftUI

@main
struct LitterHostApp: App {
    @StateObject private var runtime = HostRuntimeController()

    var body: some Scene {
        MenuBarExtra("Litter Host", systemImage: runtime.isHostingEnabled ? "network" : "network.slash") {
            MenuBarContentView(runtime: runtime)
        }

        Settings {
            SettingsView(runtime: runtime)
        }
    }
}
