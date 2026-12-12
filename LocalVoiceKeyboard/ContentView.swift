import AVFAudio
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var downloader = ModelDownloader()
    @StateObject private var transcriber = AppTranscriber()
    @State private var permission = AVAudioApplication.shared.recordPermission
    @State private var draft = ""
    @State private var query = ""
    @State private var url = ""
    @State private var batteryText = "電池を確認しています。"
    @State private var memoryText = "メモリを確認しています。"
    @State private var traceText = "経過はまだありません。"
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section("キーボードを出す") {
                    TextEditor(text: $draft)
                        .frame(minHeight: 88)
                        .focused($fieldFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("dictationField")
                    TextField("検索欄", text: $query)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("searchField")
                    TextField("URL", text: $url)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("urlField")
                }
                Section("マイク") {
                    Text(permissionLabel)
                    Button("マイクの許可を求める") {
                        AVAudioApplication.requestRecordPermission { granted in
                            Task { @MainActor in
                                permission = granted ? .granted : .denied
                            }
                        }
                    }
                }
                Section("モデル") {
                    Text(ModelCatalog.source)
                    Text(downloader.status)
                    if !downloader.progress.isEmpty {
                        Text(downloader.progress)
                    }
                    Button(downloader.isRunning ? "取得中" : "モデルを取得") {
                        Task { await downloader.download() }
                    }
                    .disabled(downloader.isRunning || downloader.isReady)
                }
                Section("診断") {
                    Text(batteryText)
                        .accessibilityIdentifier("diagnosticBattery")
                    Text(memoryText)
                        .accessibilityIdentifier("diagnosticMemory")
                    Text(traceText)
                        .font(.caption2)
                        .lineLimit(6)
                        .accessibilityIdentifier("keyboardTrace")
                        .accessibilityLabel(traceText)
                }
                Section("キーボードを追加する") {
                    Text("設定を開き、一般、キーボード、キーボード、新しいキーボードを追加、の順に進みます。一覧から音声入力を選びます。")
                        .accessibilityIdentifier("keyboardSetup")
                }
                Section("フルアクセス") {
                    Text("追加したキーボードを開き、フルアクセスを許可します。許可を更新で外れたときは、もう一度オンにします。")
                        .accessibilityIdentifier("fullAccessHelp")
                }
                Section("クリック") {
                    Text("設定のサウンドと触覚で、キーボードのクリックをオンにします。オンのとき、キーを押すとクリックが鳴ります。")
                        .accessibilityIdentifier("keyboardClickHelp")
                }
                Section("プライバシー") {
                    Text("音声は端末の中だけで文字にします。認識の通信も API キーも使いません。モデルの取得だけが通信です。このアプリを一度開くと、ほかのアプリのキーボードからでも文字にできます。")
                        .accessibilityIdentifier("privacyNotice")
                }
            }
            .navigationTitle("音声入力")
            .task {
                permission = AVAudioApplication.shared.recordPermission
                UIDevice.current.isBatteryMonitoringEnabled = true
                batteryText = batteryLabel()
                memoryText = "このアプリのメモリは \(appMemoryMegabytes()) MB です。"
                await downloader.prepare()
            }
            .task {
                transcriber.keepAlive()
                while !Task.isCancelled {
                    let latest = KeyboardTrace.text()
                    if !latest.isEmpty {
                        traceText = latest
                    }
                    await transcriber.poll()
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
    }

    private var permissionLabel: String {
        switch permission {
        case .granted:
            return "マイクは許可されています。"
        case .denied:
            return "マイクは拒否されています。設定のプライバシーから変えられます。"
        case .undetermined:
            return "マイクの許可はまだです。"
        @unknown default:
            return "マイクの許可状態は不明です。"
        }
    }

    private func batteryLabel() -> String {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return "電池の残量は取れません。" }
        let percent = Int((level * 100).rounded())
        let state: String
        switch UIDevice.current.batteryState {
        case .charging:
            state = "充電中"
        case .full:
            state = "充電完了"
        case .unplugged:
            state = "放電中"
        default:
            state = "状態不明"
        }
        return "電池は \(percent)%、\(state)です。"
    }
}

#Preview {
    ContentView()
}
