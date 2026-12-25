import AppKit
import SmartWisprCore
import SwiftUI

/// Renders the notch or Settings to a PNG for design checks (`--snapshot`).
@MainActor
enum Snapshot {
    static func render(state name: String, to url: URL) -> Bool {
        let view: AnyView
        let size: CGSize
        if name == "settings" {
            return renderAppKit(SettingsView(permissions: PermissionsModel(), parakeet: ParakeetService(), memoryStore: AdaptiveMemoryStore(), onClearHistory: {}), to: url)
        } else {
            let state = LiveNotchState()
            state.notchWidth = 186
            state.notchHeight = 32
            state.bands = [0.35, 0.62, 0.9, 1.0, 0.78, 0.5, 0.3]
            state.duration = 4
            state.wordsToday = 1284
            state.recent = ["Can we push the design review to Thursday?", "Remind me to send the invoice tomorrow morning.", "Looks great, ship it."]
            state.level = 0.6
            switch name {
            case "idle":
                state.phase = .idle
            case "idle-hover":
                state.phase = .idle
                state.isHovering = true
            case "handsfree":
                state.phase = .listening
                state.isHandsFree = true
                state.confirmed = "Hey Sam, the build is ready and I'll"
                state.provisional = "share the link"
            case "transcribing":
                state.phase = .transcribing
                state.confirmed = "Hey Sam, the build is ready and I'll share the link."
            case "pasted":
                state.phase = .pasted(words: 11, app: "Slack", sendReturn: false)
            case "copied":
                state.phase = .copied(words: 11)
            case "error":
                state.phase = .error("Turn on Microphone access for SmartWispr in System Settings.")
            default:
                state.phase = .listening
            }
            view = AnyView(
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.32), Color(red: 0.36, green: 0.18, blue: 0.52)], startPoint: .top, endPoint: .bottom)
                    // Stand-in for the hardware notch.
                    UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                        .fill(.black)
                        .frame(width: 186, height: 32)
                    LiveNotchOverlayView(state: state)
                }
            )
            size = CGSize(width: 520, height: 240)
        }

        return write(renderImage(view, size: size), to: url)
    }

    private static func renderImage(_ view: AnyView, size: CGSize) -> NSImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
        renderer.scale = 2
        return renderer.nsImage
    }

    /// Native controls (Form, Toggle, Picker) only draw through a real hosting view.
    private static func renderAppKit<V: View>(_ view: V, to url: URL) -> Bool {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return false }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let image = NSImage(size: hosting.bounds.size)
        image.addRepresentation(rep)
        return write(image, to: url)
    }

    private static func write(_ image: NSImage?, to url: URL) -> Bool {
        guard let image,
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url)
            return true
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return false
        }
    }
}
