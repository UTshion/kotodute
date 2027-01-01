import SwiftUI

/// Recognition, model, text, recording and keyboard settings, plus setup help and the log.
struct SettingsView: View {
    @Environment(DictationService.self) private var service

    @AppStorage(DictationSettings.Key.language, store: AppGroup.defaults) private var language = DictationLanguage.japanese
    @AppStorage(DictationSettings.Key.cleanTranscript, store: AppGroup.defaults) private var cleanTranscript = true
    @AppStorage(DictationSettings.Key.extraFillerRemoval, store: AppGroup.defaults) private var extraFillerRemoval = true
    @AppStorage(DictationSettings.Key.keepTrailingPeriod, store: AppGroup.defaults) private var keepTrailingPeriod = true
    @AppStorage(DictationSettings.Key.autoStop, store: AppGroup.defaults) private var autoStop = true
    @AppStorage(DictationSettings.Key.autoStopSilence, store: AppGroup.defaults) private var autoStopSilence = 2.0
    @AppStorage(DictationSettings.Key.livePreview, store: AppGroup.defaults) private var livePreview = true
    @AppStorage(DictationSettings.Key.flickOnly, store: AppGroup.defaults) private var flickOnly = false
    @AppStorage(DictationSettings.Key.markedText, store: AppGroup.defaults) private var markedText = true
    @AppStorage(DictationSettings.Key.keyHaptics, store: AppGroup.defaults) private var keyHaptics = true
    @AppStorage(DictationSettings.Key.keySounds, store: AppGroup.defaults) private var keySounds = true

    var body: some View {
        NavigationStack {
            Form {
                recognitionSection
                modelSection
                textSection
                recordingSection
                keyboardSection
                setupSection
                supportSection
            }
            .navigationTitle("設定")
        }
    }

    // MARK: Recognition (F5)

