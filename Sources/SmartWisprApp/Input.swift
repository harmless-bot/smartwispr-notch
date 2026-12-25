import AppKit
import Carbon.HIToolbox

// MARK: - Paste into the frontmost app

enum Paste {
    static func frontmostAppName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Active App"
    }

    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Copies `text` and presses ⌘V (and Return or Tab when asked). Returns false when Accessibility is off, leaving the text on the clipboard.
    @discardableResult
    static func paste(_ text: String, pressReturn: Bool, pressTab: Bool = false) -> Bool {
        guard !text.isEmpty else { return false }
        copy(text)
        guard AXIsProcessTrusted() else { return false }
        usleep(35_000)
        let source = CGEventSource(stateID: .combinedSessionState)
        post(key: CGKeyCode(kVK_ANSI_V), flags: .maskCommand, source: source)
        if pressReturn {
            // Give Electron/web inputs time to commit the pasted text before Return submits it.
            usleep(75_000)
            post(key: CGKeyCode(kVK_Return), flags: [], source: source)
        } else if pressTab {
            usleep(60_000)
            post(key: CGKeyCode(kVK_Tab), flags: [], source: source)
        }
        return true
    }

    /// Presses Return in the frontmost app (for standalone "enter" / "send it" commands).
    @discardableResult
    static func pressReturn() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        post(key: CGKeyCode(kVK_Return), flags: [], source: source)
        return true
    }

    /// Executes a standalone voice shortcut command in the frontmost app.
    @discardableResult
    static func perform(key: CGKeyCode, flags: CGEventFlags = []) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        post(key: key, flags: flags, source: source)
        return true
    }

    private static func post(key: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

// MARK: - Global shortcuts: hold ⌥ Space to talk, double-tap fn for hands-free, Esc to cancel

final class GlobalHotkeyMonitor {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var isHoldingOptSpace = false
    private var isHandsFreeActive = false
    private var fnWasDown = false
    private var lastFnTapTime: TimeInterval = 0

    var onHoldStart: (() -> Void)?
    var onHoldEnd: (() -> Void)?
    var onHandsFreeToggle: (() -> Void)?
    var onCancel: (() -> Void)?
    /// ⌃⌥V pastes the last dictation again.
    var onPasteLast: (() -> Void)?
    var isDictating: (() -> Bool)?

    private(set) var isRunning = false

    /// Installs the event tap. Fails until Accessibility is granted; call again after that.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<GlobalHotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        self.eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
        return true
    }

    /// Removes the event tap.
    func stop() {
        guard isRunning else { return }
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        if type == .keyDown {
            // Esc cancels active dictation
            if keyCode == 53 && (isHoldingOptSpace || isHandsFreeActive || (isDictating?() == true)) {
                isHoldingOptSpace = false
                isHandsFreeActive = false
                onCancel?()
                return nil
            }

            // Control + Option + V (keyCode 9) pastes the last dictation again.
            if keyCode == 9 && flags.contains(.maskControl) && flags.contains(.maskAlternate) && !flags.contains(.maskCommand) {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onPasteLast?() }
                return nil
            }

            // Option + Space (keyCode 49, Option held, no Cmd/Ctrl)
            let optOnly = flags.contains(.maskAlternate)
                && !flags.contains(.maskCommand)
                && !flags.contains(.maskControl)
            if keyCode == 49 && optOnly {
                if !isHoldingOptSpace {
                    isHoldingOptSpace = true
                    isHandsFreeActive = false
                    onHoldStart?()
                }
                return nil // Swallow non-breaking space
            }
        } else if type == .keyUp {
            if keyCode == 49 && isHoldingOptSpace {
                isHoldingOptSpace = false
                onHoldEnd?()
                return nil
            }
        } else if type == .flagsChanged {
            // Option released while holding Option+Space
            if isHoldingOptSpace && !flags.contains(.maskAlternate) {
                isHoldingOptSpace = false
                onHoldEnd?()
            }

            // Double-tap fn for hands-free
            let fnDown = flags.contains(.maskSecondaryFn)
            if fnDown && !fnWasDown {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastFnTapTime < 0.36 {
                    lastFnTapTime = 0
                    isHandsFreeActive.toggle()
                    onHandsFreeToggle?()
                } else {
                    lastFnTapTime = now
                }
            }
            fnWasDown = fnDown
        }

        return Unmanaged.passUnretained(event)
    }
}
