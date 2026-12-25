import Foundation

/// Shows dictation as a live activity inside SmartNotch's own notch, through SmartNotch's local
/// extension server (JSON-RPC over a WebSocket on 127.0.0.1:9020). Used only by the notchmod engine.
@MainActor
final class NotchActivity {
    enum Look {
        case listening(text: String, duration: Double)
        case polishing(text: String)
        case pasted(app: String, words: Int)
        case copied(words: Int)
        case error(String)
    }

    private let bundleID = "com.smartwispr.notchmod"
    private let activityID = "smartwispr.dictation"
    private var task: URLSessionWebSocketTask?
    private var authorized = false
    private var presented = false
    private var nextID = 0
    private var dismissWork: DispatchWorkItem?
    private var lastSent = Date.distantPast
    private var pending: Look?
    private var throttle: DispatchWorkItem?

    private let violet: [String: Any] = ["red": 0.545, "green": 0.361, "blue": 0.965, "alpha": 1.0]
    private let pink: [String: Any] = ["red": 0.925, "green": 0.282, "blue": 0.6, "alpha": 1.0]
    private let cyan: [String: Any] = ["red": 0.133, "green": 0.827, "blue": 0.933, "alpha": 1.0]
    private let green: [String: Any] = ["red": 0.204, "green": 0.827, "blue": 0.6, "alpha": 1.0]
    private let orange: [String: Any] = ["red": 0.984, "green": 0.573, "blue": 0.235, "alpha": 1.0]

    func connect() {
        task?.cancel(with: .goingAway, reason: nil)
        authorized = false
        presented = false
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:9020")!)
        self.task = task
        task.resume()
        listen(task)
        call("atoll.requestAuthorization", ["bundleIdentifier": bundleID])
    }

    /// Shows or updates the activity. Live text updates are limited to about four a second.
    func show(_ look: Look) {
        dismissWork?.cancel()
        if case .listening = look, presented, Date().timeIntervalSince(lastSent) < 0.25 {
            pending = look
            if throttle == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.throttle = nil
                    if let next = self.pending { self.pending = nil; self.send(next) }
                }
                throttle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
            return
        }
        pending = nil
        send(look)
        switch look {
        case .pasted, .copied: dismiss(after: 1.8)
        case .error: dismiss(after: 3.5)
        default: break
        }
    }

    func dismiss(after delay: TimeInterval = 0) {
        dismissWork?.cancel()
        throttle?.cancel()
        throttle = nil
        pending = nil
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.presented else { return }
            self.presented = false
            self.call("atoll.dismissLiveActivity", ["bundleIdentifier": self.bundleID, "activityID": self.activityID])
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func send(_ look: Look) {
        if task == nil || task?.state != .running { connect() }
        lastSent = Date()
        let descriptor = descriptor(for: look)
        presented = true
        // Present again rather than update: SmartNotch replaces the activity in place and, unlike update,
        // refreshes the notch's peek with the new words and time.
        call("atoll.presentLiveActivity", ["bundleIdentifier": bundleID, "descriptor": descriptor])
    }

    private func descriptor(for look: Look) -> [String: Any] {
        var icon = "mic.fill"
        var title = "Listening"
        var subtitle: String?
        var accent = violet
        var trailing: [String: Any] = ["type": "spectrum", "color": pink]
        let font: [String: Any] = ["size": 12, "weight": "semibold", "design": "rounded", "isMonospacedDigit": true]

        switch look {
        case .listening(let text, let duration):
            title = text.isEmpty ? "Listening" : tail(text)
            subtitle = clock(duration)
        case .polishing(let text):
            icon = "sparkles"
            accent = cyan
            title = text.isEmpty ? "Polishing" : tail(text)
            trailing = ["type": "text", "text": "Polishing", "font": font, "color": cyan]
        case .pasted(let app, let words):
            icon = "checkmark.circle.fill"
            accent = green
            title = app.isEmpty ? "Pasted" : "Pasted into \(app)"
            subtitle = "\(words) words"
            trailing = ["type": "text", "text": "\(words) words", "font": font, "color": green]
        case .copied(let words):
            icon = "doc.on.clipboard.fill"
            accent = green
            title = "Copied"
            subtitle = "\(words) words"
            trailing = ["type": "text", "text": "\(words) words", "font": font, "color": green]
        case .error(let message):
            icon = "exclamationmark.circle.fill"
            accent = orange
            title = message
            trailing = ["type": "text", "text": "Error", "font": font, "color": orange]
        }

        var descriptor: [String: Any] = [
            "id": activityID,
            "bundleIdentifier": bundleID,
            "priority": "critical",
            "title": title,
            "leadingIcon": ["type": "symbol", "name": icon, "size": 14, "weight": "semibold"],
            "trailingContent": trailing,
            "accentColor": accent,
            "progress": 0,
            "allowsMusicCoexistence": false,
            "metadata": ["source": "SmartWispr"],
            "centerTextStyle": "inline",
            // The sneak peek is drawn inside SmartNotch's notch even while its microphone indicator holds
            // the closed pill, so it is what carries the live words.
            "sneakPeekConfig": ["enabled": true, "duration": 3.0, "style": "standard", "showOnUpdate": true],
            "sneakPeekTitle": title,
        ]
        if let subtitle {
            descriptor["subtitle"] = subtitle
            descriptor["sneakPeekSubtitle"] = subtitle
        }
        return descriptor
    }

    /// The last few words, so the newest speech is what fits in the notch.
    private func tail(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard flat.count > 46 else { return flat }
        return "…" + flat.suffix(45)
    }

    private func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func call(_ method: String, _ params: [String: Any]) {
        guard let task else { return }
        nextID += 1
        let request: [String: Any] = ["jsonrpc": "2.0", "id": String(nextID), "method": method, "params": params]
        guard let data = try? JSONSerialization.data(withJSONObject: request), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            // SmartNotch isn't running or restarted: reconnect on the next update.
            Task { @MainActor in self?.task = nil; self?.presented = false }
        }
    }

    private func listen(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case .success(.string(let text)):
                    if text.contains("\"authorized\":true") { self.authorized = true }
                    // SmartNotch dismissed the activity itself (for example after a timeout).
                    if text.contains("activityDidDismiss") || text.contains("LiveActivityDismiss") { self.presented = false }
                    self.listen(task)
                case .success:
                    self.listen(task)
                case .failure:
                    self.task = nil
                    self.presented = false
                }
            }
        }
    }
}
