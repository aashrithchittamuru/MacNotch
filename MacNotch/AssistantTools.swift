// AssistantTools.swift
// What the notch assistant can actually do on the Mac – the Siri-style actions
// the on-device model calls as tools. Each returns a short sentence the model
// uses to confirm (or explain why it couldn't).

import AppKit
import CoreWLAN
import EventKit
import FoundationModels
import IOKit.ps
import SwiftUI

enum AssistantTools {
    static var all: [any Tool] {
        [MusicTool(), PlayTool(), SetLevelTool(), ToggleTool(), OpenAppTool(), QuitAppTool(),
         OpenSettingsTool(), TimerTool(), StopwatchTool(), ReminderTool(), InfoTool(), WebTool(), ShortcutTool(),
         SystemActionTool()]
    }
}

// MARK: - Main-actor glue

enum AssistantBridge {
    static weak var manager: ActivityManager?

    // Music

    static func music(_ action: String) -> String {
        guard let m = manager, m.nowPlaying != nil else { return "No music app is playing anything." }
        switch action.lowercased() {
        case let a where a.contains("next") || a.contains("skip"): m.nextTrack(); return "Skipped to the next track."
        case let a where a.contains("prev") || a.contains("back"): m.previousTrack(); return "Went back a track."
        case let a where a.contains("pause") || a.contains("stop"):
            if m.isPlaying { m.togglePlayPause() }
            return "Paused."
        default:
            if !m.isPlaying { m.togglePlayPause() }
            return "Playing."
        }
    }

    nonisolated static func play(_ query: String) async -> String {
        let source = """
        tell application "Music"
            set found to (search library playlist 1 for "\(escape(query))")
            if found is {} then return ""
            play item 1 of found
            return (name of item 1 of found) & " by " & (artist of item 1 of found)
        end tell
        """
        let result = await runAppleScript(source)
        return result.isEmpty ? "Nothing matching \"\(query)\" is in the music library." : "Playing \(result)."
    }

    // Levels & toggles

    static func setLevel(_ setting: String, _ percent: Int) -> String {
        let p = max(0, min(100, percent))
        switch setting {
        case "brightness":
            return DisplayBrightness.set(Float(p) / 100) ? "Brightness set to \(p)%." : "Couldn't change the brightness."
        case "mute":
            SystemAudio.setMuted(true); return "Sound muted."
        case "unmute":
            SystemAudio.setMuted(false); return "Sound unmuted."
        default:
            manager?.setSystemVolume(Float(p) / 100)
            return "Volume set to \(p)%."
        }
    }

