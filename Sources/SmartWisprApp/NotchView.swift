import SmartWisprCore
import SwiftUI

enum NotchPalette {
    static let violet = Color(red: 0.62, green: 0.45, blue: 1.0)
    static let pink = Color(red: 0.95, green: 0.45, blue: 0.86)
    static let cyan = Color(red: 0.35, green: 0.78, blue: 1.0)
    static let green = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.20)
}

/// The notch overlay. Continuous effects (waveform wobble, spinner, shimmer, glow) are driven by a
/// timeline that only runs while listening or transcribing, so the idle notch costs nothing.
struct LiveNotchOverlayView: View {
    @ObservedObject var state: LiveNotchState

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !isAnimating)) { context in
            NotchBody(state: state, time: context.date.timeIntervalSinceReferenceDate)
        }
    }

    private var isAnimating: Bool {
        switch state.phase {
        case .listening, .transcribing: return true
        // While you point at the idle notch, its little bars dance. At rest it stays still and costs nothing.
        case .idle: return state.isHovering
        default: return false
        }
    }
}

private struct NotchBody: View {
    @ObservedObject var state: LiveNotchState
    let time: Double

    private var hasText: Bool { !state.confirmed.isEmpty || !state.provisional.isEmpty }
    private var isIdleCompact: Bool { state.phase == .idle && !state.isHovering }

    private var isExpanded: Bool {
        switch state.phase {
        case .listening: return hasText || state.isHandsFree
        case .transcribing: return hasText
        case .error: return true
        case .idle: return state.isHovering
        case .pasted, .copied, .hidden: return false
        }
    }

    /// A key per visual state, so wing content cross-fades with a blur when it changes.
    private var phaseKey: String {
        switch state.phase {
        case .hidden: return "hidden"
        case .idle: return state.isHovering ? "idle-hover" : "idle"
        case .listening: return state.showWaveform ? "listening" : "listening-text"
        case .transcribing: return "transcribing"
        case .pasted: return "pasted"
        case .copied: return "copied"
        case .error: return "error"
        }
    }

    private var middleWidth: CGFloat {
        if state.hasHardwareNotch { return state.notchWidth }
        return isIdleCompact ? 36 : 120
    }

    private var wingWidth: CGFloat {
        switch state.phase {
        case .idle: return state.isHovering ? 64 : 14
        case .listening, .transcribing: return isExpanded ? 76 : 62
        case .pasted, .copied, .error: return 66
        case .hidden: return 0
        }
    }

    private var edgeInset: CGFloat { (isIdleCompact ? 7 : 12) + topRadius }

    private var totalWidth: CGFloat {
        let core = isIdleCompact ? middleWidth : max(middleWidth, state.hasHardwareNotch ? 184 : 120)
        let base = core + (wingWidth + edgeInset) * 2 + (isIdleCompact ? 2 : 16)
        return isExpanded ? max(base, 360) : base
    }

    private var topRadius: CGFloat {
        if !state.hasHardwareNotch { return isExpanded ? 22 : 16 }
        return isExpanded ? 11 : 7
    }

    private var bottomRadius: CGFloat { isExpanded ? 22 : (isIdleCompact ? 10 : 14) }

    private var tint: Color {
        switch state.phase {
        case .idle, .listening: return NotchPalette.violet
        case .transcribing: return NotchPalette.cyan
        case .pasted, .copied: return NotchPalette.green
        case .error: return NotchPalette.orange
        case .hidden: return .clear
        }
    }

    private var isListening: Bool { state.phase == .listening }
    private var level: CGFloat { isListening ? state.level : 0 }

