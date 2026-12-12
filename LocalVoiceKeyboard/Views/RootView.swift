import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            Tab("ダッシュボード", systemImage: "square.grid.2x2.fill") {
                DashboardView()
            }
            Tab("履歴", systemImage: "clock.fill") {
                HistoryView()
            }
            Tab("設定", systemImage: "gearshape.fill") {
                SettingsView()
            }
        }
        .tint(Palette.accent)
    }
}
