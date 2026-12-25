import AppKit
import SwiftUI

// The notch panel and its state. The view itself is in NotchView.swift.

enum NotchDictationPhase: Equatable {
    case hidden
    /// The small resting notch shown between dictations when "Keep the notch visible" is on.
    case idle
    case listening
    case transcribing
    case pasted(words: Int, app: String, sendReturn: Bool)
    case copied(words: Int)
    case error(String)
}

@MainActor
final class LiveNotchState: ObservableObject {
    @Published var phase: NotchDictationPhase = .hidden
    @Published var confirmed = ""
    @Published var provisional = ""
    @Published var bands: [CGFloat] = Array(repeating: 0.14, count: 7)
    @Published var duration: Double = 0
    @Published var words = 0
    @Published var isHandsFree = false
    @Published var targetApp = ""
    @Published var notchWidth: CGFloat = 186
    @Published var notchHeight: CGFloat = 32
    @Published var hasHardwareNotch = true
    @Published var showWaveform = true
    @Published var isHovering = false
    @Published var wordsToday = 0
    /// The latest dictations, newest first, for quick recall from the hover view.
    @Published var recent: [String] = []
    /// Overall microphone level, 0...1, for the glow while listening.
    @Published var level: CGFloat = 0
    @Published var shakeCount: CGFloat = 0
    /// The notch's drawn size, used to let clicks through everywhere else in the panel.
    var contentSize: CGSize = .zero

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTap: (() -> Void)?
    var onRecall: ((String) -> Void)?
}

// MARK: - Notch silhouette