    private var recognitionSection: some View {
        Section {
            Picker("言語", selection: $language) {
                ForEach(DictationLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("languagePicker")
        } header: {
            InfoHeader(title: L("認識する言語"), info: L("自動判定は 14 言語から話した言語を選びます。4 秒以上話すと安定します。録音中のキーボードでも言語ボタンで切り替えられます。"))
        }
    }

    // MARK: Model (F6)

    private var modelSection: some View {
        Section {
            ForEach(ModelVariant.allCases) { variant in
                ModelRow(variant: variant)
            }
            if service.isFetchingConversionModel {
                ProgressView("かな漢字変換のモデルを取得しています…").font(.caption)
            }
        } header: {
            InfoHeader(title: L("音声モデル"), info: L("Cohere Transcribe 2.0 Nano（\(String(ModelCatalog.revision.prefix(8)))）。取得したファイルはすべて SHA-256 で照合します。2 つの版はデコーダを共有するので、もう一方を取るときはエンコーダだけを取得します。"))
        }
    }

    // MARK: Text (F4)

    private var textSection: some View {
        Section {
            Toggle("言いよどみを省く（モデル）", isOn: $cleanTranscript)
            Toggle("残ったフィラーも取り除く", isOn: $extraFillerRemoval)
            Toggle("文末の「。」を残す", isOn: $keepTrailingPeriod)
            NavigationLink {
                ReplacementDictionaryView()
            } label: {
                LabeledContent("置換辞書", value: L("\(DictationSettings.replacements.filter(\.isEnabled).count) 件"))
            }
        } header: {
            InfoHeader(title: L("文章の整え方"), info: L("モデルの clean モードが「えー」「あの」や言い直しを省きます。そのうえで、文頭や読点の前後に単独で残ったフィラーだけを取り除きます。「あの人」のような普通の言葉は残します。"))
        }
    }

    // MARK: Recording (F1 / F7)

    private var recordingSection: some View {
        Section {
            Toggle("話し終えたら自動で止める", isOn: $autoStop)
            if autoStop {
                VStack(alignment: .leading) {
                    LabeledContent("止めるまでの無音", value: L("\(decimal(autoStopSilence, 1)) 秒"))
                    Slider(value: $autoStopSilence, in: 1.0...4.0, step: 0.5)
                }
            }
            Toggle("話しながら途中結果を表示", isOn: $livePreview)
        } header: {
            InfoHeader(title: L("録音"), info: L("途中結果は録音中も認識を走らせるため、電池を少し多く使います。最終の文章は止めたあとに全体から作り直します。"))
        }
    }

    // MARK: Keyboard

    private var keyboardSection: some View {
        Section {
            Toggle("フリックのみ", isOn: $flickOnly)
            Toggle("入力中の文字に下線を表示", isOn: $markedText)
            Toggle("キーを押したときの触覚", isOn: $keyHaptics)
            Toggle("キーを押したときの音", isOn: $keySounds)
        } header: {
            InfoHeader(title: L("キーボード"), info: L("フリックのみをオンにすると、同じキーを続けて押しても文字が切り替わらず、同じ文字が続けて入ります。下線は純正と同じく「確定」で消えます。下線を嫌うアプリではオフにしてください。キーの音は純正キーボードと同じ音で、消音モード中は鳴りません。触覚と音にはフルアクセスが必要です。"))
        }
    }

    // MARK: Setup

    private var setupSection: some View {
        Section {
            SetupStep(number: 1, title: L("キーボードを追加"),
                      detail: L("一般 → キーボード → 新しいキーボードを追加"))
                .accessibilityIdentifier("keyboardSetup")
            SetupStep(number: 2, title: L("フルアクセスを許可"),
                      detail: L("一般 → キーボード → 音声入力"))
                .accessibilityIdentifier("fullAccessHelp")
            SetupStep(number: 3, title: L("キーのクリック音（任意）"),
                      detail: L("サウンドと触覚 → キーボードのフィードバック"))
                .accessibilityIdentifier("keyboardClickHelp")
            SetupStep(number: 4, title: L("表示する言語（任意）"),
                      detail: L("アプリ → kotodute → 言語"))
                .accessibilityIdentifier("languageHelp")
            Button("設定アプリを開く", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } header: {
            InfoHeader(title: L("はじめに"), info: L("フルアクセスはマイクと、キーボードの中での音声認識に使います。iOS のアップデートで外れたら、もう一度オンにしてください。音声はキーボードの中で文字にするので、アプリを開いておく必要はありません。"))
        }
    }

    // MARK: Support

    private var supportSection: some View {
        Section {
            NavigationLink {
                LogView()
            } label: {
                Label("システムログ", systemImage: "list.bullet.rectangle")
            }
            NavigationLink {
                StorageView()
            } label: {
                Label("ストレージ", systemImage: "internaldrive")
            }
            NavigationLink {
                LicensesView()
            } label: {
                Label("ライセンス", systemImage: "doc.text")
            }
            Label("すべて端末内で処理", systemImage: "lock.shield")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("privacyNotice")
        } header: {
            InfoHeader(title: L("サポートとプライバシー"), info: L("音声は端末の中だけで文字にします。認識に通信も API キーも使いません。通信はモデルの取得だけです。録音は認識が終わると消え、文章の履歴はこの端末にだけ残ります。"))
        }
    }
}

/// The notices for the bundled third-party software and the downloaded models.
private struct LicensesView: View {
    private let text: String = {
        guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    var body: some View {
        ScrollView {
            Text(text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("ライセンス")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SetupStep: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Palette.accent, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Download, select and delete one model variant.
private struct ModelRow: View {
    @Environment(DictationService.self) private var service
    let variant: ModelVariant
    @State private var confirmDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = service.models.state(variant)
        let selected = service.currentModel == variant
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(variant.title).font(.subheadline.weight(.semibold))
                        if selected {
                            Text("使用中")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Palette.accent.opacity(0.15), in: .capsule)
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    Text(variant.summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            switch state {
            case .downloading(let fraction, let file):
                ProgressView(value: fraction) {
                    HStack(spacing: 6) {
                        // Keeps moving while a finished file is hashed and the bar stands still.
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(Palette.accent)
                            .symbolEffect(.pulse, isActive: !reduceMotion)
                            .accessibilityHidden(true)
                        Text("取得中 \(percent(fraction))").monospacedDigit()
                    }
                    .font(.caption)
                } currentValueLabel: {
                    Text(file).font(.caption2).lineLimit(1).truncationMode(.middle)
                }
                .animation(reduceMotion ? nil : .linear(duration: 0.3), value: fraction)
            case .checking:
                ProgressView("照合しています…").font(.caption)
            case .ready:
                HStack {
                    Label("照合済み \(ByteCountFormatter.string(fromByteCount: service.models.diskUsage[variant] ?? 0, countStyle: .file))",
                          systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Spacer()
                    if !selected {
                        Button("使う") { service.select(variant) }
                            .buttonStyle(.glassProminent)
                        Button("削除", role: .destructive) { confirmDelete = true }
                            .buttonStyle(.glass)
                    }
                }
            case .missing, .failed:
                HStack {
                    if case .failed(let message) = state {
                        Text(message).font(.caption).foregroundStyle(.red)
                    } else {
                        Text("未取得（約 \(ByteCountFormatter.string(fromByteCount: ModelCatalog.totalBytes(for: variant), countStyle: .file))）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state == .missing ? L("取得") : L("再試行")) {
                        Task { await service.models.download(variant) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(service.models.isDownloading)
                    .accessibilityIdentifier("download-\(variant.rawValue)")
                }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("\(variant.title) を削除しますか？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                service.models.delete(variant)
            }
        }
    }
}

/// User replacements applied after recognition (F4).
struct ReplacementDictionaryView: View {
    @State private var rules = DictationSettings.replacements
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        List {
            Section {
                TextField("認識された言葉（例: ふるーいど）", text: $from)
                TextField("置き換える言葉（例: Fluid）", text: $to)
                Button("追加", systemImage: "plus.circle.fill") {
                    rules.append(ReplacementRule(from: from, to: to))
                    from = ""
                    to = ""
                }
                .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                InfoHeader(title: L("新しい置換"), info: L("認識結果の中の言葉を置き換えます。固有名詞や、よく間違える言葉に使います。英字は大文字と小文字を区別しません。"))
            }
            Section("登録済み") {
                if rules.isEmpty {
                    Text("まだありません。").foregroundStyle(.secondary)
                }
                ForEach($rules) { $rule in
                    Toggle(isOn: $rule.isEnabled) {
                        HStack {
                            Text(rule.from)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                            Text(rule.to.isEmpty ? L("（削除）") : rule.to)
                        }
                    }
                }
                .onDelete { rules.remove(atOffsets: $0) }
            }
        }
        .navigationTitle("置換辞書")
        .onChange(of: rules) { _, newValue in
            DictationSettings.replacements = newValue
        }
    }
}

/// Where the app's disk space goes, with a way to clear caches.
struct StorageView: View {
    @State private var items: [StorageAudit.Item] = []
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    LabeledContent(item.title, value: ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                }
                LabeledContent("合計", value: ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                    .fontWeight(.semibold)
            } header: {
                InfoHeader(title: L("使用量"), info: L("Core ML のキャッシュはモデルを一度コンパイルした結果で、次の起動を 20 秒から 0.2 秒に縮めます。使用中のものは消さず、古いものだけを 600 MB を超えたときに消します。消去しても使用中のキャッシュは残るので、読み込みは遅くなりません。"))
            }
            Section {
                Button("古いキャッシュと一時ファイルを消去", systemImage: "trash", role: .destructive) {
                    Task { await clear() }
                }
                .disabled(isWorking)
                if isWorking {
                    ProgressView("消去しています…").font(.caption)
                } else if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("ストレージ")
        .overlay {
            if items.isEmpty { ProgressView("使用量を調べています…").font(.caption) }
        }
        .task { await reload() }
    }

    private func reload() async {
        items = await Task.detached { StorageAudit.measure() }.value
    }

    private func clear() async {
        isWorking = true
        let freed = await Task.detached { StorageAudit.trim(temporaryAge: 0, pruneAlways: true) }.value
        SystemLog.notice("storage", L("手動で \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) を解放しました"))
        message = L("\(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) を解放しました。")
        await reload()
        isWorking = false
    }
}
