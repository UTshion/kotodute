# kotodute

A Japanese kana keyboard for iPhone with fully on-device dictation.
Tap the mic on the keyboard, speak, and the text lands in whatever app you are typing in.
No audio or text ever leaves the phone.

> **日本語：** kotodute は、端末内だけで音声入力ができる iPhone 向けのかなキーボードです。
> キーボードのマイクを押して話すと、入力中のアプリに文字が入ります。
> 音声も文字も端末の外には送られません。
> 音声認識には Cohere Transcribe 2.0 Nano、かな漢字変換には azooKey の変換エンジンを使っています。

## Features

- **On-device speech recognition**: Cohere Transcribe 2.0 Nano, run with Core ML through [FluidAudio](https://github.com/FluidInference/FluidAudio).
  Japanese, English, or automatic language detection.
- **Works from the keyboard alone**: recognition runs in an Audio Unit extension that the keyboard hosts, so the containing app does not need to be open.
- **Live preview**: partial results appear in the candidate bar while you speak, and recording can stop by itself when you stop talking.
- **Clean-up**: optional filler-word removal and a replacement dictionary.
- **Kana-kanji conversion**: [AzooKeyKanaKanjiConverter](https://github.com/azooKey/AzooKeyKanaKanjiConverter) with its default dictionary, plus the Zenzai neural model ([zenz-v3.2-small](https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf)) on devices with 4 GB of memory or more.
  The conversion model is downloaded by the app (about 74 MB); until then, and on smaller devices, conversion uses the dictionary alone.
- **A native-feeling flick keyboard**: modelled on the system kana keyboard, with a Liquid Glass flick guide.
- **Dashboard**: time saved against typing, characters, streaks with a month calendar, speaking pace, and wait times.
  Totals are kept separately from history, so deleting history leaves the stats unchanged.
- **Japanese and English**: the app and the keyboard follow the language of the iPhone, or the one you choose for kotodute in Settings.
- **History and diagnostics**: searchable history kept on the device only, a system log, and a storage monitor.

## How it works

```
Keyboard extension ──hosts──▶ Transcription AU extension (out of process)
  │  records audio with an invisible WKWebView (getUserMedia)
  │  streams samples to the App Group container
  │                                   │ follows the file, recognizes it, post-processes it
  ◀──── partial / final text (App Group files + Darwin notifications)
                                      │
                                      └─▶ History inbox ─▶ App (history, dashboard, model downloads)
```

- The keyboard extension cannot open the microphone itself, so audio is captured through WebKit, which opens it in its own process.
- Keyboard extensions also have a tight memory limit, so the model runs in an Audio Unit extension.
  The keyboard starts it with `AVAudioUnit.instantiate(options: .loadOutOfProcess)` and talks to it over an `AUMessageChannel` (`status`, `load`, `begin`, `finish`, `cancel`).
- The app downloads and verifies the model and shows history and stats.
  Recognition never depends on it running.

| Target | Role |
|---|---|
| `LocalVoiceKeyboard` | Containing app: setup, model download, dashboard, history, settings, logs |
| `Keyboard` | Custom keyboard extension: flick keyboard, candidate bar, recording |
| `TranscriptionAU` | Audio Unit extension: loads the model and transcribes |
| `LocalVoiceKeyboardUITests` | UI tests |
| `Shared/` | Code shared by the targets (App Group channel, settings, logging, AU contract) |

## Requirements

- iPhone running iOS 26 or later
- Xcode 26 or later
- About 0.5 GB of free storage for the standard model (about 0.9 GB for the FP16 one)

## Getting started

1. Open `LocalVoiceKeyboard.xcodeproj`.
2. Set your own development team (the project's `DEVELOPMENT_TEAM` is the author's) and change the bundle identifiers and the App Group (`group.…`) in all three targets and in `Config/*.entitlements`.
3. Build and run the `LocalVoiceKeyboard` scheme on a device.
4. In the app, follow **Settings › Getting started**:
   - add the keyboard and turn on Full Access,
   - allow the microphone,
   - download the model.
5. Switch to the keyboard in any text field and tap the mic.

The first dictation after an install or update waits about 20 seconds while Core ML compiles the model.
Later ones start right away.

### Language of the app

The app, the keyboard, messages and the system log are in Japanese or English.
iOS decides from the order of languages in **Settings › General › Language & Region**; a phone that lists neither gets English.
To choose one for kotodute alone, use **Settings › Apps › kotodute › Language**, then open kotodute once so the keyboard gets the choice.
The language you dictate in is a separate setting, inside the app.

> **日本語：** 画面の言語は iPhone の言語設定に合わせて、日本語か英語になります。
> kotodute だけ変えたいときは「設定 › アプリ › kotodute › 言語」で選び、kotodute を一度開いてください（キーボードにも反映されます）。

### Sideloading with AltStore

`scripts/build-ipa.sh` builds `build/ipa/kotodute.ipa` for sideloading with AltStore Classic.
AltStore re-signs the app with the installing person's Apple ID.

### Tests

The `KotoduteTests` target holds unit tests written with Swift Testing for the parts that need no device: transcript clean-up, the typing-time estimate, the kana tables, end-of-speech detection, the dashboard totals, and the model catalog.
Run them with ⌘U in Xcode, or from the command line on a simulator:

```sh
xcodebuild test -project LocalVoiceKeyboard.xcodeproj -scheme LocalVoiceKeyboard \
    -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:KotoduteTests
```

Texts are written in Japanese in the code, as `Text("…")` or `L("…")`, with the English in `Shared/Localizable.xcstrings`.
`python3 scripts/check-localization.py` lists texts that lack their English.

GitHub Actions builds the app unsigned and runs these tests on every pull request.
A weekly job reports how far the pinned Swift packages are behind upstream.

## Models

| Variant | Size | Notes |
|---|---|---|
| Nano standard (INT8) | ~505 MB | Default. Fast and light on memory. |
| Nano high accuracy (FP16) | ~885 MB | Unquantized encoder. Slightly more accurate, with more memory use and a longer load. |

The models are downloaded from [FluidInference/cohere-transcribe-2.0-nano-coreml](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) on Hugging Face and checked against their SHA-256 hashes.
The model is released by Cohere under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0); see the model card for details.

The kana-kanji conversion model, [zenz-v3.2-small](https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf) by Miwa-Keita (Q5_K_M, about 74 MB), is downloaded from Hugging Face the same way.
It is licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) and used unmodified.