    var body: some View {
        VStack(spacing: 0) {
            if state.phase != .hidden {
                notch
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.86, anchor: .top).combined(with: .opacity),
                            removal: .scale(scale: 0.9, anchor: .top).combined(with: .opacity)
                        )
                    )
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.76), value: phaseKey)
        .animation(.spring(response: 0.38, dampingFraction: 0.80), value: isExpanded)
    }

    private var notch: some View {
        let shape = LiquidNotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                leftWing
                    .id("L-" + phaseKey)
                    .transition(.blurReplace)
                    .frame(width: wingWidth, height: state.notchHeight, alignment: .leading)
                    .padding(.leading, edgeInset)
                Spacer(minLength: middleWidth)
                rightWing
                    .id("R-" + phaseKey)
                    .transition(.blurReplace)
                    .frame(width: wingWidth, height: state.notchHeight, alignment: .trailing)
                    .padding(.trailing, edgeInset)
            }
            if isExpanded {
                chin
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(width: totalWidth)
        .background { background(shape) }
        .overlay { edge(shape) }
        .shadow(color: .black.opacity(isIdleCompact ? 0.25 : 0.45), radius: isIdleCompact ? 6 : 14, y: isIdleCompact ? 2 : 6)
        .shadow(color: tint.opacity(isListening ? 0.16 + Double(level) * 0.5 : 0), radius: 8 + level * 18, y: 3)
        .modifier(ShakeEffect(travel: 5, animatableData: state.shakeCount))
        .contentShape(shape)
        .onTapGesture { if state.phase == .idle { state.onTap?() } }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: NotchSizeKey.self, value: proxy.size)
        })
        .onPreferenceChange(NotchSizeKey.self) { size in
            MainActor.assumeIsolated { state.contentSize = size }
        }
    }

    // MARK: Layers

    private func background(_ shape: LiquidNotchShape) -> some View {
        ZStack {
            shape.fill(Color.black)
            RadialGradient(colors: [tint.opacity(isIdleCompact ? 0.10 : 0.18), .clear],
                           center: .topLeading, startRadius: 2, endRadius: 110)
            if isListening {
                // A glow that breathes with your voice, rising from the bottom edge.
                RadialGradient(colors: [NotchPalette.violet.opacity(0.10 + Double(level) * 0.32), .clear],
                               center: .bottom, startRadius: 0, endRadius: 80 + level * 90)
                // Two soft lights drifting slowly across, like an aurora behind the words.
                RadialGradient(colors: [NotchPalette.pink.opacity(0.14 + Double(level) * 0.12), .clear],
                               center: UnitPoint(x: 0.5 + 0.42 * sin(time * 0.55), y: 1.0),
                               startRadius: 0, endRadius: 130)
                RadialGradient(colors: [NotchPalette.cyan.opacity(0.08), .clear],
                               center: UnitPoint(x: 0.5 + 0.40 * sin(time * 0.37 + 2.1), y: 0.15),
                               startRadius: 0, endRadius: 110)
            }
            if case .pasted = state.phase { SuccessSweep().id("sweep-pasted") }
            if case .copied = state.phase { SuccessSweep().id("sweep-copied") }
        }
        .clipShape(shape)
    }

    private func edge(_ shape: LiquidNotchShape) -> some View {
        ZStack {
            shape.exposedEdge
                .stroke(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.6)
            if isListening || state.phase == .transcribing {
                // A slowly turning rim of light while SmartWispr is working.
                let colors: [Color] = state.phase == .transcribing
                    ? [NotchPalette.cyan, .white, NotchPalette.cyan.opacity(0), NotchPalette.cyan]
                    : [NotchPalette.violet, NotchPalette.pink, NotchPalette.violet.opacity(0), NotchPalette.violet]
                shape.exposedEdge
                    .stroke(AngularGradient(colors: colors, center: .center, angle: .degrees(spin(rate: 70))), lineWidth: 1.1)
                    .opacity(state.phase == .transcribing ? 0.7 : 0.35 + Double(level) * 0.6)
                    .blendMode(.plusLighter)
            }
        }
    }

    // MARK: Wings

    @ViewBuilder private var leftWing: some View {
        HStack(spacing: 6) {
            switch state.phase {
            case .idle:
                if state.isHovering {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LinearGradient(colors: [NotchPalette.violet, NotchPalette.pink], startPoint: .top, endPoint: .bottom))
                    Text("SmartWispr")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize()
                } else {
                    Circle()
                        .fill(NotchPalette.violet)
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: NotchPalette.violet.opacity(0.9), radius: 3)
                }
            case .listening:
                MicHalo(level: level, time: time)
                if state.duration >= 1 {
                    Text(formatTime(state.duration))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.white.opacity(0.62))
                }
            case .transcribing:
                Circle()
                    .trim(from: 0.12, to: 0.86)
                    .stroke(AngularGradient(colors: [NotchPalette.cyan.opacity(0), NotchPalette.cyan, .white], center: .center),
                            style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .frame(width: 11, height: 11)
                    .rotationEffect(.degrees(spin(rate: 520)))
            case .pasted:
                CheckBadge()
                    .overlay { SparkBurst() }
            case .copied:
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.green)
                    .symbolEffect(.bounce, value: phaseKey)
            case .error:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NotchPalette.orange)
            case .hidden:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var rightWing: some View {
        switch state.phase {
        case .idle:
            if state.isHovering {
                HStack(spacing: 7) {
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { index in
                            Capsule()
                                .fill(LinearGradient(colors: [NotchPalette.violet, NotchPalette.pink], startPoint: .bottom, endPoint: .top))
                                .frame(width: 2, height: 4 + 6 * abs(sin(time * 4.2 + Double(index) * 0.8)))
                        }
                    }
                    Keycap(text: "⌥ Space")
                }
            } else {
                HStack(spacing: 2) {
                    ForEach([4.0, 7.5, 4.0], id: \.self) { height in
                        Capsule().fill(.white.opacity(0.42)).frame(width: 2, height: height)
                    }
                }
            }
        case .listening:
            if state.showWaveform {
                Waveform(bands: state.bands, time: time)
            } else {
                label(state.isHandsFree ? "Hands-free" : "Listening", opacity: 0.65)
            }
        case .transcribing:
            Text("Polishing")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(shimmer(base: 0.45))
        case .copied:
            label("Copied", opacity: 0.92, weight: .semibold, size: 11)
        case .pasted(_, _, let sent):
            label(sent ? "Sent" : "Pasted", opacity: 0.92, weight: .semibold, size: 11)
        case .error:
            label("Error", opacity: 0.75, weight: .semibold)
        case .hidden:
            EmptyView()
        }
    }

    // MARK: Chin

    @ViewBuilder private var chin: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state.phase {
            case .error(let message):
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
            case .idle:
                HStack(alignment: .firstTextBaseline) {
                    Text("\(state.wordsToday.formatted()) words today")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .contentTransition(.numericText())
                    Spacer()
                    Text("Click to dictate · 2× fn hands-free")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                if !state.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("RECENT · CLICK TO PASTE · ⌃⌥V PASTES THE LAST")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(.white.opacity(0.32))
                            .padding(.bottom, 2)
                        ForEach(Array(state.recent.prefix(3).enumerated()), id: \.offset) { index, text in
                            RecallRow(text: text, index: index) { state.onRecall?(text) }
                        }
                    }
                    .padding(.top, 2)
                }
            default:
                if hasText {
                    transcript
                } else if state.isHandsFree {
                    Text("Listening…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                if state.isHandsFree && isListening {
                    HStack(spacing: 8) {
                        Spacer()
                        Button("Cancel") { state.onCancel?() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                        Button("Done") { state.onStop?() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(LinearGradient(colors: [NotchPalette.violet.opacity(0.55), NotchPalette.pink.opacity(0.4)],
                                                                    startPoint: .leading, endPoint: .trailing)))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    @ViewBuilder private var transcript: some View {
        let attr = makeHighlightedTranscript(confirmed: state.confirmed, provisional: state.provisional)
        let text = Text(attr)
            .font(.system(size: 13.5, weight: .medium))
            .tracking(-0.15)
            .lineSpacing(2)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.interpolate)
            .animation(.smooth(duration: 0.28), value: state.confirmed + state.provisional)
        if state.phase == .transcribing {
            // A light sweep across the words while they are polished.
            text.overlay { Rectangle().fill(shimmer(base: 0, peak: 0.55)).blendMode(.plusLighter).mask(text) }
        } else {
            text
        }
    }

    private func makeHighlightedTranscript(confirmed: String, provisional: String) -> AttributedString {
        var result = AttributedString()
        appendSegments(TranscriptProcessor.highlight(confirmed), baseOpacity: 0.96, into: &result)
        if !confirmed.isEmpty && !provisional.isEmpty {
            result.append(AttributedString(" "))
        }
        appendSegments(TranscriptProcessor.highlight(provisional), baseOpacity: 0.46, into: &result)
        return result
    }

    private func appendSegments(_ segments: [DisplaySegment], baseOpacity: Double, into out: inout AttributedString) {
        for seg in segments {
            switch seg.kind {
            case .text:
                var piece = AttributedString(seg.text)
                piece.foregroundColor = .white.opacity(baseOpacity)
                out.append(piece)
            case .command(let symbol, let category):
                let color: Color = switch category {
                case .action: NotchPalette.green
                case .edit: NotchPalette.orange
                case .format: NotchPalette.cyan
                }
                var chip = AttributedString(" \(symbol) \(seg.text) ")
                chip.font = .system(size: 12, weight: .semibold, design: .rounded)
                chip.foregroundColor = color
                chip.backgroundColor = color.opacity(0.18)
                chip.baselineOffset = 0.5
                out.append(chip)
            }
        }
    }

    // MARK: Helpers

    private func label(_ text: String, opacity: Double, weight: Font.Weight = .medium, size: CGFloat = 10.5) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight, design: .rounded))
            .foregroundStyle(.white.opacity(opacity))
            .fixedSize()
    }

    private func spin(rate degreesPerSecond: Double) -> Double {
        (time * degreesPerSecond).truncatingRemainder(dividingBy: 360)
    }

    private func shimmer(base: Double, peak: Double = 1) -> LinearGradient {
        let progress = time.truncatingRemainder(dividingBy: 1.5) / 1.5 * 1.8 - 0.4
        return LinearGradient(
            colors: [.white.opacity(base), .white.opacity(peak), .white.opacity(base)],
            startPoint: UnitPoint(x: progress - 0.3, y: 0.5),
            endPoint: UnitPoint(x: progress + 0.3, y: 0.5)
        )
    }

    private func formatTime(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Pieces

private struct MicHalo: View {
    let level: CGFloat
    let time: Double

    var body: some View {
        ZStack {
            // Rings that ripple out from the microphone, stronger the louder you speak.
            ForEach(0..<2, id: \.self) { ring in
                let phase = (time * 1.1 + Double(ring) * 0.5).truncatingRemainder(dividingBy: 1)
                Circle()
                    .stroke(NotchPalette.pink.opacity((1 - phase) * Double(min(1, level * 1.6)) * 0.7), lineWidth: 1)
                    .frame(width: 14, height: 14)
                    .scaleEffect(1 + phase * 1.15)
            }
            Circle()
                .fill(NotchPalette.violet.opacity(0.28 + Double(level) * 0.4))
                .frame(width: 18, height: 18)
                .scaleEffect(0.85 + level * 0.65)
                .blur(radius: 3.5)
                .animation(.interpolatingSpring(stiffness: 220, damping: 18), value: level)
            Image(systemName: "mic.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.96))
        }
        .frame(width: 18, height: 18)
    }
}

private struct Waveform: View {
    let bands: [CGFloat]
    let time: Double

    var body: some View {
        HStack(alignment: .center, spacing: 2.6) {
            ForEach(0..<min(7, bands.count), id: \.self) { index in
                // A faint idle ripple keeps the bars alive between words.
                let ripple = CGFloat(sin(time * 5.2 + Double(index) * 0.9)) * 0.06
                let level = max(0.12, min(1, bands[index] + ripple))
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [NotchPalette.violet, NotchPalette.pink, .white],
                                         startPoint: .bottom, endPoint: .top))
                    .frame(width: 2.6, height: max(3.5, level * 17))
                    .animation(.interpolatingSpring(stiffness: 280, damping: 20), value: bands[index])
            }
        }
        .shadow(color: NotchPalette.violet.opacity(0.6), radius: 3)
    }
}