    static func toggle(_ setting: String, _ on: Bool) async -> String {
        switch setting {
        case "wifi":
            guard let wifi = CWWiFiClient.shared().interface() else { return "This Mac has no Wi-Fi." }
            do { try wifi.setPower(on); return "Wi-Fi turned \(on ? "on" : "off")." }
            catch { return "Couldn't change Wi-Fi." }
        case "bluetooth":
            guard Bluetooth.setPower(on) else { return "Couldn't change Bluetooth." }
            return "Bluetooth turned \(on ? "on" : "off")."
        case "darkMode":
            _ = await runAppleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)")
            return "\(on ? "Dark" : "Light") mode is on."
        default:
            return "I can't change \(setting)."
        }
    }

    // Apps & Settings

    static func openApp(_ name: String) -> String {
        guard let url = findApp(name) else { return "Couldn't find an app called \(name)." }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return "Opened \(url.deletingPathExtension().lastPathComponent)."
    }

    static func quitApp(_ name: String) -> String {
        let wanted = normalized(name)
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        guard let app = apps.first(where: { normalized($0.localizedName ?? "") == wanted })
                ?? apps.first(where: { normalized($0.localizedName ?? "").contains(wanted) }) else {
            return "\(name) isn't running."
        }
        app.terminate()
        return "Quit \(app.localizedName ?? name)."
    }

    static let settingsPages: [String: String] = [
        "main": "",
        "wifi": "com.apple.wifi-settings-extension",
        "bluetooth": "com.apple.BluetoothSettings",
        "network": "com.apple.Network-Settings.extension",
        "vpn": "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension",
        "battery": "com.apple.Battery-Settings.extension",
        "displays": "com.apple.Displays-Settings.extension",
        "sound": "com.apple.Sound-Settings.extension",
        "notifications": "com.apple.Notifications-Settings.extension",
        "focus": "com.apple.Focus-Settings.extension",
        "general": "com.apple.systempreferences.GeneralSettings",
        "about": "com.apple.SystemProfiler.AboutExtension",
        "softwareUpdate": "com.apple.Software-Update-Settings.extension",
        "storage": "com.apple.settings.Storage",
        "appearance": "com.apple.Appearance-Settings.extension",
        "wallpaper": "com.apple.Wallpaper-Settings.extension",
        "privacy": "com.apple.settings.PrivacySecurity.extension",
        "accessibility": "com.apple.Accessibility-Settings.extension",
        "keyboard": "com.apple.Keyboard-Settings.extension",
        "trackpad": "com.apple.Trackpad-Settings.extension",
        "mouse": "com.apple.Mouse-Settings.extension",
        "users": "com.apple.Users-Groups-Settings.extension",
        "appleAccount": "com.apple.systempreferences.AppleIDSettings",
        "controlCenter": "com.apple.ControlCenter-Settings.extension",
        "desktopAndDock": "com.apple.Desktop-Settings.extension",
        "lockScreen": "com.apple.Lock-Screen-Settings.extension",
        "screenTime": "com.apple.Screen-Time-Settings.extension",
        "siri": "com.apple.Siri-Settings.extension",
        "spotlight": "com.apple.Spotlight-Settings.extension",
        "printers": "com.apple.Print-Scan-Settings.extension",
        "loginItems": "com.apple.LoginItems-Settings.extension",
        "touchID": "com.apple.Touch-ID-Settings.extension",
        "dateTime": "com.apple.Date-Time-Settings.extension",
        "sharing": "com.apple.Sharing-Settings.extension",
        "timeMachine": "com.apple.Time-Machine-Settings.extension",
        "internetAccounts": "com.apple.Internet-Accounts-Settings.extension",
        "language": "com.apple.Localization-Settings.extension",
        "headphones": "com.apple.HeadphoneSettings",
    ]

    static func openSettings(_ page: String) -> String {
        let id = settingsPages[page] ?? ""
        let url = URL(string: id.isEmpty ? "x-apple.systempreferences:" : "x-apple.systempreferences:\(id)")!
        NSWorkspace.shared.open(url)
        return id.isEmpty ? "Opened System Settings." : "Opened \(page) settings."
    }

    // Timers

    private struct RunningTimer {
        let id: String
        let label: String
        /// The whole length, for the ring.
        let total: TimeInterval
        /// Running: when it ends.
        var ends: Date?
        /// Paused: the time left.
        var remaining: TimeInterval?
        var timer: Timer?
    }

    private static var timers: [RunningTimer] = []

    static func setTimer(_ seconds: Int, _ label: String) -> String {
        if seconds <= 0 {
            let n = timers.count
            for t in timers { t.timer?.invalidate(); manager?.endLive(t.id) }
            timers.removeAll()
            return n == 0 ? "There are no timers running." : "Cancelled \(n == 1 ? "the timer" : "\(n) timers")."
        }
        let name = label.isEmpty ? "Timer" : label.capitalized
        let item = RunningTimer(id: "timer:" + UUID().uuidString, label: name, total: TimeInterval(seconds))
        timers.append(item)
        run(item.id, for: TimeInterval(seconds))
        return "\(name) set for \(duration(seconds))."
    }

    /// Starts (or resumes) a timer's countdown and shows it in the island.
    private static func run(_ id: String, for seconds: TimeInterval) {
        guard let i = timers.firstIndex(where: { $0.id == id }) else { return }
        let name = timers[i].label
        let ends = Date().addingTimeInterval(seconds)
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                timers.removeAll { $0.id == id }
                manager?.endLive(id)
                for i in 0..<3 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.2) { NSSound(named: "Glass")?.play() }
                }
                manager?.announce(name, "\(name) is done.")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        timers[i].timer = timer
        timers[i].ends = ends
        timers[i].remaining = nil
        manager?.upsertLive(LiveItem(id: id, style: .timer, title: name, icon: "timer", tint: .orange,
                                     started: ends.addingTimeInterval(-timers[i].total), ends: ends))
    }

    /// The pause / play button in the timer's large view.
    static func toggleTimer(id: String) {
        guard let i = timers.firstIndex(where: { $0.id == id }) else { return }
        if let remaining = timers[i].remaining {
            run(id, for: remaining)
        } else if let ends = timers[i].ends {
            let remaining = max(0, ends.timeIntervalSinceNow)
            timers[i].timer?.invalidate()
            timers[i].timer = nil
            timers[i].ends = nil
            timers[i].remaining = remaining
            let anchor = Date(timeIntervalSinceReferenceDate: 0)
            manager?.upsertLive(LiveItem(id: id, style: .timer, title: timers[i].label, icon: "timer", tint: .orange,
                                         started: anchor, ends: anchor.addingTimeInterval(timers[i].total),
                                         paused: remaining))
        }
    }

    /// The ✕ in the timer's large view.
    static func cancelTimer(id: String) {
        timers.filter { $0.id == id }.forEach { $0.timer?.invalidate() }
        timers.removeAll { $0.id == id }
        manager?.endLive(id)
    }

    // Stopwatch

    /// Running since (with `stopwatchOffset` from before a pause), or paused.
    private static var stopwatchStart: Date?
    private static var stopwatchOffset: TimeInterval = 0
    private static var stopwatchOn = false
    private static var stopwatchLaps = 0

    private static var stopwatchElapsed: TimeInterval {
        stopwatchOffset + (stopwatchStart.map { Date().timeIntervalSince($0) } ?? 0)
    }

    static func stopwatch(start: Bool) -> String {
        if start {
            if stopwatchStart != nil {
                return "The stopwatch is already running (\(duration(Int(stopwatchElapsed))))."
            }
            if !stopwatchOn { stopwatchOffset = 0; stopwatchLaps = 0 }
            stopwatchOn = true
            stopwatchStart = Date()
            showStopwatch()
            return "Stopwatch started."
        }
        guard stopwatchOn else { return "The stopwatch isn't running." }
        let total = stopwatchElapsed
        stopwatchOn = false
        stopwatchStart = nil
        stopwatchOffset = 0
        stopwatchLaps = 0
        manager?.endLive("stopwatch")
        return "Stopped the stopwatch at \(duration(Int(total)))."
    }

    /// The pause / play button in the stopwatch's large view.
    static func toggleStopwatch() {
        guard stopwatchOn else { return }
        if stopwatchStart != nil {
            stopwatchOffset = stopwatchElapsed
            stopwatchStart = nil
        } else {
            stopwatchStart = Date()
        }
        showStopwatch()
    }

    /// The lap button: starts the next lap.
    static func lapStopwatch() {
        guard stopwatchOn, stopwatchStart != nil else { return }
        stopwatchLaps += 1
        showStopwatch()
    }

    private static func showStopwatch() {
        let anchor = Date(timeIntervalSinceReferenceDate: 0)
        var item = LiveItem(id: "stopwatch", style: .stopwatch, title: "Stopwatch", icon: "stopwatch", tint: .orange)
        item.subtitle = stopwatchLaps > 0 ? "Lap \(stopwatchLaps + 1)" : ""
        if let start = stopwatchStart {
            item.started = start.addingTimeInterval(-stopwatchOffset)
        } else {
            item.started = anchor
            item.paused = stopwatchOffset
        }
        manager?.upsertLive(item)
    }

    static func timersInfo() -> String {
        guard !timers.isEmpty else { return "No timers are running." }
        return timers.map { t in
            let left = t.remaining ?? t.ends.map { $0.timeIntervalSinceNow } ?? 0
            return "\(t.label): \(duration(Int(left.rounded()))) left\(t.remaining != nil ? " (paused)" : "")"
        }
        .joined(separator: "; ")
    }

    private static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour\(h == 1 ? "" : "s")") }
        if m > 0 { parts.append("\(m) minute\(m == 1 ? "" : "s")") }
        if s > 0 || parts.isEmpty { parts.append("\(s) second\(s == 1 ? "" : "s")") }
        return parts.joined(separator: " ")
    }

    // Reminders & calendar

    private static let eventStore = EKEventStore()

    static func addReminder(_ title: String, minutesFromNow: Int) async -> String {
        guard (try? await eventStore.requestFullAccessToReminders()) == true else {
            return "MacNotch needs access to Reminders (System Settings › Privacy & Security › Reminders)."
        }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title
        reminder.calendar = eventStore.defaultCalendarForNewReminders()
        var when = ""
        if minutesFromNow > 0 {
            let due = Date().addingTimeInterval(TimeInterval(minutesFromNow * 60))
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
            when = " for " + due.formatted(date: .omitted, time: .shortened)
        }
        do {
            try eventStore.save(reminder, commit: true)
            return "Reminder added\(when): \(title)."
        } catch {
            return "Couldn't save the reminder."
        }
    }

    static func calendarToday() async -> String {
        guard (try? await eventStore.requestFullAccessToEvents()) == true else {
            return "MacNotch needs access to Calendars (System Settings › Privacy & Security › Calendars)."
        }
        let start = Date()
        let end = Calendar.current.startOfDay(for: start).addingTimeInterval(86_400)
        let events = eventStore.events(matching: eventStore.predicateForEvents(withStart: start, end: end, calendars: nil))
        guard !events.isEmpty else { return "Nothing else on the calendar today." }
        return events.prefix(5).map {
            $0.isAllDay ? "\($0.title ?? "Event") (all day)"
                        : "\($0.title ?? "Event") at \($0.startDate.formatted(date: .omitted, time: .shortened))"
        }.joined(separator: "; ")
    }

    // Info

    static func info(_ topic: String) async -> String {
        switch topic {
        case "battery":
            guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                  let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
                  let first = list.first,
                  let d = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue() as? [String: Any] else {
                return "This Mac has no battery."
            }
            let pct = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let ac = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return "Battery is at \(pct)%\(charging ? " and charging" : ac ? ", plugged in" : "")."
        case "wifi":
            guard let wifi = CWWiFiClient.shared().interface() else { return "This Mac has no Wi-Fi." }
            guard wifi.powerOn() else { return "Wi-Fi is off." }
            if let ssid = wifi.ssid() { return "Wi-Fi is on, connected to \(ssid)." }
            return "Wi-Fi is on."
        case "bluetooth":
            return Bluetooth.isOn.map { "Bluetooth is \($0 ? "on" : "off")." } ?? "Couldn't read Bluetooth."
        case "storage":
            let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
            let free = Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
            let total = Double(values?.volumeTotalCapacity ?? 0) / 1e9
            return String(format: "%.0f GB free of %.0f GB.", free, total)
        case "nowPlaying":
            guard let m = manager, let np = m.nowPlaying else { return "Nothing is playing." }
            return "\(m.isPlaying ? "Playing" : "Paused"): \(np.title) by \(np.artist)."
        case "volume":
            return SystemAudio.isMuted ? "Sound is muted." : "Volume is at \(Int((SystemAudio.volume ?? 0) * 100))%."
        case "brightness":
            return DisplayBrightness.get().map { "Brightness is at \(Int($0 * 100))%." } ?? "Couldn't read brightness."
        case "calendar":
            return await calendarToday()
        case "timers":
            return timersInfo()
        default:
            return "I don't know about \(topic)."
        }
    }

    // Web, Shortcuts, system

    static func web(_ query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespaces)
        let looksLikeSite = !q.contains(" ") && q.contains(".")
        let url: URL?
        if looksLikeSite {
            url = URL(string: q.hasPrefix("http") ? q : "https://\(q)")
        } else {
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            url = c.url
        }
        guard let url else { return "Couldn't open that." }
        NSWorkspace.shared.open(url)
        return looksLikeSite ? "Opened \(q)." : "Searched the web for \(q)."
    }

    nonisolated static func runShortcut(_ name: String) async -> String {
        let list = await runProcess("/usr/bin/shortcuts", ["list"]).output
            .split(separator: "\n").map(String.init)
        let wanted = name.lowercased()
        guard let match = list.first(where: { $0.lowercased() == wanted })
                ?? list.first(where: { $0.lowercased().contains(wanted) }) else {
            return "There's no shortcut called \(name)."
        }
        let result = await runProcess("/usr/bin/shortcuts", ["run", match])
        return result.status == 0 ? "Ran the \(match) shortcut." : "The \(match) shortcut failed."
    }

    static func systemAction(_ action: String) async -> String {
        switch action {
        case "lock":
            // Give the island a moment to show the confirmation first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { LoginSession.lock() }
            return "Locking the screen."
        case "displaySleep":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                Task { _ = await runProcess("/usr/bin/pmset", ["displaysleepnow"]) }
            }
            return "Turning the display off."
        case "sleep":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Task { _ = await runProcess("/usr/bin/pmset", ["sleepnow"]) }
            }
            return "Putting the Mac to sleep."
        case "screenshot":
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"),
                                               configuration: NSWorkspace.OpenConfiguration(),
                                               completionHandler: nil)
            return "Opened the screenshot tool."
        default:
            return "I can't do \(action)."
        }
    }

    // Helpers

    private static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ".app", with: "").filter { $0.isLetter || $0.isNumber }
    }

    private static func findApp(_ name: String) -> URL? {
        let wanted = normalized(name)
        if wanted == "settings" || wanted == "systemsettings" || wanted == "systempreferences" {
            return URL(fileURLWithPath: "/System/Applications/System Settings.app")
        }
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                    "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var partial: URL?
        for dir in dirs {
            for app in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where app.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(app)
                let base = normalized(String(app.dropLast(4)))
                if base == wanted { return url }
                if partial == nil && base.contains(wanted) { partial = url }
            }
        }
        return partial
    }

    nonisolated private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    nonisolated static func runAppleScript(_ source: String) async -> String {
        await Task.detached {
            var error: NSDictionary?
            return NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue ?? ""
        }.value
    }

    nonisolated static func runProcess(_ path: String, _ args: [String]) async -> (status: Int32, output: String) {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            do { try p.run() } catch { return (-1, "") }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

// MARK: - Private system calls

/// Bluetooth power via IOBluetooth's (private) preference functions.
enum Bluetooth {
    private typealias SetFn = @convention(c) (Int32) -> Void
    private typealias GetFn = @convention(c) () -> Int32
    private static let lib = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)
    private static let setFn = lib.flatMap { dlsym($0, "IOBluetoothPreferenceSetControllerPowerState") }
        .map { unsafeBitCast($0, to: SetFn.self) }
    private static let getFn = lib.flatMap { dlsym($0, "IOBluetoothPreferenceGetControllerPowerState") }
        .map { unsafeBitCast($0, to: GetFn.self) }

    static var isOn: Bool? { getFn.map { $0() != 0 } }

    static func setPower(_ on: Bool) -> Bool {
        guard let setFn else { return false }
        setFn(on ? 1 : 0)
        return true
    }
}