## Privacy

- Audio is recognized on the device and deleted once its text is delivered.
- History, stats, and logs stay in the app's own and App Group containers on the device.
- Network access is used only to download the models.

## Super thanks

This app stands on the shoulders of the dictation apps that showed how good voice input can be.
It borrows heavily from their ideas, and it would not exist without them.

- **[VoiceInk](https://github.com/Beingpax/VoiceInk)**: the open-source dictation app for Mac.
  Its local-first approach, the "time saved" idea on the dashboard, and its transcript clean-up were the model for much of this app.
  Thank you for building it in the open.
- **[Superwhisper](https://superwhisper.com)**: for setting the bar on what fast, delightful voice typing feels like, and for inspiring the keyboard-first experience here.
- **[FluidAudio](https://github.com/FluidInference/FluidAudio)** by FluidInference: the Core ML speech toolkit that makes running the model on an iPhone practical, and the converted models it is published with.
- **[Cohere](https://cohere.com)**: for the Transcribe model.
- **[azooKey](https://github.com/azooKey/azooKey)** by Miwa / Ensan and contributors: the kana-kanji converter, its dictionary, and the Zenzai conversion models that power typing in the keyboard.

kotodute is an independent personal project.
It is not affiliated with or endorsed by any of the projects above.

## Licenses

kotodute is released under the [MIT License](LICENSE).
The models it downloads are not part of the repository and keep their own licenses (see [Models](#models)).

The app bundles open-source software under the MIT, Apache 2.0, and BSD licenses, and data under CC BY-SA 4.0.
Their notices are in [`LocalVoiceKeyboard/Licenses/THIRD_PARTY_NOTICES.md`](LocalVoiceKeyboard/Licenses/THIRD_PARTY_NOTICES.md), which the app also shows under **設定 › ライセンス**.

FluidAudio ships English text-to-speech pronunciation data generated from GPL-3.0 and CC BY-SA sources.
This app uses only FluidAudio's speech recognition, so a build phase removes that data from the app and the Audio Unit extension.