private struct Keycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 0.5))
            .fixedSize()
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// A green disc that pops in, then draws its checkmark.
private struct CheckBadge: View {
    @State private var popped = false
    @State private var drawn = false

    var body: some View {
        ZStack {
            Circle()
                .fill(NotchPalette.green)
                .frame(width: 15, height: 15)
                .scaleEffect(popped ? 1 : 0.3)
                .shadow(color: NotchPalette.green.opacity(0.7), radius: popped ? 5 : 0)
            CheckShape()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                .frame(width: 7, height: 5.5)
        }
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.5)) { popped = true }
            withAnimation(.easeOut(duration: 0.28).delay(0.12)) { drawn = true }
        }
    }
}

/// Sparks that fly out of the check when text lands.
private struct SparkBurst: View {
    @State private var fired = false
    private let colors = [NotchPalette.green, NotchPalette.pink, .white, NotchPalette.violet, NotchPalette.cyan]

    var body: some View {
        ZStack {
            ForEach(0..<10, id: \.self) { index in
                let angle = Double(index) / 10 * 2 * .pi + 0.3
                let distance: CGFloat = index.isMultiple(of: 2) ? 17 : 12
                Circle()
                    .fill(colors[index % colors.count])
                    .frame(width: index.isMultiple(of: 3) ? 2.6 : 1.8)
                    .offset(x: fired ? cos(angle) * distance : 0, y: fired ? sin(angle) * distance * 0.7 : 0)
                    .opacity(fired ? 0 : 1)
                    .scaleEffect(fired ? 0.4 : 1)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 0.65).delay(0.1)) { fired = true }
        }
    }
}

/// One recent dictation in the hover view. Slides in a beat after the one above it.
private struct RecallRow: View {
    let text: String
    let index: Int
    let action: () -> Void
    @State private var shown = false
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.uturn.left")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hovered ? NotchPalette.pink : .white.opacity(0.35))
                Text(text.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(hovered ? 0.95 : 0.7))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(hovered ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovered = inside } }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : -6)
        .blur(radius: shown ? 0 : 3)
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.06 + Double(index) * 0.06)) { shown = true }
        }
    }
}

/// A one-time band of light that crosses the notch when text lands.
private struct SuccessSweep: View {
    @State private var progress: CGFloat = -0.4

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors: [.clear, NotchPalette.green.opacity(0.28), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: proxy.size.width * 0.45)
                .offset(x: proxy.size.width * progress)
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeInOut(duration: 0.75)) { progress = 1.1 } }
    }
}

/// Shakes sideways once each time `animatableData` goes up by one.
struct ShakeEffect: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let decay = 1 - (animatableData - animatableData.rounded(.down))
        let x = travel * sin(animatableData * .pi * 6) * decay
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

struct NotchSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}
