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
    @AppStorage(SettingsKey.perAppStyle) private var perAppStyle = SmartWisprSettings.defaults.perAppStyle
    @AppStorage(SettingsKey.learnCorrections) private var learnCorrections = SmartWisprSettings.defaults.learnCorrections
    @AppStorage(SettingsKey.inputDeviceUID) private var inputDeviceUID = SmartWisprSettings.defaults.inputDeviceUID
    @AppStorage(SettingsKey.restoreClipboard) private var restoreClipboard = SmartWisprSettings.defaults.restoreClipboard
    @AppStorage(SettingsKey.duckAudio) private var duckAudio = SmartWisprSettings.defaults.duckAudio
    @State private var microphones: [AudioSystem.InputDevice] = []
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmDeleteAll = false
    @State private var learnedCount = 0

    @ObservedObject var permissions: PermissionsModel
    @ObservedObject var parakeet: ParakeetService
    let memoryStore: AdaptiveMemoryStore
    var onClearHistory: () -> Void
    var onShowHistory: () -> Void = {}

    private var selectedEngine: SpeechEngine {
        SpeechEngine(rawValue: engine) ?? .apple
    }

    var body: some View {
        Form {
            Section {
                Picker("Engine", selection: $engine) {
                    ForEach(SpeechEngine.allCases, id: \.rawValue) { choice in
                        Text(choice.title)
                            .tag(choice.rawValue)
                    }
                }
                .onChange(of: engine) { _, value in
                    if let selected = SpeechEngine(rawValue: value) {
                        parakeet.prepareIfCached(for: selected)
                    }
                }

                if selectedEngine.isParakeet {
                    ParakeetStatusRow(engine: selectedEngine, parakeet: parakeet)
                }

                if !parakeet.installedEngines.isEmpty {
                    InstalledModelsSection(
                        selectedEngineRaw: $engine,
                        parakeet: parakeet,
                        confirmDeleteAll: $confirmDeleteAll
                    )
                }
            } header: {
                Text("Speech Model")
            } footer: {
                Text(selectedEngine.summary + (selectedEngine.isParakeet
                     ? " Falls back instantly to Apple On-Device while downloading or if your chosen language isn't covered."
                     : ""))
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
                Picker("Microphone", selection: $inputDeviceUID) {
                    Text("System Default").tag("")
                    ForEach(microphones) { device in
                        Text(device.name).tag(device.uid)
                    }
                    // Keep a chosen mic that's unplugged right now, so the choice isn't lost.
                    if !inputDeviceUID.isEmpty, !microphones.contains(where: { $0.uid == inputDeviceUID }) {
                        Text("Disconnected microphone").tag(inputDeviceUID)
                    }
                }
                .onAppear { microphones = AudioSystem.inputDevices() }
                Toggle("Paste into the active app", isOn: $autoPaste)
                Toggle("Keep my clipboard after pasting", isOn: $restoreClipboard)
                    .disabled(!autoPaste)
                Toggle("Lower other audio while dictating", isOn: $duckAudio)
                Picker("Cleanup", selection: $cleanup) {
                    ForEach(CleanupMode.allCases, id: \.rawValue) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                Toggle("Voice commands", isOn: $voiceCommands)
                Toggle("Adapt style per app", isOn: $perAppStyle)
                Toggle("Learn from my edits (on-device)", isOn: $learnCorrections)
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
                Text("Light cleanup removes “um” and “uh” and fixes spacing; Smart also ends sentences with a period. Voice commands: “comma”, “period”, “new line”, “new paragraph”, “scratch that”, “enter” / “send it”.")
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
                if learnedCount > 0 {
                    LabeledContent("Auto-learned corrections", value: "\(learnedCount)")
                    Button("Clear Learned Corrections", role: .destructive) {
                        memoryStore.clear()
                        learnedCount = 0
                    }
                }
            } header: {
                Text("Custom words")
            } footer: {
                Text("Custom words and repeated corrections boost Parakeet's decoder directly and replace heard → typed text locally.")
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
                HStack {
                    Button("Open History…", action: onShowHistory)
                    Spacer()
                    Button("Clear History", role: .destructive, action: onClearHistory)
                }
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
        .frame(width: 480, height: 800)
        .onAppear {
            permissions.refresh()
            parakeet.refreshStatus(for: selectedEngine)
            learnedCount = memoryStore.items.count
        }
        .alert("Delete all downloaded models?", isPresented: $confirmDeleteAll) {
            Button("Delete All", role: .destructive) {
                parakeet.deleteAllModels()
                if selectedEngine.isParakeet {
                    engine = SpeechEngine.apple.rawValue
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees \(formatBytes(parakeet.totalDiskBytes)) and switches back to Apple On-Device. You can re-download any model later.")
        }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in permissions.refresh() }
    }
}

private struct ParakeetStatusRow: View {
    let engine: SpeechEngine
    @ObservedObject var parakeet: ParakeetService

    var body: some View {
        switch parakeet.status {
        case .ready(let loaded) where loaded == engine:
            LabeledContent(engine.shortTitle) {
                HStack(spacing: 8) {
                    Label(parakeet.lastLatencyMs.map { "Ready · \($0) ms" } ?? "Ready on Neural Engine", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Remove", role: .destructive) {
                        parakeet.deleteModel(for: engine)
                    }
                    .controlSize(.small)
                }
            }
        case .loading:
            LabeledContent(engine.shortTitle) {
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
                    Button("Cancel") { parakeet.cancelLoadOrDownload() }
                        .controlSize(.small)
                }
                ProgressView(value: fraction)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2)
                HStack(spacing: 8) {
                    Button("Retry Download") { parakeet.downloadAndPrepare(for: engine) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    if parakeet.installedSizes[engine] != nil {
                        Button("Delete", role: .destructive) { parakeet.deleteModel(for: engine) }
                            .controlSize(.small)
                    }
                }
            }
        default:
            let onDisk = ParakeetService.isModelOnDisk(for: engine)
            let supported = ParakeetService.isSupportedOnCurrentOS(engine)
            LabeledContent(engine.shortTitle) {
                HStack(spacing: 8) {
                    Button(onDisk ? "Load & Warm Up" : "Download (\(engine.sizeLabel))") {
                        parakeet.downloadAndPrepare(for: engine)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!supported)
                    if parakeet.installedSizes[engine] != nil {
                        Button("Delete", role: .destructive) {
                            parakeet.deleteModel(for: engine)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct InstalledModelsSection: View {
    @Binding var selectedEngineRaw: String
    @ObservedObject var parakeet: ParakeetService
    @Binding var confirmDeleteAll: Bool

    var body: some View {
        DisclosureGroup("Installed Models (\(formatBytes(parakeet.totalDiskBytes)))") {
            ForEach(parakeet.installedEngines, id: \.rawValue) { item in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.shortTitle).font(.subheadline)
                        Text(formatBytes(parakeet.installedSizes[item] ?? 0))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selectedEngineRaw == item.rawValue && parakeet.isReady(for: item) {
                        Text("Active")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    } else {
                        Button("Use") {
                            selectedEngineRaw = item.rawValue
                            parakeet.prepareIfCached(for: item)
                        }
                        .controlSize(.small)
                    }
                    Button {
                        parakeet.deleteModel(for: item)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .help("Delete \(item.shortTitle)")
                }
                .padding(.vertical, 2)
            }
            if parakeet.installedEngines.count >= 2 {
                HStack {
                    Spacer()
                    Button("Delete All Models…", role: .destructive) {
                        confirmDeleteAll = true
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
        }
    }
}

private func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
