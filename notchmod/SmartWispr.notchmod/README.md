# SmartWispr for SmartNotch

SmartWispr voice dictation built into SmartNotch. The engine is the SmartWispr app's own, but it opens no window of its own: dictation shows inside SmartNotch's notch.

- **In the notch:** hold <kbd>⌥ Space</kbd> and SmartNotch's notch shows your words and a timer as you speak, then “Pasted into Notes · 12 words” when the text lands. It is a SmartNotch live activity, drawn by SmartNotch itself, with no extra panel on top and no sounds unless you turn on **Sound cues**.
- **Every option in SmartNotch's settings:** speech model, language, microphone, paste or copy, cleanup, voice commands, custom words, per-app style, learning from your edits, clipboard restore, audio ducking, hands-free silence timeout, sound cues, history and shortcuts. Changes apply immediately.
- **Speech models:** Apple On-Device, or one of 7 Neural Engine models (NVIDIA Parakeet v3, Parakeet Ultra and Redux, Phonon, Bark). Pick one in settings and it downloads on its own; dictation uses Apple On-Device until it finishes.
- **The card** follows SmartNotch's accent color: quick recall of your last three dictations, a live waveform, and history you can search, paste again, delete or copy as Markdown. <kbd>⌃⌥V</kbd> pastes the last one anywhere.

The mod keeps its own settings. History and downloaded models are shared with the SmartWispr app. If you also run the app, turn off **Global shortcuts** in the mod's settings so the two don't both answer <kbd>⌥ Space</kbd>.

## Install

Build it from the repository root with `make notchmod`, then copy `dist/SmartWispr.notchmod` to `~/Library/Application Support/SmartNotch/Modules/`. You can also download `SmartWispr.notchmod.zip` from the release.

SmartNotch needs Microphone, Speech Recognition and Accessibility access, because the engine runs as its child process.

## License

GPL-3.0, like SmartWispr. Third-party credits are listed in the repository README.