/// Lock the screen right away (private login framework).
enum LoginSession {
    private typealias LockFn = @convention(c) () -> Int32
    static func lock() {
        if let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(lib, "SACLockScreenImmediate") {
            _ = unsafeBitCast(sym, to: LockFn.self)()
        }
    }
}

// MARK: - Tools

nonisolated struct MusicTool: Tool {
    let name = "controlMusic"
    let description = "Play, pause, skip or go back in the music that's playing."
    @Generable nonisolated struct Arguments {
        @Guide(description: "What to do", .anyOf(["play", "pause", "next", "previous"]))
        var action: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.music(arguments.action)
    }
}

nonisolated struct PlayTool: Tool {
    let name = "playMusic"
    let description = "Find a song, album or artist in the music library and play it."
    @Generable nonisolated struct Arguments {
        @Guide(description: "Song, album or artist to search for")
        var query: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.play(arguments.query)
    }
}

nonisolated struct SetLevelTool: Tool {
    let name = "setLevel"
    let description = "Set the volume or screen brightness to a percentage, or mute / unmute the sound."
    @Generable nonisolated struct Arguments {
        @Guide(description: "What to change", .anyOf(["volume", "brightness", "mute", "unmute"]))
        var setting: String
        @Guide(description: "Level from 0 to 100 (ignored for mute / unmute)", .range(0...100))
        var percent: Int
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.setLevel(arguments.setting, arguments.percent)
    }
}

