# SmartWispr for SmartNotch

SmartWispr voice dictation as a SmartNotch mod. The engine inside is the SmartWispr app itself, so the mod has every feature of SmartWispr 1.1.0:

- **Speech models:** Apple On-Device, or one of 7 Neural Engine models (NVIDIA Parakeet v3, Parakeet Ultra and Redux, Phonon, Bark), chosen and downloaded from the card's Settings tab.
- **Live transcript** in the card and in the notch, with voice ripples, a drifting aurora glow, a 16-band waveform and sparks when text lands.
- **Quick recall:** your last three dictations sit under the title bar; click one to paste it again. <kbd>⌃⌥V</kbd> pastes the last one anywhere.
- **History:** search by text or app, copy, paste again, delete, or copy the list as Markdown.
- **Microphone picker**, **keep my clipboard after pasting** and **lower other audio while dictating**.
- **Voice commands**, cleanup levels, per-app style and learning from your edits.

Settings, custom words, learned corrections, downloaded models and history are shared with the SmartWispr app. If you also run the app, turn off **Global shortcuts** in the mod's settings so the two don't both answer <kbd>⌥ Space</kbd>.

## Install

Build it from the repository root with `make notchmod`, then copy `dist/SmartWispr.notchmod` to `~/Library/Application Support/SmartNotch/Modules/`. You can also download `SmartWispr.notchmod.zip` from the release.

SmartNotch needs Microphone, Speech Recognition and Accessibility access, because the engine runs as its child process.

## License

GPL-3.0, like SmartWispr. Third-party credits are listed in the repository README.
