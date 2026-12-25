<div align="center">

<img src="docs/icon.png" width="112" alt="SmartWispr icon">

# SmartWispr

**Voice dictation that lives in your Mac's notch.**

Hold <kbd>⌥ Space</kbd>, talk, let go: your words land in whatever app you're typing in.
Recognition runs entirely on your Mac.

[![CI](https://github.com/harmless-bot/smartwispr-notch/actions/workflows/ci.yml/badge.svg)](https://github.com/harmless-bot/smartwispr-notch/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-7c4dff)
![Swift](https://img.shields.io/badge/Swift-5.10-f05138)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

<img src="docs/demo.gif" width="820" alt="SmartWispr: the idle notch expands on hover, listens with a live waveform and transcript, polishes the text, then pastes it into a message">

</div>

## Why SmartWispr

- **It's always there, never in the way.** A tiny resting notch sits beside the camera. Point at it to see today's word count; click it to start talking.
- **You see what it hears.** Words stream into the notch as you speak. The last few stay dimmed until the recognizer is sure of them.
- **Private by design.** Apple's on-device speech engine does the work. There are no accounts, servers, or analytics, and audio never leaves your Mac.
- **Native and light.** Pure Swift and SwiftUI, no Electron and no dependencies. The idle notch doesn't animate, so it costs next to nothing while you aren't dictating.

<div align="center">
<img src="docs/notch-closeup.gif" width="800" alt="Close-up of the notch while dictating: glowing microphone, gradient waveform, and a turning rim of light">
</div>

## Features

| | |
| --- | --- |
| 🎙️ **Hold to talk** | Hold <kbd>⌥ Space</kbd> anywhere, release to paste. |
| 🙌 **Hands-free** | Double-tap <kbd>fn</kbd> (or click the notch) to start; double-tap again or click **Done** to finish. <kbd>Esc</kbd> cancels. |
| 🤫 **Auto-stop on silence** | Hands-free dictation finishes on its own after 2, 4 or 8 seconds of quiet. |
| 📖 **Custom words** | Teach it names it gets wrong (“smart whisper” → *SmartWispr*) or shortcuts (“my email” → *you@example.com*). |
| 🗣️ **Voice commands** | “comma”, “period”, “question mark”, “new line”, “new paragraph”, “scratch that” (drops the sentence), “send it” (pastes, then presses Return). |
| ✨ **Cleanup** | *Light* removes “um”, “uh” and “you know” and fixes spacing and capitals. *Smart* also ends sentences with a period. |
| 📊 **Stats** | Words today, speaking speed (wpm) and your daily streak, in the menu bar. |
| 🔁 **Paste last dictation** | Missed the field? Paste it again from the menu, or click any recent dictation to copy it. |
| 🔔 **Sound cues** | Soft system sounds when listening starts and when text lands. |
| 🚀 **Open at login** | One switch in Settings. |
| 🌍 **Languages** | English (US, UK, India), Hindi, Spanish, French, German, Japanese. |

### Every state, at a glance

<img src="docs/states.png" alt="Notch states: idle, hover, hands-free listening, polishing, pasted, copied and error">

Each change between states is a spring animation. The listening notch glows and its rim of light brightens with your voice. Polishing sweeps a shimmer across the words. **Pasted** pops in a check and draws it, with a band of light across the notch. Errors give the notch a small shake.

## Install

### Download

Grab the latest `SmartWispr-x.y.z.dmg` from [Releases](https://github.com/harmless-bot/smartwispr-notch/releases), open it, and drag **SmartWispr** into **Applications**.

> The build isn't notarized yet. The first time, right-click SmartWispr in Applications and choose **Open**, then confirm.

### Build from source

Needs macOS 14+ and Xcode 15+ (or the Command Line Tools).

```sh
git clone https://github.com/harmless-bot/smartwispr-notch.git
cd smartwispr-notch
make install   # release build, copied to /Applications and launched
```

Other targets: `make run` (debug build), `make test`, `make dmg`.

## Permissions

On first launch SmartWispr asks for what it needs, and Settings shows anything still missing:

| Permission | Why |
| --- | --- |
| Microphone | To hear you while you dictate. |
| Speech Recognition | To turn speech into text on this Mac. |
| Accessibility | To notice <kbd>⌥ Space</kbd> and <kbd>fn</kbd>, and to paste into the focused app. |

If SmartWispr isn't in the Accessibility list, click **+** under the list, choose SmartWispr from Applications, and turn it on. Without Accessibility, text is copied instead and the notch says **Copied**.

## Settings

Open them from the menu bar icon → **Settings…** (<kbd>⌘ ,</kbd>).

- **Dictation:** paste or copy only, cleanup level, voice commands, sound cues, silence auto-stop, language
- **Notch:** keep the idle notch visible (turn it off to show the notch only while dictating), live waveform
- **Custom words:** heard → typed pairs
- **History:** keep it on this Mac or not, and clear it. It's stored in `~/Library/Application Support/SmartWispr/history.json`, newest 200 only.
- **General:** open at login

## How it works

```
⌥ Space / 2× fn ──▶ GlobalHotkeyMonitor (CGEvent tap)
                         │
                         ▼
                  DictationEngine ── AVAudioEngine tap ──▶ levels ──▶ notch waveform & glow
                         │
                         └──▶ SFSpeechRecognizer (on device) ──▶ live words ──▶ notch transcript
                                   │ on stop
                                   ▼
                  TranscriptProcessor: voice commands → cleanup → custom words
                                   │
                                   ▼
                  Paste (pasteboard + ⌘V) ──▶ your app        HistoryStore ──▶ menu stats
```

| Target | What's in it |
| --- | --- |
| `SmartWisprCore` | Text processing, custom words, settings, history and stats. Pure Foundation, fully unit-tested. |
| `SmartWisprApp` | Notch panel and animations, speech engine, global shortcuts, menu bar, Settings. |

### Design checks without a microphone

```sh
swift build
.build/debug/SmartWispr --snapshot out.png --state idle|idle-hover|listening|handsfree|transcribing|pasted|copied|error
.build/debug/SmartWispr --demo   # plays the scripted dictation from the GIF above
```

## Contributing

Issues and pull requests are welcome. Please run `make test` before sending a PR.

## License

SmartWispr is free software under the [GNU General Public License v3.0](LICENSE). You may use, study, share and change it. If you distribute a modified version, it must stay under the GPL, with its source available.
