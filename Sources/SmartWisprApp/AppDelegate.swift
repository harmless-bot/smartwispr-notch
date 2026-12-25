import AppKit
import SmartWisprCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let overlay = LiveNotchOverlayController()
    private let parakeet = ParakeetService()
    private let memoryStore = AdaptiveMemoryStore()
    private lazy var engine = DictationEngine(overlay: overlay, parakeet: parakeet, memoryStore: memoryStore)
    private let hotkeys = GlobalHotkeyMonitor()
    private let history = HistoryStore()
    private lazy var historyModel = HistoryModel(store: history)
    private var historyWindow: NSWindow?
    private let permissions = PermissionsModel()

    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var hotkeyRetry: Timer?
    private var isDictating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlay.state.onStop = { [weak self] in self?.engine.stop() }
        overlay.state.onCancel = { [weak self] in self?.engine.cancel() }
        overlay.state.onTap = { [weak self] in self?.engine.start(handsFree: true) }
        overlay.state.onRecall = { [weak self] text in self?.pasteText(text) }
        refreshHistoryViews()

        engine.onActiveChange = { [weak self] active in
            self?.isDictating = active
            self?.updateStatusIcon()
        }
        engine.onFinished = { [weak self] record in
            guard let self, SmartWisprSettings.load().keepHistory else { return }
            self.history.add(record)
            self.refreshHistoryViews()
        }

        hotkeys.isDictating = { [weak self] in self?.engine.active ?? false }
        hotkeys.onHoldStart = { [weak self] in self?.engine.start(handsFree: false) }
        hotkeys.onHoldEnd = { [weak self] in self?.engine.stop() }
        hotkeys.onHandsFreeToggle = { [weak self] in self?.engine.toggleHandsFree() }
        hotkeys.onCancel = { [weak self] in self?.engine.cancel() }
        hotkeys.onPasteLast = { [weak self] in
            guard let self, let last = self.history.records.first else { return }
            self.pasteText(last.text, delay: 0.05)
        }

        setUpStatusItem()
        applySettings()
        let initialEngine = SmartWisprSettings.load().engine
        if initialEngine.isParakeet {
            parakeet.prepareIfCached(for: initialEngine)
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
        permissions.refresh()
        startHotkeys()
        if !permissions.allGranted {
            showSettings()
            permissions.requestMissing()
            if permissions.accessibility != .granted { requestAccessibilityPrompt() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioSystem.restoreVolume()
    }

    private func refreshHistoryViews() {
        overlay.state.wordsToday = history.wordsToday()
        overlay.state.recent = history.records.prefix(3).map(\.text)
        historyModel.changed()
    }

    /// Pastes into the app you're using (the notch and menu never take focus), or copies without Accessibility.
    private func pasteText(_ text: String, delay: TimeInterval = 0.25) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let clipboard = SmartWisprSettings.load().restoreClipboard ? ClipboardSnapshot.take() : nil
            if Paste.paste(text, pressReturn: false) {
                if let clipboard {
                    let changeCount = NSPasteboard.general.changeCount
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { clipboard.restore(ifUnchangedSince: changeCount) }
                }
                self.overlay.flashPasted(text: text)
            } else {
                Paste.copy(text)
            }
        }
    }

    @objc func showHistory() {
        if historyWindow == nil {
            let view = HistoryView(model: historyModel) { [weak self] text in
                // Step out of the way so the paste goes to the app you were in before.
                NSApp.hide(nil)
                self?.pasteText(text, delay: 0.4)
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "SmartWispr History"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 580, height: 560))
            window.center()
            historyWindow = window
        }
        historyModel.changed()
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    private func applySettings() {
        overlay.setKeepVisible(SmartWisprSettings.load().keepNotchVisible)
    }

    // MARK: Shortcuts

    private func startHotkeys() {
        if hotkeys.start() { return }
        // The event tap needs Accessibility. Retry quietly until it is granted.
        hotkeyRetry?.invalidate()
        hotkeyRetry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                if self.hotkeys.start() {
                    timer.invalidate()
                    self.permissions.refresh()
                }
            }
        }
    }

    private func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusIcon() {
        let name = isDictating ? "waveform.circle.fill" : "waveform"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "SmartWispr")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        permissions.refresh()

        let header = NSMenuItem(title: "SmartWispr · \(history.wordsToday().formatted()) words today", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        var stats: [String] = []
        if let wpm = history.averageWPM() { stats.append("\(wpm) wpm") }
        let streak = history.streakDays()
        if streak > 0 { stats.append(streak == 1 ? "1-day streak" : "\(streak)-day streak") }
        let selected = SmartWisprSettings.load().engine
        if selected.isParakeet, parakeet.isReady(for: selected) {
            stats.append(parakeet.lastLatencyMs.map { "\(selected.shortTitle) · \($0) ms" } ?? "\(selected.shortTitle) ready")
        }
        if !stats.isEmpty {
            let line = NSMenuItem(title: stats.joined(separator: " · "), action: nil, keyEquivalent: "")
            line.isEnabled = false
            line.image = NSImage(systemSymbolName: "flame.fill", accessibilityDescription: nil)
            menu.addItem(line)
        }
        menu.addItem(.separator())

        let dictate = NSMenuItem(title: isDictating ? "Stop Dictation" : "Start Dictation (hands-free)",
                                 action: #selector(toggleDictation), keyEquivalent: "")
        dictate.target = self
        menu.addItem(dictate)
        if let last = history.records.first {
            let again = NSMenuItem(title: "Paste Last Dictation", action: #selector(pasteLast), keyEquivalent: "")
            again.target = self
            again.representedObject = last.text
            menu.addItem(again)
        }
        let hint = NSMenuItem(title: "Hold ⌥ Space to talk · double-tap fn for hands-free", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        if !permissions.allGranted {
            menu.addItem(.separator())
            let missing = NSMenuItem(title: "Permissions needed…", action: #selector(showSettings), keyEquivalent: "")
            missing.target = self
            missing.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            menu.addItem(missing)
        }

        let recent = history.records.prefix(5)
        if !recent.isEmpty {
            menu.addItem(.separator())
            let title = NSMenuItem(title: "Recent — click to copy", action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)
            for record in recent {
                let preview = record.text.count > 48 ? String(record.text.prefix(47)) + "…" : record.text
                let item = NSMenuItem(title: preview.replacingOccurrences(of: "\n", with: " "), action: #selector(copyRecord(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = record.text
                item.toolTip = record.text
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let historyItem = NSMenuItem(title: "History…", action: #selector(showHistory), keyEquivalent: "y")
        historyItem.target = self
        menu.addItem(historyItem)
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Quit SmartWispr", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleDictation() {
        engine.toggleHandsFree()
    }

    @objc private func pasteLast(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        // pasteText waits a moment, so the menu closes and the paste lands in the app you were using.
        pasteText(text)
    }

    @objc private func copyRecord(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        Paste.copy(text)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(permissions: permissions, parakeet: parakeet, memoryStore: memoryStore) { [weak self] in
                guard let self else { return }
                self.history.clear()
                self.refreshHistoryViews()
            } onShowHistory: { [weak self] in
                self?.showHistory()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "SmartWispr Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        permissions.refresh()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
