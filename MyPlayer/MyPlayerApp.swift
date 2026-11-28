import SwiftUI

@main
struct MyPlayerApp: App {
    @StateObject private var store = SettingsStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: SettingsStore

    var body: some View {
        TabView {
            BrowserView(server: nil)
                .tabItem { Label("资源库", systemImage: "square.stack") }

            ServerListView()
                .tabItem { Label("服务器", systemImage: "server.rack") }

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}
