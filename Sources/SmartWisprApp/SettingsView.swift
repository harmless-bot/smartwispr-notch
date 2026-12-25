import AVFoundation
import ServiceManagement
import SmartWisprCore
import Speech
import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.engine) private var engine = SmartWisprSettings.defaults.engine.rawValue
    @AppStorage(SettingsKey.autoPaste) private var autoPaste = SmartWisprSettings.defaults.autoPaste
    @AppStorage(SettingsKey.cleanup) private var cleanup = SmartWisprSettings.defaults.cleanup.rawValue
    @AppStorage(SettingsKey.voiceCommands) private var voiceCommands = SmartWisprSettings.defaults.voiceCommands
    @AppStorage(SettingsKey.language) private var language = SmartWisprSettings.defaults.language
    @AppStorage(SettingsKey.showWaveform) private var showWaveform = SmartWisprSettings.defaults.showWaveform
    @AppStorage(SettingsKey.keepHistory) private var keepHistory = SmartWisprSettings.defaults.keepHistory
    @AppStorage(SettingsKey.keepNotchVisible) private var keepNotchVisible = SmartWisprSettings.defaults.keepNotchVisible
    @AppStorage(SettingsKey.soundCues) private var soundCues = SmartWisprSettings.defaults.soundCues
    @AppStorage(SettingsKey.silenceTimeout) private var silenceTimeout = SmartWisprSettings.defaults.silenceTimeout
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ObservedObject var permissions: PermissionsModel
    @ObservedObject var parakeet: ParakeetService
    var onClearHistory: () -> Void

    var body: some View {
        Form {
            Section {
                Picker("Engine", selection: $engine) {
                    ForEach(SpeechEngine.allCases, id: \.rawValue) { choice in
                        Text(choice.title).tag(choice.rawValue)
                    }
                }
                .onChange(of: engine) { _, value in
                    if value == SpeechEngine.parakeetV3.rawValue {
                        parakeet.prepareIfCached()
                    }
                }

                if engine == SpeechEngine.parakeetV3.rawValue {
                    ParakeetStatusRow(parakeet: parakeet)
                }
            } header: {
                Text("Speech Model")
            } footer: {
                Text(engine == SpeechEngine.parakeetV3.rawValue
                     ? "Runs on the Apple Neural Engine (~460 MB on disk, English + 25 European languages). Falls back instantly to Apple on-device while downloading or for Hindi/Japanese — never blocks dictation."
                     : "Built into macOS with zero download. Switch to NVIDIA Parakeet v3 for much faster accuracy on English.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Hold to talk", value: "⌥ Space")
                LabeledContent("Hands-free", value: "Double-tap fn")
                LabeledContent("Cancel", value: "Esc")
            } header: {
                Text("Shortcuts")
            }

            Section {
                Toggle("Paste into the active app", isOn: $autoPaste)
                Picker("Cleanup", selection: $cleanup) {
                    ForEach(CleanupMode.allCases, id: \.rawValue) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                Toggle("Voice commands", isOn: $voiceCommands)
                Toggle("Sound cues", isOn: $soundCues)
                Picker("Hands-free stops after silence", selection: $silenceTimeout) {
                    ForEach(SmartWisprSettings.silenceTimeouts, id: \.self) { seconds in
                        Text(seconds == 0 ? "Never" : "\(seconds) seconds").tag(seconds)
                    }
                }
                Picker("Language", selection: $language) {
                    ForEach(SmartWisprSettings.languages, id: \.id) { item in
                        Text(item.name).tag(item.id)
                    }
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Light cleanup removes “um” and “uh” and fixes spacing; Smart also ends sentences with a period. Voice commands: “comma”, “period”, “new line”, “new paragraph”, “scratch that”, “send it”.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Keep the notch visible when idle", isOn: $keepNotchVisible)
                Toggle("Show live waveform", isOn: $showWaveform)
            } header: {
                Text("Notch")
            } footer: {
                Text("The idle notch shows today's word count when you point at it. Click it to start hands-free dictation.")
                    .foregroundStyle(.secondary)
            }

            Section {
                CustomWordsEditor()
            } header: {
                Text("Custom words")
            } footer: {
                Text("When SmartWispr hears the phrase on the left, it types the text on the right. Use it for names it misspells, or shortcuts like “my email”.")
                    .foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section {
                Toggle("Keep history on this Mac", isOn: $keepHistory)
                Button("Clear History", role: .destructive, action: onClearHistory)
            } header: {
                Text("History")
            }

            Section {
                PermissionRow(title: "Microphone", state: permissions.microphone, pane: "Privacy_Microphone") {
                    permissions.requestMicrophone()
                }
                PermissionRow(title: "Speech Recognition", state: permissions.speech, pane: "Privacy_SpeechRecognition") {
                    permissions.requestSpeech()
                }
                PermissionRow(title: "Accessibility", state: permissions.accessibility, pane: "Privacy_Accessibility") {
                    permissions.requestAccessibility()
                }
            } header: {
                Text("Permissions")
            } footer: {
                if permissions.accessibility != .granted {
                    Text("If SmartWispr isn't in the Accessibility list, click + under the list, choose SmartWispr in Applications, and turn it on.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .tint(.smartViolet)
        .frame(width: 480, height: 760)
        .onAppear { permissions.refresh(); parakeet.refreshStatus() }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in permissions.refresh() }
    }
}

private struct ParakeetStatusRow: View {
    @ObservedObject var parakeet: ParakeetService

    var body: some View {
        switch parakeet.status {
        case .ready:
            LabeledContent("Parakeet v3") {
                HStack(spacing: 8) {
                    Label(parakeet.lastLatencyMs.map { "Ready · \($0) ms" } ?? "Ready on Neural Engine", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Remove", role: .destructive) {
                        parakeet.deleteModel()
                    }
                    .controlSize(.small)
                }
            }
        case .loading:
            LabeledContent("Parakeet v3") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Warming up…").foregroundStyle(.secondary)
                }
            }
        case .downloading(let fraction, let label):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(label).font(.subheadline)
                    Spacer()
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: fraction)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2)
                Button("Retry Download") { parakeet.downloadAndPrepare() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        case .notDownloaded:
            LabeledContent("Parakeet v3") {
                Button(ParakeetService.isModelOnDisk ? "Load & Warm Up" : "Download (~460 MB)") {
                    parakeet.downloadAndPrepare()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let state: PermissionState
    let pane: String
    let request: () -> Void

    var body: some View {
        LabeledContent(title) {
            switch state {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .notAsked:
                Button("Allow…", action: request)
                    .buttonStyle(.borderedProminent)
            case .denied:
                Button("Open System Settings") { PermissionsModel.openPane(pane) }
            }
        }
    }
}

enum PermissionState {
    case granted, notAsked, denied
}

@MainActor
final class PermissionsModel: ObservableObject {
    @Published var microphone = PermissionState.notAsked
    @Published var speech = PermissionState.notAsked
    @Published var accessibility = PermissionState.notAsked
    private var askedAccessibility = false

    func refresh() {
        microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        speech = switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        accessibility = AXIsProcessTrusted() ? .granted : (askedAccessibility ? .denied : .notAsked)
    }

    var allGranted: Bool { microphone == .granted && speech == .granted && accessibility == .granted }

    /// Shows the system prompts for anything not yet asked. macOS only lists an app under Privacy after it asks.
    func requestMissing() {
        if microphone == .notAsked { requestMicrophone() }
        if speech == .notAsked { requestSpeech() }
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in self.refresh() }
        }
    }

    func requestSpeech() {
        SFSpeechRecognizer.requestAuthorization { _ in
            Task { @MainActor in self.refresh() }
        }
    }

    /// Adds SmartWispr to the Accessibility list and opens it, so it only needs switching on.
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        askedAccessibility = true
        Self.openPane("Privacy_Accessibility")
        refresh()
    }

    static func openPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Edits the custom words list, saved as JSON under `SettingsKey.replacements`.
private struct CustomWordsEditor: View {
    @AppStorage(SettingsKey.replacements) private var stored = "[]"
    @State private var spoken = ""
    @State private var written = ""

    private var items: [Replacement] { Replacement.decodeList(stored) ?? [] }

    var body: some View {
        ForEach(items) { item in
            HStack {
                Text(item.spoken)
                Image(systemName: "arrow.right").foregroundStyle(.tertiary).font(.caption)
                Text(item.written).foregroundStyle(.secondary)
                Spacer()
                Button {
                    save(items.filter { $0.id != item.id })
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
        }
        HStack {
            TextField("Heard", text: $spoken, prompt: Text("smart whisper"))
                .labelsHidden()
            Image(systemName: "arrow.right").foregroundStyle(.tertiary).font(.caption)
            TextField("Typed", text: $written, prompt: Text("SmartWispr"))
                .labelsHidden()
                .onSubmit(add)
            Button("Add", action: add)
                .disabled(spoken.trimmingCharacters(in: .whitespaces).isEmpty || written.isEmpty)
        }
    }

    private func add() {
        let heard = spoken.trimmingCharacters(in: .whitespaces)
        guard !heard.isEmpty, !written.isEmpty else { return }
        save(items + [Replacement(spoken: heard, written: written)])
        spoken = ""
        written = ""
    }

    private func save(_ list: [Replacement]) {
        stored = Replacement.encodeList(list)
    }
}

extension Color {
    static let smartViolet = Color(red: 0.486, green: 0.302, blue: 0.937)
}
