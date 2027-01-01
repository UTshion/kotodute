import SwiftData
import SwiftUI

@main
struct LocalVoiceKeyboardApp: App {
    @State private var service = DictationService()
    private let container: ModelContainer

    init() {
        SystemLog.source = .app
        AppLanguage.shareChoice()
        do {
            container = try ModelContainer(for: TranscriptRecord.self, UsageDay.self)
        } catch {
            SystemLog.fault("history", L("履歴データベースを開けません: \(SystemLog.describe(error))"))
            container = try! ModelContainer(
                for: TranscriptRecord.self, UsageDay.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(service)
                .task { service.start(container: container) }
                .onOpenURL { url in
                    SystemLog.info("app", L("キーボードから開かれました（\(url.host() ?? "")）"))
                    if url.host() == AppGroup.downloadModelURL.host() {
                        service.requestModelDownload()
                    }
                }
        }
        .modelContainer(container)
    }
}
