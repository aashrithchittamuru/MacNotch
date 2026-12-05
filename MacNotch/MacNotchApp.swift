import SwiftUI
import Combine
import AppKit
import IOKit.pwr_mgt
import ServiceManagement
import CoreGraphics

@main
struct MacNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // The real settings window is managed by the app delegate; this only gives
        // the app menu's "Settings…" (⌘,) somewhere to go.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { appDelegate.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var notchWindow: NSWindow?
    private var activityManager: ActivityManager?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lives in the notch, not the Dock (until Settings is open).
        NSApp.setActivationPolicy(.accessory)

        // Create activity manager and window
        let manager = ActivityManager()
        self.activityManager = manager
        settingsWindow = SettingsWindowController(manager: manager)

        let window = createNotchWindow(activityManager: manager)
        self.notchWindow = window
        window.makeKeyAndOrderFront(nil)
        // Keep the island in its own always-on-top space so it never moves or
        // disappears when the Mac locks, unlocks or switches Spaces.
        LockScreenSpace.shared.adopt(window)

        // Opened by the user (Dock, Finder, Launchpad): show the settings. Started at
        // login: stay quietly in the notch.
        if !Self.launchedAsLoginItem && !UserDefaults.standard.bool(forKey: "MacNotchQuietLaunch") {
            showSettings()
        }
    }

    /// Clicking MacNotch in the Dock (or opening it again) while it's running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        settingsWindow?.show()
    }

    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              let prop = event.paramDescriptor(forKeyword: keyAEPropData) else { return false }
        return prop.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

func createNotchWindow(activityManager: ActivityManager) -> NSWindow {
    guard let screen = NSScreen.main else {
        fatalError("No main screen")
    }

    let hasNotch = screen.safeAreaInsets.top > 0
    if !hasNotch {
        print("This app is designed for MacBooks with a notch.")
    }

    let leftArea = screen.auxiliaryTopLeftArea ?? .zero
    let rightArea = screen.auxiliaryTopRightArea ?? .zero
    let notchWidth = screen.frame.width - leftArea.width - rightArea.width
    let notchHeight = leftArea.height

    let initialPillWidth: CGFloat = notchWidth
    let initialPillHeight: CGFloat = notchHeight
    // Big enough for the largest state (the music controls panel).
    let panel = MusicView.panelSize(initialWidth: initialPillWidth, initialHeight: initialPillHeight,
                                    outputRows: MusicView.maxOutputRows)
    let maxPillWidth: CGFloat = max(notchWidth + 160, panel.width + 24)
    let maxPillHeight: CGFloat = max(notchHeight + 40, panel.height + 12)

    let windowWidth = maxPillWidth
    let windowHeight = maxPillHeight

    let x = (screen.frame.width - windowWidth) / 2
    let y = screen.frame.maxY - windowHeight

    let frame = NSRect(x: x, y: y, width: windowWidth, height: windowHeight)

    // Non-activating panel: clicking the island doesn't steal focus from your app.
    let window = NSPanel(
        contentRect: frame,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    window.isFloatingPanel = true
    window.becomesKeyOnlyIfNeeded = true

    // Above the menu bar. (It actually lives in the lock-screen space, see LockScreenSpace.)
    window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = false

    window.collectionBehavior = [
        .canJoinAllSpaces,
        .stationary,
        .ignoresCycle,
        .fullScreenAuxiliary
    ]

    window.hidesOnDeactivate = false
    window.animationBehavior = .none
    window.canHide = false

    let contentView = NotchContentView(initialWidth: initialPillWidth, initialHeight: initialPillHeight)
        .environmentObject(activityManager)
    let hostingView = FirstClickHostingView(rootView: contentView)
    window.contentView = hostingView

    return window
}

/// Lets buttons in the (never-key) notch panel respond to the very first click.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