nonisolated struct ToggleTool: Tool {
    let name = "toggleSetting"
    let description = "Turn Wi-Fi, Bluetooth or dark mode on or off."
    @Generable nonisolated struct Arguments {
        @Guide(description: "Which setting", .anyOf(["wifi", "bluetooth", "darkMode"]))
        var setting: String
        @Guide(description: "true to turn on, false to turn off")
        var on: Bool
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.toggle(arguments.setting, arguments.on)
    }
}

nonisolated struct OpenAppTool: Tool {
    let name = "openApp"
    let description = "Open (launch) an application by name."
    @Generable nonisolated struct Arguments {
        @Guide(description: "The app's name, e.g. Safari")
        var name: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.openApp(arguments.name)
    }
}

nonisolated struct QuitAppTool: Tool {
    let name = "quitApp"
    let description = "Quit (close) a running application by name."
    @Generable nonisolated struct Arguments {
        @Guide(description: "The app's name, e.g. Safari")
        var name: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.quitApp(arguments.name)
    }
}

nonisolated struct OpenSettingsTool: Tool {
    let name = "openSettings"
    let description = "Open System Settings, optionally at a specific page such as Wi-Fi or Bluetooth."
    @Generable nonisolated struct Arguments {
        @Guide(description: "Settings page; main opens System Settings itself",
               .anyOf(["main", "wifi", "bluetooth", "network", "vpn", "battery", "displays", "sound",
                       "notifications", "focus", "general", "about", "softwareUpdate", "storage", "appearance",
                       "wallpaper", "privacy", "accessibility", "keyboard", "trackpad", "mouse", "users",
                       "appleAccount", "controlCenter", "desktopAndDock", "lockScreen", "screenTime", "siri",
                       "spotlight", "printers", "loginItems", "touchID", "dateTime", "sharing", "timeMachine",
                       "internetAccounts", "language", "headphones"]))
        var page: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.openSettings(arguments.page)
    }
}

