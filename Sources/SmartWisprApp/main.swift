import AppKit
import SwiftUI

// `SmartWispr --snapshot out.png --state listening|handsfree|transcribing|pasted|copied|error|settings`
// renders one screen to a PNG without starting the app, for checking the design.
let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
    let state = arguments.firstIndex(of: "--state").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } ?? "listening"
    let ok = MainActor.assumeIsolated { Snapshot.render(state: state, to: URL(fileURLWithPath: arguments[index + 1])) }
    exit(ok ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if arguments.contains("--notchmod-engine") {
    let engine = MainActor.assumeIsolated { ModEngine() }
    MainActor.assumeIsolated { engine.run() }
    app.run()
} else if arguments.contains("--demo") {
    let demo = MainActor.assumeIsolated { Demo() }
    MainActor.assumeIsolated { demo.run() }
    app.run()
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.run()
}
