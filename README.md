# Local Voice Keyboard

A Japanese kana keyboard for iPhone with fully on-device dictation.
Tap the mic on the keyboard, speak, and the text lands in whatever app you are typing in.
No audio or text ever leaves the phone.

## Features

- **On-device speech recognition**: Cohere Transcribe 2.0 Nano, run with Core ML through [FluidAudio](https://github.com/FluidInference/FluidAudio).
  Japanese, English, or automatic language detection.
- **Works from the keyboard alone**: recognition runs in an Audio Unit extension that the keyboard hosts, so the containing app does not need to be open.
- **Live preview**: partial results appear in the candidate bar while you speak, and recording can stop by itself when you stop talking.
- **Clean-up**: optional filler-word removal and a replacement dictionary.
- **A native-feeling flick keyboard**: modelled on the system kana keyboard, with a Liquid Glass flick guide.
- **Dashboard**: time saved against typing, characters, streaks with a month calendar, speaking pace, and wait times.
  Totals are kept separately from history, so deleting history leaves the stats unchanged.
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
2. Set your own development team and change the bundle identifiers and the App Group (`group.…`) in all three targets and in `Config/*.entitlements`.
3. Build and run the `LocalVoiceKeyboard` scheme on a device.
4. In the app, follow **Settings › Getting started**:
   - add the keyboard and turn on Full Access,
   - allow the microphone,
   - download the model.
5. Switch to the keyboard in any text field and tap the mic.

The first dictation after an install or update waits about 20 seconds while Core ML compiles the model.
Later ones start right away.

## Models

| Variant | Size | Notes |
|---|---|---|
| Nano standard (INT8) | ~505 MB | Default. Fast and light on memory. |
| Nano high accuracy (FP16) | ~885 MB | Unquantized encoder. Slightly more accurate, with more memory use and a longer load. |

The models are downloaded from [FluidInference/cohere-transcribe-2.0-nano-coreml](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) on Hugging Face and checked against their SHA-256 hashes.
See the model card for the model's license and terms.

## Privacy

- Audio is recognized on the device and deleted once its text is delivered.
- History, stats, and logs stay in the app's own and App Group containers on the device.
- Network access is used only to download the model.

## Super thanks

This app stands on the shoulders of the dictation apps that showed how good voice input can be.
It borrows heavily from their ideas, and it would not exist without them.

- **[VoiceInk](https://github.com/Beingpax/VoiceInk)**: the open-source dictation app for Mac.
  Its local-first approach, the "time saved" idea on the dashboard, and its transcript clean-up were the model for much of this app.
  Thank you for building it in the open.
- **[Superwhisper](https://superwhisper.com)**: for setting the bar on what fast, delightful voice typing feels like, and for inspiring the keyboard-first experience here.
- **[FluidAudio](https://github.com/FluidInference/FluidAudio)** by FluidInference: the Core ML speech toolkit that makes running the model on an iPhone practical, and the converted models it is published with.
- **[Cohere](https://cohere.com)**: for the Transcribe model.

Local Voice Keyboard is an independent personal project.
It is not affiliated with or endorsed by any of the projects above.

## Development notes

Design decisions and device test results are recorded in Japanese in [`DECISIONS.md`](DECISIONS.md).