nonisolated struct TimerTool: Tool {
    let name = "setTimer"
    let description = "Start a countdown timer, or cancel all timers by passing 0 seconds."
    @Generable nonisolated struct Arguments {
        @Guide(description: "Total length in seconds (e.g. 300 for five minutes); 0 cancels timers")
        var seconds: Int
        @Guide(description: "Optional short name, e.g. pasta; empty if none")
        var label: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.setTimer(arguments.seconds, arguments.label)
    }
}

nonisolated struct StopwatchTool: Tool {
    let name = "stopwatch"
    let description = "Start or stop the stopwatch, which counts up in the notch."
    @Generable nonisolated struct Arguments {
        @Guide(description: "start or stop", .anyOf(["start", "stop"]))
        var action: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.stopwatch(start: arguments.action.lowercased() != "stop")
    }
}

nonisolated struct ReminderTool: Tool {
    let name = "addReminder"
    let description = "Add a reminder to the Reminders app, optionally due a number of minutes from now."
    @Generable nonisolated struct Arguments {
        @Guide(description: "What to be reminded about")
        var title: String
        @Guide(description: "Minutes from now until it's due (work it out from the current time); 0 for no time")
        var minutesFromNow: Int
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.addReminder(arguments.title, minutesFromNow: arguments.minutesFromNow)
    }
}

