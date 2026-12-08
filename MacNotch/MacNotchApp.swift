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
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { appDelegate.checkForUpdates() }
            }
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

        pendingURLs.forEach(manager.handleURL)
        pendingURLs = []

        let window = createNotchWindow(activityManager: manager)
        self.notchWindow = window
        window.makeKeyAndOrderFront(nil)
        // Keep the island in its own always-on-top space so it never moves or
        // disappears when the Mac locks, unlocks or switches Spaces.
        LockScreenSpace.shared.adopt(window)

        // Updates from GitHub releases: a banner when one is found, and one after updating.
        let updater = Updater.shared
        updater.onUpdateFound = { [weak manager] release in
            manager?.showTransient(.update(version: release.version.description, installed: false), duration: 5)
        }
        if updater.noteLaunch() != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak manager] in
                manager?.showTransient(.update(version: AppVersion.current.description, installed: true), duration: 4)
            }
        }
        updater.start()
        NotificationCenter.default.addObserver(forName: .macNotchShowUpdates, object: nil, queue: .main) { [weak self] note in
            self?.showSettings(page: note.object as? SettingsPage ?? .updates)
        }

        // Opened by the user (Dock, Finder, Launchpad): show the settings. Started at
        // login, or by a macnotch:// link: stay quietly in the notch.
        if !Self.launchedAsLoginItem && !UserDefaults.standard.bool(forKey: "MacNotchQuietLaunch") {
            // A link that launched the app arrives just after this; give it a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, !self.openedByLink else { return }
                self.showSettings()
            }
        }
    }

    private var openedByLink = false
    private var pendingURLs: [URL] = []

    /// macnotch:// links: live activities started by other apps, scripts and Shortcuts.
    func application(_ application: NSApplication, open urls: [URL]) {
        openedByLink = true
        // A link that launches MacNotch arrives before the island is set up.
        guard let activityManager else { pendingURLs += urls; return }
        for url in urls { activityManager.handleURL(url) }
        // Opening a link activates MacNotch; hand the focus straight back.
        if settingsWindow?.isVisible != true { NSApp.hide(nil) }
    }

    /// Clicking MacNotch in the Dock (or opening it again) while it's running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings(page: SettingsPage? = nil) {
        if let page { SettingsNavigation.shared.page = page }
        settingsWindow?.show()
    }

    func checkForUpdates() {
        showSettings(page: .updates)
        Task { await Updater.shared.check(userInitiated: true) }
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
    // Wide enough for the widest banner plus the second activity's bubble on its
    // right (the island stays centred, so both sides grow).
    let bubbleRoom = notchHeight + 4 + NotchContentView.bubbleGap + 30
    let maxPillWidth: CGFloat = max(notchWidth + 160, panel.width + 24, notchWidth + 2 * (105 + bubbleRoom) + 8)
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
