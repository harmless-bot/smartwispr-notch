import ApplicationServices
import AppKit
import Foundation
import SmartWisprCore

/// Watches the focused text field briefly (6 s) after a paste to learn repeated manual
/// corrections locally without polling when idle (0% idle CPU).
final class CorrectionWatcher {
    private var timer: Timer?
    private var deadline: Date = .distantPast
    private var pastedText = ""
    private var targetPID: pid_t = 0
    private var lastCandidate: (spoken: String, written: String)?

    var onCorrection: ((String, String) -> Void)?

    func watch(pastedText: String, targetPID: pid_t) {
        stop()
        let trimmed = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, targetPID > 0, AXIsProcessTrusted() else { return }

        self.pastedText = trimmed
        self.targetPID = targetPID
        self.lastCandidate = nil
        self.deadline = Date().addingTimeInterval(6.0)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.poll()
            }
        }
    }

    func stop() {
        let pending = lastCandidate
        let callback = onCorrection
        timer?.invalidate()
        timer = nil
        lastCandidate = nil
        pastedText = ""
        targetPID = 0
        if let pending, let callback {
            callback(pending.spoken, pending.written)
        }
    }

    private func poll() {
        guard Date() < deadline else {
            stop()
            return
        }
        guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              frontPID == targetPID else {
            stop()
            return
        }
        guard let fieldValue = focusedTextValue(for: targetPID) else { return }
        guard let snippet = matchingSnippet(in: fieldValue, original: pastedText),
              let correction = AdaptiveMemory.extractCorrection(pasted: pastedText, edited: snippet) else {
            return
        }
        lastCandidate = correction
    }

    private func focusedTextValue(for pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef else { return nil }
        let element = focused as! AXUIElement
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           (roleRef as? String) == "AXSecureTextField" {
            return nil
        }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           (subroleRef as? String) == "AXSecureTextField" {
            return nil
        }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let text = valueRef as? String else { return nil }
        return text
    }

    /// Locates the window inside `fieldValue` corresponding to `original` when the field holds extra text.
    private func matchingSnippet(in fieldValue: String, original: String) -> String? {
        let trimmedField = fieldValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedField.count <= original.count + 24 {
            return trimmedField
        }
        // Only compare the trailing portion where dictation most often lands.
        let tailLen = min(trimmedField.count, original.count + 20)
        let start = trimmedField.index(trimmedField.endIndex, offsetBy: -tailLen)
        return String(trimmedField[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
