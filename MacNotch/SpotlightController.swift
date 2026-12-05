// SpotlightController.swift
// Keeps the real macOS Spotlight but docks it directly under the notch, and tells
// the island when Spotlight is open so it can stay still meanwhile.
// Moving another app's window uses the Accessibility API (same permission as the
// media keys).

import AppKit
import ApplicationServices
import os

final class SpotlightController {
    /// Called on the main thread when Spotlight opens or closes.
    var onActiveChange: (Bool) -> Void = { _ in }
    private(set) var isActive = false

    /// Gap between the bottom of the notch and the top of Spotlight.
    var gapBelowNotch: CGFloat = 8

    private let log = Logger(subsystem: "com.gng.MacNotch", category: "spotlight")
    private var watchTimer: Timer?
    private var burstTimer: Timer?
    private var burstUntil = Date.distantPast
    private var loggedFrames = Set<String>()

    init() {
        // Slow watch catches Spotlight opened from the menu bar; ⌘Space triggers a fast burst.
        watchTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.check() }
    }

    deinit {
        watchTimer?.invalidate()
        burstTimer?.invalidate()
    }

    /// ⌘Space pressed: Spotlight is about to appear, catch its window immediately.
    func hotkeyPressed() {
        burstUntil = Date().addingTimeInterval(1.2)
        guard burstTimer == nil else { return }
        burstTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.check()
            if Date() > self.burstUntil {
                t.invalidate()
                self.burstTimer = nil
            }
        }
        RunLoop.main.add(burstTimer!, forMode: .common)
    }

    // MARK: - Detection

    private struct SpotlightWindow { let pid: pid_t; let frame: CGRect }

    private var seenOverlays = Set<Int>()
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// On macOS 27 ⌘Space opens "Siri AI" (com.apple.campo) instead of the old
    /// Spotlight process, so both are recognised.
    private static let searchBundles: Set<String> = ["com.apple.Spotlight", "com.apple.campo"]

    private func isSpotlight(owner: String, pid: pid_t) -> Bool {
        if owner.localizedCaseInsensitiveContains("spotlight") { return true }
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        return Self.searchBundles.contains(bundle)
    }

    private func spotlightWindow() -> SpotlightWindow? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        var best: SpotlightWindow?
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1

            // Diagnostics: log every new above-normal window once, so the real
            // Spotlight window can be identified from the log if matching fails.
            if (layer > 0 || isSpotlight(owner: owner, pid: pid)), frame.width > 100, frame.height > 20,
               let number = w[kCGWindowNumber as String] as? Int, !seenOverlays.contains(number) {
                seenOverlays.insert(number)
                let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
                log.notice("Overlay window: owner=\(owner, privacy: .public) bundle=\(bundle, privacy: .public) layer=\(layer) alpha=\(alpha) frame=\(NSStringFromRect(frame), privacy: .public)")
            }

            guard alpha > 0.01, frame.height > 20, frame.width > 100,
                  isSpotlight(owner: owner, pid: pid) else { continue }
            if best == nil || frame.width * frame.height > best!.frame.width * best!.frame.height {
                best = SpotlightWindow(pid: pid, frame: frame)
            }
        }
        return best
    }

    private func check() {
        if let window = spotlightWindow() {
            if !isActive {
                isActive = true
                log.notice("Spotlight opened, window frame \(NSStringFromRect(window.frame), privacy: .public)")
                onActiveChange(true)
            }
            dock(window)
        } else if isActive {
            isActive = false
            log.notice("Spotlight closed")
            onActiveChange(false)
        }
    }

    // MARK: - Docking

    /// The notched screen in global, top-left-origin coordinates (what CG/AX use).
    private func notchedScreenTopLeftFrame() -> (frame: CGRect, notch: CGFloat)? {
        guard let primary = NSScreen.screens.first else { return nil }
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? primary
        let f = screen.frame
        let topLeft = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
        let notch = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : NSStatusBar.system.thickness
        return (topLeft, notch)
    }

    private func dock(_ window: SpotlightWindow) {
        guard let (screen, notch) = notchedScreenTopLeftFrame() else { return }
        // The new Siri/Spotlight draws its bar inside a full-screen overlay; moving
        // that would only shift the whole overlay, so it's left where it is.
        if window.frame.width > screen.width * 0.8 {
            logOnce("fullscreen", "Search is a full-screen overlay (\(Int(window.frame.width))×\(Int(window.frame.height))) – not moved, island paused")
            return
        }
        let target = CGPoint(x: (screen.midX - window.frame.width / 2).rounded(),
                             y: (screen.minY + notch + gapBelowNotch).rounded())
        if abs(window.frame.minX - target.x) < 1 && abs(window.frame.minY - target.y) < 1 { return }

        let app = AXUIElementCreateApplication(window.pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let axWindows = value as? [AXUIElement], !axWindows.isEmpty else {
            logOnce("ax-windows-\(err.rawValue)", "Can't read Spotlight's windows (AX error \(err.rawValue)); Accessibility permission needed")
            return
        }

        // Pick the AX window whose size matches the on-screen one.
        let match = axWindows.min { a, b in
            sizeDistance(a, window.frame.size) < sizeDistance(b, window.frame.size)
        }
        guard let axWindow = match else { return }
        var point = target
        guard let axPoint = AXValueCreate(.cgPoint, &point) else { return }
        let setErr = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, axPoint)
        logOnce("move-\(setErr.rawValue)-\(Int(window.frame.width))x\(Int(window.frame.height))",
                "Docked Spotlight (\(Int(window.frame.width))×\(Int(window.frame.height))) at \(Int(target.x)),\(Int(target.y)): AX result \(setErr.rawValue)")
    }

    private func sizeDistance(_ element: AXUIElement, _ size: CGSize) -> CGFloat {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let v = value, CFGetTypeID(v) == AXValueGetTypeID() else { return .greatestFiniteMagnitude }
        var s = CGSize.zero
        AXValueGetValue(v as! AXValue, .cgSize, &s)
        return abs(s.width - size.width) + abs(s.height - size.height)
    }

    private func logOnce(_ key: String, _ message: String) {
        guard !loggedFrames.contains(key) else { return }
        loggedFrames.insert(key)
        log.notice("\(message, privacy: .public)")
    }
}
