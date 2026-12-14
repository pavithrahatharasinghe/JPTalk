import SwiftUI
import AppKit

@main
struct JPTalkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Small icon in the menu bar
        MenuBarExtra("JPTalk", systemImage: "captions.bubble") {
            MenuContent(store: CaptionStore.shared)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        OverlayController.shared.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        OverlayController.shared.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        CaptionStore.shared.saveTranscript()
    }
}

struct MenuContent: View {
    @ObservedObject var store: CaptionStore

    var body: some View {
        Button(store.isRunning ? "Stop listening" : "Start listening") { store.toggle() }
        Button(store.overlayVisible ? "Hide captions" : "Show captions") { OverlayController.shared.toggle() }
        Divider()
        Button("Save transcript") { store.saveTranscript() }
        Button("Open transcripts folder") { store.openTranscriptsFolder() }
        Button("Settings…") { SettingsWindowController.shared.show() }
        Divider()
        Button("Quit JPTalk") { NSApp.terminate(nil) }
    }
}

// MARK: - Floating caption window

/// A panel that floats above every app, on every desktop, even over full-screen slides.
final class CaptionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class OverlayController {
    static let shared = OverlayController()
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            panel = makePanel()
        }
        panel?.orderFrontRegardless()
        CaptionStore.shared.overlayVisible = true
    }

    func hide() {
        panel?.orderOut(nil)
        CaptionStore.shared.overlayVisible = false
    }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    private func makePanel() -> NSPanel {
        // A normal Mac window with the standard buttons, kept above other apps
        let panel = CaptionPanel(
            contentRect: NSRect(x: 200, y: 120, width: 640, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "JPTalk"
        panel.titleVisibility = .visible
        panel.titlebarAppearsTransparent = false

        // Start/Stop, translation bubble and ⋯ menu in the title bar (clickable there)
        let controls = NSHostingView(rootView: TitlebarControls(store: CaptionStore.shared))
        controls.frame = NSRect(x: 0, y: 0, width: 230, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = controls
        accessory.layoutAttribute = .trailing
        panel.addTitlebarAccessoryViewController(accessory)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false   // move it by the title bar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 420, height: 200)
        panel.contentView = NSHostingView(rootView: OverlayView(store: CaptionStore.shared))
        panel.setFrameAutosaveName("JPTalkWindow")
        return panel
    }
}

// MARK: - Settings window

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 760),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "JPTalk Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(store: CaptionStore.shared))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