struct LiquidNotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var closesEdge: Bool = true

    var exposedEdge: Self {
        var copy = self
        copy.closesEdge = false
        return copy
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let shoulder = max(0, min(topCornerRadius, rect.width / 4, rect.height / 2))
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let bottom = max(0, min(bottomCornerRadius, (right - left) / 2, rect.height - shoulder))
        let topY = rect.minY
        let baseY = rect.maxY
        let lip = shoulder * 0.63
        let heel = bottom * 0.64

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: topY))
        path.addCurve(
            to: CGPoint(x: left, y: topY + shoulder),
            control1: CGPoint(x: rect.minX + lip, y: topY),
            control2: CGPoint(x: left, y: topY + shoulder - lip)
        )
        path.addLine(to: CGPoint(x: left, y: baseY - bottom))
        path.addCurve(
            to: CGPoint(x: left + bottom, y: baseY),
            control1: CGPoint(x: left, y: baseY - bottom + heel),
            control2: CGPoint(x: left + bottom - heel, y: baseY)
        )
        path.addLine(to: CGPoint(x: right - bottom, y: baseY))
        path.addCurve(
            to: CGPoint(x: right, y: baseY - bottom),
            control1: CGPoint(x: right - bottom + heel, y: baseY),
            control2: CGPoint(x: right, y: baseY - bottom + heel)
        )
        path.addLine(to: CGPoint(x: right, y: topY + shoulder))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: topY),
            control1: CGPoint(x: right, y: topY + shoulder - lip),
            control2: CGPoint(x: rect.maxX - lip, y: topY)
        )
        if closesEdge {
            path.addLine(to: CGPoint(x: rect.minX, y: topY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Panel

final class NonActivatingNotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LiveNotchOverlayController {
    let state = LiveNotchState()
    private var panel: NonActivatingNotchPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var mouseTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// When on, the notch rests as a small idle pill instead of disappearing between dictations.
    private(set) var keepVisible = false
    /// Off only for the scripted demo, which sets hover itself.
    var tracksMouse = true
    /// On in the SmartNotch mod: state updates still happen, but no window is ever shown.
    var headless = false

    private func ensurePanel() {
        if panel != nil { return }
        let p = NonActivatingNotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        let hosting = NSHostingView(rootView: LiveNotchOverlayView(state: state))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting
        self.panel = p
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.position() }
        }
    }

    /// The always-visible notch lives on the screen with a camera notch (else the main screen);
    /// otherwise the notch follows the pointer to whichever screen you're working on.
    private func targetScreen() -> NSScreen? {
        if keepVisible {
            return NSScreen.screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? NSScreen.main ?? NSScreen.screens.first
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func position() {
        guard let panel, let screen = targetScreen() else { return }
        var notchW: CGFloat = 186
        var notchH: CGFloat = 32
        var hasNotch = false
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let gap = screen.frame.width - left.width - right.width
            if gap > 60 && gap < 420 {
                notchW = gap
                notchH = max(28, left.height)
                hasNotch = true
            }
        }
        state.notchWidth = notchW
        state.notchHeight = notchH
        state.hasHardwareNotch = hasNotch

        let panelW: CGFloat = 520
        let panelH: CGFloat = 240
        let x = screen.frame.midX - panelW / 2
        let y = screen.frame.maxY - panelH - (hasNotch ? 0 : 6)
        panel.setFrame(NSRect(x: x, y: y, width: panelW, height: panelH), display: true)
    }

    private func present() {
        // In the SmartNotch mod, SmartNotch's own notch shows dictation; this panel never appears.
        if headless { return }
        ensurePanel()
        position()
        panel?.orderFrontRegardless()
        startMouseTracking()
    }

    // MARK: Idle notch

    func setKeepVisible(_ on: Bool) {
        guard on != keepVisible else { return }
        keepVisible = on
        if on, state.phase == .hidden {
            showIdle()
        } else if !on, state.phase == .idle {
            hideNow()
        }
    }

    func showIdle() {
        hideWorkItem?.cancel()
        state.isHovering = false
        state.isHandsFree = false
        state.phase = .idle
        present()
    }

    /// Lets clicks through the transparent panel, except on the notch itself, and expands
    /// the idle notch while the pointer rests on it.
    private func startMouseTracking() {
        guard mouseTimer == nil else { return }
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
    }

    private func stopMouseTracking() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        panel?.ignoresMouseEvents = true
        state.isHovering = false
    }

    private func trackMouse() {
        guard tracksMouse, let panel else { return }
        let size = state.contentSize
        let frame = panel.frame
        let hot = NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
            .insetBy(dx: -2, dy: -3)
        let inside = size.width > 0 && hot.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        let hovering = inside && state.phase == .idle
        if hovering != state.isHovering { state.isHovering = hovering }
    }

    // MARK: Dictation states

    func showListening(handsFree: Bool, app: String, showWaveform: Bool) {
        hideWorkItem?.cancel()
        state.confirmed = ""
        state.provisional = ""
        state.duration = 0
        state.words = 0
        state.level = 0
        state.isHovering = false
        state.isHandsFree = handsFree
        state.showWaveform = showWaveform
        state.targetApp = app
        state.phase = .listening
        present()
    }

    func updatePartial(confirmed: String, provisional: String, words: Int, duration: Double) {
        state.confirmed = confirmed
        state.provisional = provisional
        state.words = words
        state.duration = duration
    }

    /// Receives every level update with all 16 bands (the notchmod engine forwards them to its web card).
    var onLevels: (([Double], Double, Double) -> Void)?

    func updateLevels(bands: [Double], level: Double, duration: Double) {
        onLevels?(bands, level, duration)
        // Downsample 16 bands to the 7 bars in the right wing.
        if bands.count >= 16 {
            let indices = [2, 4, 6, 7, 9, 11, 13]
            state.bands = indices.map { CGFloat(bands[$0]) }
        }
        state.level = CGFloat(level)
        state.duration = duration
    }

    func showTranscribing() {
        state.level = 0
        state.phase = .transcribing
    }

    func showPasted(text: String, words: Int, app: String, sendReturn: Bool) {
        state.confirmed = text
        state.provisional = ""
        state.words = words
        state.phase = .pasted(words: words, app: app, sendReturn: sendReturn)
        scheduleHide(after: 1.15)
    }

    func showCopied(text: String, words: Int) {
        state.confirmed = text
        state.provisional = ""
        state.words = words
        state.phase = .copied(words: words)
        scheduleHide(after: 1.4)
    }

    func showError(_ message: String) {
        state.phase = .error(message)
        present()
        withAnimation(.linear(duration: 0.5)) { state.shakeCount += 1 }
        scheduleHide(after: 3.2)
    }

    /// Briefly shows "Pasted" for a paste that didn't come from dictation (quick recall, ⌃⌥V).
    func flashPasted(text: String) {
        guard state.phase == .idle || state.phase == .hidden else { return }
        if state.phase == .hidden { present() }
        let words = text.split(whereSeparator: \.isWhitespace).count
        showPasted(text: text, words: words, app: "", sendReturn: false)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hideNow() }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Ends the current state: back to the idle notch, or off screen when it isn't kept visible.
    func hideNow() {
        hideWorkItem?.cancel()
        state.confirmed = ""
        state.provisional = ""
        state.isHandsFree = false
        if keepVisible {
            state.phase = .idle
            return
        }
        state.phase = .hidden
        stopMouseTracking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.phase == .hidden else { return }
                self.panel?.orderOut(nil)
            }
        }
    }
}
