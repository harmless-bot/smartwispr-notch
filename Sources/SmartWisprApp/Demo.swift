import AppKit
import SmartWisprCore
import SwiftUI

/// `SmartWispr --demo` plays a scripted dictation in the real notch, over a plain backdrop,
/// for screen recordings in the README. It never touches the microphone or pastes anything.
@MainActor
final class Demo {
    private let overlay = LiveNotchOverlayController()
    private let card = DemoCard()
    private var backdrop: NSWindow?
    private var levelTimer: Timer?
    private var clock: Double = 0

    private let script = "Hey Sam, the new build is ready. I'll share the link after lunch."

    func run() {
        overlay.tracksMouse = false
        overlay.state.wordsToday = 1284
        overlay.state.recent = ["Can we push the design review to Thursday?",
                                "Remind me to send the invoice tomorrow morning.",
                                "Looks great, ship it."]
        showBackdrop()
        overlay.setKeepVisible(true)

        let state = overlay.state
        at(2.2) { state.isHovering = true }
        at(5.0) { state.isHovering = false }
        at(5.9) { self.startListening() }
        at(11.5) { self.stopListening() }
        at(12.4) { self.paste() }
        at(14.6) { state.recent.insert(self.script, at: 0); state.wordsToday += 13 }
        at(14.8) { state.isHovering = true }
        at(17.4) { state.isHovering = false }
        at(18.6) { NSApp.terminate(nil) }
    }

    private func at(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(action) }
    }

    private func startListening() {
        overlay.showListening(handsFree: true, app: "Messages", showWaveform: true)
        let words = script.split(separator: " ").map(String.init)
        let start = Date()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = Date().timeIntervalSince(start)
                // Words arrive at a natural talking pace, with the recognizer's last two words still settling.
                let spoken = min(words.count, Int(t / 0.42))
                let partial = words.prefix(spoken).joined(separator: " ")
                let split = TranscriptProcessor.splitPartial(partial, isFinal: false)
                self.overlay.updatePartial(confirmed: split.confirmed, provisional: split.provisional, words: spoken, duration: t)
                // A speech-like level: syllable pulses, short pauses at commas and periods.
                let talking = spoken < words.count ? 1.0 : max(0, 1 - (t - Double(words.count) * 0.42) * 2)
                let syllables = 0.5 + 0.5 * sin(t * 15) * sin(t * 4.3 + 1)
                let level = talking * (0.25 + 0.6 * abs(syllables))
                let bands = (0..<16).map { index -> Double in
                    let shape = 1 - abs(Double(index) - 7.5) / 7.5 * 0.45
                    let wobble = 0.5 + 0.5 * sin(t * 11 + Double(index) * 1.7)
                    return max(0.1, min(1, level * shape * (0.55 + 0.6 * wobble)))
                }
                self.overlay.updateLevels(bands: bands, level: level, duration: t)
            }
        }
    }

    private func stopListening() {
        levelTimer?.invalidate()
        overlay.showTranscribing()
        overlay.updatePartial(confirmed: script, provisional: "", words: 13, duration: 5.6)
    }

    private func paste() {
        withAnimation(.easeOut(duration: 0.35)) { card.text = script }
        overlay.showPasted(text: script, words: 13, app: "Messages", sendReturn: false)
    }

    private func showBackdrop() {
        guard let screen = NSScreen.screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? NSScreen.main else { return }
        let size = NSSize(width: 820, height: 380)
        let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                                                  width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.contentView = NSHostingView(rootView: DemoBackdrop(card: card))
        window.orderFrontRegardless()
        backdrop = window
    }
}

@MainActor
final class DemoCard: ObservableObject {
    @Published var text = ""
}

private struct DemoBackdrop: View {
    @ObservedObject var card: DemoCard

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.32), Color(red: 0.36, green: 0.18, blue: 0.52),
                                    Color(red: 0.85, green: 0.50, blue: 0.62)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
                        .frame(width: 26, height: 26)
                        .overlay(Text("S").font(.system(size: 12, weight: .bold)).foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sam").font(.system(size: 12.5, weight: .semibold))
                        Text("Active now").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .top, spacing: 0) {
                    Group {
                        if card.text.isEmpty {
                            Text("Message").foregroundStyle(.tertiary)
                        } else {
                            Text(card.text).transition(.opacity.combined(with: .offset(y: 4)))
                        }
                    }
                    .font(.system(size: 13.5))
                    Rectangle().fill(Color.accentColor).frame(width: 1.5, height: 17).padding(.leading, 1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.96)))
            }
            .padding(14)
            .frame(width: 470)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            .padding(.top, 200)
            .environment(\.colorScheme, .light)
        }
    }
}
