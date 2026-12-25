<div align="center">

<img src="docs/icon.png" width="112" alt="SmartWispr icon">

# SmartWispr

**Voice dictation that lives in your Mac's notch.**

Hold <kbd>⌥ Space</kbd>, talk, let go: your words land in whatever app you're typing in.
Recognition runs entirely on your Mac.

[![CI](https://github.com/harmless-bot/smartwispr-notch/actions/workflows/ci.yml/badge.svg)](https://github.com/harmless-bot/smartwispr-notch/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-7c4dff)
![Swift](https://img.shields.io/badge/Swift-6.2-f05138)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

<img src="docs/demo.gif" width="820" alt="SmartWispr: the idle notch expands on hover, listens with a live waveform and transcript, polishes the text, then pastes it into a message">

</div>

## Why SmartWispr

- **It's always there, never in the way.** A tiny resting notch sits beside the camera. Point at it to see today's word count; click it to start talking.
- **You see what it hears.** Words stream into the notch as you speak. The last few stay dimmed until the recognizer is sure of them.
- **Private by design.** Choose between Apple's built-in on-device engine (`0 MB`) or 7 optional Neural Engine models (including **NVIDIA Parakeet v3**, **Parakeet Ultra**, **Phonon**, and **Bark**) running locally on your Mac. No accounts, servers, or analytics — if Apple's on-device model isn't installed for a language, dictation refuses instead of sending audio to Apple's servers.
- **Native and light.** Pure Swift and SwiftUI, no Electron. The idle notch doesn't animate, and with a single Neural Engine model loaded the app footprint stays around ~100 MB.

<div align="center">
<img src="docs/notch-closeup.gif" width="800" alt="Close-up of the notch while dictating: glowing microphone, gradient waveform, and a turning rim of light">
</div>

## Features

| | |
| --- | --- |
| **Hold to talk** | Hold <kbd>⌥ Space</kbd> anywhere, release to paste. |
| **Hands-free** | Double-tap <kbd>fn</kbd> (or click the notch) to start; double-tap again or click **Done** to finish. <kbd>Esc</kbd> cancels. |
| **Auto-stop on silence** | Hands-free dictation finishes on its own after 2, 4 or 8 seconds of quiet. |
| **Custom words & hotword boosting** | Teach it names (“smart whisper” → *SmartWispr*). Entries also feed straight into Parakeet's decode-time vocabulary biasing. |
| **On-device self-learning** | Watches the focused field briefly after paste (opt-out in Settings); repeated fixes auto-promote into replacements and decoder hotwords. |
| **Per-app style** | Skips auto-periods in chat apps (Slack, Discord, WhatsApp) and preserves raw casing in terminals and IDEs. |
| **Voice commands** | Live-highlighted command chips inside the notch: **actions** (`enter` / `send it`, `press tab`, `undo`, `select all`, `copy that`, `paste that`, `delete line`), **editing** (`scratch that`, `scratch all`, `cancel`), and **formatting** (`comma`, `period`, `question mark`, `new line`, `new paragraph`, `bullet`, `ellipsis`, `quote … unquote`, `all caps`, `capitalize`, brackets, parens, hyphen, slash, `@`, `#`). |
| **Cleanup** | *Light* removes “um”, “uh” and “you know” and fixes spacing and capitals. *Smart* also ends sentences with a period. |
| **Stats** | Words today, speaking speed (wpm) and your daily streak, in the menu bar. |
| **Quick recall** *(new)* | Point at the idle notch to see your last three dictations, then click one to paste it again. <kbd>⌃⌥V</kbd> pastes the last one from anywhere. |
| **History window** *(new)* | Search every saved dictation by text or app, copy it, paste it again, delete it, or export the results as Markdown (<kbd>⌘Y</kbd> from the menu). |
| **Microphone picker** *(new)* | Dictate with AirPods, a USB mic or the built-in one without changing your system input. If the chosen mic is unplugged, SmartWispr falls back to the default. |
| **Keeps your clipboard** *(new)* | After pasting, whatever you had copied is put back, unless you copied something new in the meantime. |
| **Quiets other audio** *(new)* | Music and videos drop to 30% while you talk and come back when you stop. If you change the volume yourself meanwhile, SmartWispr leaves it alone. |
| **Sound cues** | Soft system sounds when listening starts and when text lands. |
| **Open at login** | One switch in Settings. |
| **Switchable speech engines** | Toggle between **Apple On-Device** (`0 MB`) and 7 downloadable Neural Engine models (`~220–630 MB`, 5 requiring macOS 15+) in Settings — never blocks dictation while downloading or for unsupported locales. |
| **Languages** | English (US, UK, India), Hindi, Spanish, French, German, Japanese. Hindi and Japanese use **Apple On-Device**; Parakeet/Phonon/Bark cover English (and 25 European languages where noted below). |

### Speech Engines

All downloaded models run on the Apple Neural Engine, keep only one model loaded in memory (~100 MB app footprint), and can be downloaded, switched, or deleted straight from **Settings → Speech Model**:

| Engine | Best For | Disk | Min macOS | Languages |
| --- | --- | --- | --- | --- |
| **Apple On-Device** *(default)* | Zero download, Hindi & Japanese | `0 MB` | 14+ | Broad system locales |
| **NVIDIA Parakeet v3** | Daily English & European dictation | `~460 MB` | 14+ | EN + 25 European |
| **NVIDIA Parakeet Ultra** | Highest accuracy across all 24 tested languages | `~630 MB` | 14+ | EN + 25 European |
| **Parakeet Redux** | Smallest downloadable footprint | `~220 MB` | 15+ | EN + 25 European |
| **Phonon-2** | Fastest short-clip ANE encoder ladder (`~6 ms`) | `~360 MB` | 15+ | English only |
| **Phonon-2.5** | Compact fast multilingual model | `~360 MB` | 15+ | EN + 25 European |
| **Bark 3.0 Clean** | Auto-drops fillers & false starts in-model | `~440 MB` | 15+ | English only |
| **Bark 3.0 Verbatim** | Preserves fillers & pauses faithfully | `~430 MB` | 15+ | English only |

If a selected model is still downloading, requires macOS 15+, or doesn't cover your chosen language, dictation routes instantly to **Apple On-Device** without blocking.

### Every state, at a glance

<img src="docs/states.png" alt="Notch states: idle, hover, hands-free listening, polishing, pasted, copied and error">

Each change between states is a spring animation, and the continuous effects only run while something is happening:

- **Listening:** rings ripple out from the microphone with each word. Two soft lights drift behind the transcript like an aurora, the bottom glow and the turning rim brighten with your voice, and the waveform bars move to it.
- **Polishing:** a cyan spinner turns while a shimmer sweeps across the words.
- **Pasted:** a check pops in and draws itself, sparks fly out of it, and a band of light crosses the notch.
- **Hover:** the idle notch opens with dancing bars, and your recent dictations slide in one after another.
- **Errors:** the notch gives a small shake.

## Install

### Download

Grab the latest `SmartWispr-x.y.z.dmg` from [Releases](https://github.com/harmless-bot/smartwispr-notch/releases), open it, and drag **SmartWispr** into **Applications**.

> The build isn't notarized yet. The first time, right-click SmartWispr in Applications and choose **Open**, then confirm.

### Build from source

Needs macOS 14+ to run, and Swift 6.2+ / Xcode 26+ to build from source.

```sh
git clone https://github.com/harmless-bot/smartwispr-notch.git
cd smartwispr-notch
make install   # release build, copied to /Applications and launched
```

Other targets: `make run` (debug build), `make test`, `make dmg`.

### SmartNotch mod

Already use SmartNotch? SmartWispr also comes as a mod, `SmartWispr.notchmod`. Its engine is this app run headless (`SmartWispr --notchmod-engine`), so it has every feature above: the Neural Engine models, quick recall and <kbd>⌃⌥V</kbd>, searchable history with Markdown export, the microphone picker, clipboard restore, lowering other audio, and the new notch effects. Its card adds voice ripples, an aurora glow, a 16-band waveform and sparks when text lands. Settings, custom words, models and history are shared with the app.

Download `SmartWispr.notchmod.zip` from the release, unzip it into `~/Library/Application Support/SmartNotch/Modules/`, and restart SmartNotch. Or build and install it from source:

```bash
make install-notchmod
```

If you run both the app and the mod, turn off **Global shortcuts** in the mod's settings so only one of them answers <kbd>⌥ Space</kbd>.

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

- **Speech Model:** switch between *Apple On-Device* and any of the 7 downloadable Neural Engine models (one-click download, pre-warmed on launch, exact disk size, cancel in-flight downloads, delete individual models or delete all)
- **Dictation:** microphone, paste or copy only, keep my clipboard, lower other audio, cleanup level, voice commands, adapt style per app, learn from my edits (on-device), sound cues, silence auto-stop, language
- **Notch:** keep the idle notch visible (turn it off to show the notch only while dictating), live waveform
- **Custom words:** heard → typed pairs
- **Adaptive memory:** repeated post-paste edits are stored locally in `~/Library/Application Support/SmartWispr/memory.json` (newest 200 only; opt-out via *Learn from my edits*)
- **History:** keep it on this Mac or not, open the searchable History window, and clear it. It's stored in `~/Library/Application Support/SmartWispr/history.json`, newest 200 only.
- **General:** open at login

## How it works

```
⌥ Space / 2× fn ──▶ GlobalHotkeyMonitor (CGEvent tap)
                         │
                         ▼
                  DictationEngine ── AVAudioEngine tap ──▶ levels ──▶ notch waveform & glow
                         │
                         ├──▶ ParakeetService (FluidAudio / ANE, when ready & supported)
                         └──▶ SFSpeechRecognizer (on-device default & instant fallback)
                                   │ on stop
                                   ▼
                  TranscriptProcessor: voice commands → per-app style → cleanup → custom words
                                   │
                                   ▼
                  Paste (pasteboard + ⌘V) ──▶ your app        HistoryStore ──▶ menu stats
                                   │
                                   ▼ (optional, 6 s)
                  CorrectionWatcher ──▶ AdaptiveMemoryStore ──▶ hotword boosting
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

## Changelog

### `v1.1.0` (`2026-12-25`)

- **Five new features:** quick recall from the notch and <kbd>⌃⌥V</kbd>, a searchable History window with Markdown export, a microphone picker, clipboard restore after pasting, and lowering other audio while you dictate.
- **New animations:** voice ripples around the microphone, a drifting aurora glow, sparks on paste, dancing hover bars and staggered recall rows.
- Fixed a Swift 6 concurrency warning in the model download progress handler.
- Added a third-party credits section.
- **SmartNotch mod:** `SmartWispr.notchmod` runs the full SmartWispr engine inside SmartNotch, with a redesigned card (history search and export, recall chips, model and microphone pickers, new animations).

- **Expanded voice commands & live command highlighting** (`2026-12-25` · [`f0f4933`](https://github.com/harmless-bot/smartwispr-notch/commit/f0f4933))
  - Added standalone and trailing voice actions: `press tab` / `next field`, `undo` / `undo that`, `select all`, `copy that`, `paste that`, `delete line` / `clear line`, `scratch all` / `clear all`, and `cancel` / `escape` / `never mind`.
  - Added formatting and inline transforms: `bullet` / `bullet point` / `next bullet`, `ellipsis` / `dot dot dot`, `quote … unquote`, `all caps` / `uppercase`, `capitalize`, parentheses, brackets, quotes, hyphen/dash, slash, `@`, and `#`.
  - Added live inline command-token highlighting in the notch transcript, color-coded by category (actions in green, edits in orange, formatting in cyan).
  - Updated unit tests covering the new commands and highlighter (27/27 passing).

- **All v3-family Neural Engine models, storage manager & adaptive memory** (`2026-12-25` · [`b1c4da4`](https://github.com/harmless-bot/smartwispr-notch/commit/b1c4da4))
  - Added support for **NVIDIA Parakeet Ultra**, **Parakeet Redux**, **Phonon-2**, **Phonon-2.5**, **Bark 3.0 Clean**, and **Bark 3.0 Verbatim** alongside Apple On-Device and Parakeet v3.
  - Added an Installed Models storage manager in Settings with exact folder sizes, active model switching, cancel in-flight downloads, per-model delete, and **Delete All Models**.
  - Added trailing and standalone `enter` / `hit enter` / `press enter` / `send it` (pastes text, waits briefly, then presses Return).
  - Added decode-time hotword boosting via FluidAudio custom vocabulary, on-device post-paste correction watching (`AdaptiveMemory`, auto-promotes repeated edits after 2 hits), and per-app style profiles (`standard`, `casual`, `code`).

- **Switchable NVIDIA Parakeet v3 on Apple Neural Engine** (`2026-12-25` · [`d579413`](https://github.com/harmless-bot/smartwispr-notch/commit/d579413))
  - Integrated FluidAudio `0.18.8` (ASR-only) to run **NVIDIA Parakeet v3** locally on the Apple Neural Engine.
  - Added a switchable engine setting between **Apple On-Device** (`0 MB`) and **Parakeet v3** with non-blocking instant fallback while downloading or for non-European locales.

### `v1.0.0` (`2026-12-25` · [`e1b8a13`](https://github.com/harmless-bot/smartwispr-notch/commit/e1b8a13))

- Initial release of SmartWispr: on-device voice dictation in the Mac notch with `⌥ Space` hold-to-talk, `2× fn` hands-free mode, live streaming transcript, liquid animations, custom word replacements, light/smart cleanup, history & stats, menu bar controls, Settings, and GPL-3.0 licensing.

## Third-party credits

- **[FluidAudio](https://github.com/FluidInference/FluidAudio)** by FluidInference runs the Neural Engine models. It is licensed under Apache-2.0, which can be combined with GPL-3.0.
- **[NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)** is released by NVIDIA under CC-BY-4.0. The other optional models (Parakeet Ultra and Redux, Phonon, Bark) come from their own authors under their own licenses.
- Models aren't bundled with SmartWispr. They download from Hugging Face only when you pick one in Settings, and each model's page lists its license.

## Contributing

Issues and pull requests are welcome. Please run `make test` before sending a PR.

## License

SmartWispr is free software under the [GNU General Public License v3.0](LICENSE). You may use, study, share and change it. If you distribute a modified version, it must stay under the GPL, with its source available.