nonisolated struct InfoTool: Tool {
    let name = "getInfo"
    let description = "Look up the Mac's current status: battery, Wi-Fi, Bluetooth, storage, what's playing, volume, brightness, today's calendar or running timers."
    @Generable nonisolated struct Arguments {
        @Guide(description: "What to look up",
               .anyOf(["battery", "wifi", "bluetooth", "storage", "nowPlaying", "volume", "brightness",
                       "calendar", "timers"]))
        var topic: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.info(arguments.topic)
    }
}

nonisolated struct WebTool: Tool {
    let name = "openWeb"
    let description = "Open a website, or search the web in the browser."
    @Generable nonisolated struct Arguments {
        @Guide(description: "A website address like apple.com, or search words")
        var query: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.web(arguments.query)
    }
}

nonisolated struct ShortcutTool: Tool {
    let name = "runShortcut"
    let description = "Run one of the user's Shortcuts by name."
    @Generable nonisolated struct Arguments {
        @Guide(description: "The shortcut's name")
        var name: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.runShortcut(arguments.name)
    }
}

nonisolated struct SystemActionTool: Tool {
    let name = "systemAction"
    let description = "Lock the screen, turn the display off, put the Mac to sleep, or take a screenshot."
    @Generable nonisolated struct Arguments {
        @Guide(description: "What to do", .anyOf(["lock", "displaySleep", "sleep", "screenshot"]))
        var action: String
    }
    @concurrent func call(arguments: Arguments) async throws -> String {
        await AssistantBridge.systemAction(arguments.action)
    }
}
