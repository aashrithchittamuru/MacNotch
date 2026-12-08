// LiveActivities.swift
// Everything that can run in the island for a while next to (or instead of) music:
// timers and the stopwatch, apps using the microphone (calls and recordings),
// activities other apps and scripts start through the macnotch:// API, plus the
// short device banners (headphones, displays, AirDrop).

import AppKit
import SwiftUI
import CoreAudio
import CoreMediaIO
import os

// MARK: - Models

/// A long-running activity. Several can run at once: the newest (or the one you
/// picked) is the island, the next one rides along as a small bubble on its right.
struct LiveItem: Equatable, Identifiable {
    enum Style: String, Equatable { case timer, stopwatch, recording, call, custom }

    let id: String
    var style: Style
    var title: String
    var subtitle: String = ""
    /// SF Symbol shown when there's no app icon.
    var icon: String
    var tint: Color
    var started = Date()
    /// Counts down to this (timers, ETAs).
    var ends: Date?
    /// 0…1, for deliveries, downloads, workouts…
    var progress: Double?
    /// Short text for the right-hand side of the compact island ("8 min", "2–1").
    var trailing: String?
    /// The app opened by a tap (calls, recordings, third-party activities).
    var bundleID: String?
    var url: URL?
    var pid: pid_t?
    /// A call with the camera on.
    var video = false
    /// Last time an outside app updated it (stale ones are cleaned up).
    var updated = Date()
    /// Started from outside MacNotch (URL scheme / notification).
    var external = false
    /// Paused: the time left (timer) or the time so far (stopwatch), frozen.
    var paused: TimeInterval?

    /// Timers and the stopwatch keep their own symbol, even when they come from Clock.
    var appIcon: NSImage? {
        guard style != .timer, style != .stopwatch else { return nil }
        return bundleID.flatMap(AppIcons.icon(for:))
    }

    /// The moment the clock shows: now, or the moment it was paused.
    func clockDate(_ date: Date) -> Date {
        guard let paused else { return date }
        if style == .timer, let ends { return ends.addingTimeInterval(-paused) }
        return started.addingTimeInterval(paused)
    }

    /// "4:05" or "1:02:03".
    static func clockText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// A short banner: something connected, or a file arrived.
struct DeviceEvent: Equatable {
    enum Kind: Equatable { case audio, display, airDrop }
    struct Battery: Equatable { let label: String; let percent: Int }

    let id: String
    var kind: Kind
    var title: String
    var subtitle: String
    var icon: String
    var batteries: [Battery] = []
    var fileURL: URL?
}

enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }

    static func name(for bundleID: String, pid: pid_t?) -> String {
        if let pid, let name = NSRunningApplication(processIdentifier: pid)?.localizedName { return name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// Opens (or brings forward) an app.
    static func open(bundleID: String?, pid: pid_t?) {
        if let pid, let app = NSRunningApplication(processIdentifier: pid) {
            app.unhide()
            app.activate()
            return
        }
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Microphone & camera

/// Polls (once a second, off the main thread) which apps are using the microphone and
/// whether any camera is on. Reading these needs no permission.
final class PrivacyMonitor {
    struct App: Hashable { let pid: pid_t; let bundleID: String }
    struct Snapshot: Equatable {
        var micApps: Set<App> = []
        var cameraOn = false
    }

    var onChange: ((Snapshot) -> Void)?
    private let queue = DispatchQueue(label: "MacNotch.privacy", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var last = Snapshot()

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in
            let snap = Snapshot(micApps: Self.micApps(), cameraOn: Self.cameraOn())
            DispatchQueue.main.async {
                guard let self, snap != self.last else { return }
                self.last = snap
                self.onChange?(snap)
            }
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if last != Snapshot() {
            last = Snapshot()
            onChange?(last)
        }
    }

    private nonisolated static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Processes with audio input running (Core Audio process objects, macOS 14+).
    nonisolated static func micApps() -> Set<App> {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddress = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &size, &ids) == noErr else { return [] }

        var apps: Set<App> = []
        for id in ids {
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = address(kAudioProcessPropertyIsRunningInput)
            guard AudioObjectGetPropertyData(id, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                  running != 0 else { continue }

            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = address(kAudioProcessPropertyPID)
            AudioObjectGetPropertyData(id, &pidAddress, 0, nil, &pidSize, &pid)

            var bundle: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bundleAddress = address(kAudioProcessPropertyBundleID)
            let status = AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &bundleSize, &bundle)
            let bundleID = status == noErr ? (bundle?.takeRetainedValue() as String? ?? "") : ""
            apps.insert(App(pid: pid, bundleID: bundleID))
        }
        return apps
    }

    /// Whether any camera is streaming to any app.
    nonisolated static func cameraOn() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == 0 else { return false }

        for device in devices {
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var running: UInt32 = 0
            var runningUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &runningAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size),
                                         &runningUsed, &running) == 0, running != 0 {
                return true
            }
        }
        return false
    }

    /// Apps whose microphone use means you're on a call.
    static let callApps: Set<String> = [
        "com.apple.FaceTime", "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp", "desktop.WhatsApp",
        "com.skype.skype", "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp",
        "ru.keepcoder.Telegram", "com.apple.TelephonyUtilities", "org.whispersystems.signal-desktop",
    ]

    /// Microphone input mute on the current input device, where the device supports it.
    static var inputMuted: Bool? {
        guard let device = defaultInputDevice else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    static func setInputMuted(_ muted: Bool) {
        guard let device = defaultInputDevice else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private static var defaultInputDevice: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }
}

// MARK: - Headphones, speakers & displays

/// Notices audio devices (AirPods, Beats, Bluetooth speakers, AirPlay) and displays
/// (monitors, AirPlay / Sidecar mirroring) connecting after launch.
final class DeviceMonitor {
    var onEvent: ((DeviceEvent) -> Void)?
    var onBatteries: ((String, [DeviceEvent.Battery]) -> Void)?

    private var knownAudio: Set<String> = []
    private var knownDisplays: Set<CGDirectDisplayID> = []
    private var audioListener: AudioObjectPropertyListenerBlock?
    private var screenObserver: NSObjectProtocol?
    private let log = Logger(subsystem: "com.gng.MacNotch", category: "devices")

    func start() {
        knownAudio = Set(Self.audioDevices().map(\.uid))
        knownDisplays = Set(Self.onlineDisplays())

        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { self?.audioDevicesChanged() }
        }
        audioListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Give a mirrored / AirPlay display a moment to settle.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.displaysChanged() }
        }
    }

    // Audio

    struct AudioDevice { let id: AudioDeviceID; let uid: String; let name: String; let transport: UInt32 }

    private func audioDevicesChanged() {
        let devices = Self.audioDevices()
        let current = Set(devices.map(\.uid))
        defer { knownAudio = current }
        for device in devices where !knownAudio.contains(device.uid) {
            let wireless = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                            kAudioDeviceTransportTypeAirPlay].contains(device.transport)
            guard wireless, Self.hasOutput(device.id) else { continue }
            log.notice("Audio device connected: \(device.name, privacy: .public)")
            let airPlay = device.transport == kAudioDeviceTransportTypeAirPlay
            onEvent?(DeviceEvent(id: "audio:" + device.uid, kind: .audio, title: device.name,
                                 subtitle: airPlay ? "AirPlay" : "Connected",
                                 icon: airPlay ? "airplayaudio" : Self.icon(forAudioName: device.name)))
            if !airPlay { fetchBatteries(name: device.name, id: "audio:" + device.uid) }
        }
    }

    static func icon(forAudioName name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpods.max" }
        if n.contains("airpods pro") { return "airpods.pro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("beats") { return "beats.headphones" }
        if n.contains("homepod") { return "homepod.fill" }
        if n.contains("buds") { return "earbuds" }
        if n.contains("speaker") || n.contains("soundlink") || n.contains("echo") || n.contains("boom") { return "hifispeaker.fill" }
        return "headphones"
    }

    /// AirPods and Beats report their batteries to the Bluetooth stack a moment after
    /// connecting; `system_profiler` lists them. Runs in the background.
    private func fetchBatteries(name: String, id: String) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) { [weak self] in
            let batteries = Self.readBatteries(deviceName: name)
            guard !batteries.isEmpty else { return }
            DispatchQueue.main.async { self?.onBatteries?(id, batteries) }
        }
    }

    nonisolated static func readBatteries(deviceName: String) -> [DeviceEvent.Battery] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        for block in blocks {
            for device in block["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in device where name == deviceName {
                    guard let info = value as? [String: Any] else { continue }
                    var batteries: [DeviceEvent.Battery] = []
                    for (key, label) in [("device_batteryLevelLeft", "L"), ("device_batteryLevelRight", "R"),
                                         ("device_batteryLevelCase", "Case"), ("device_batteryLevelMain", "")] {
                        if let text = info[key] as? String, let percent = Int(text.filter(\.isNumber)) {
                            batteries.append(DeviceEvent.Battery(label: label, percent: percent))
                        }
                    }
                    return batteries
                }
            }
        }
        return []
    }

    static func audioDevices() -> [AudioDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            var transport: UInt32 = 0
            var tSize = UInt32(MemoryLayout<UInt32>.size)
            var tAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                      mScope: kAudioObjectPropertyScopeGlobal,
                                                      mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(id, &tAddress, 0, nil, &tSize, &transport)
            return AudioDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Audio Device",
                               transport: transport)
        }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    // Displays

    private func displaysChanged() {
        let online = Self.onlineDisplays()
        defer { knownDisplays = Set(online) }
        for display in online where !knownDisplays.contains(display) && CGDisplayIsBuiltin(display) == 0 {
            let name = NSScreen.screens.first { $0.displayID == display }?.localizedName
            let mirrored = CGDisplayIsInMirrorSet(display) != 0
            let lower = (name ?? "").lowercased()
            let sidecar = lower.contains("ipad")
            let airPlay = name == nil || lower.contains("tv") || lower.contains("airplay")
            log.notice("Display connected: \(name ?? "unnamed", privacy: .public) mirrored=\(mirrored)")
            onEvent?(DeviceEvent(
                id: "display:\(display)", kind: .display,
                title: name ?? "Screen Mirroring",
                subtitle: sidecar ? "Sidecar" : (mirrored ? "Mirroring" : "Connected"),
                icon: sidecar ? "ipad.landscape" : (airPlay ? "airplayvideo" : "display")))
        }
    }

    static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

// MARK: - AirDrop

/// Watches Downloads for files that arrive by AirDrop (they're quarantined by
/// `sharingd`). Optional, because macOS asks for access to the Downloads folder.
final class AirDropWatcher {
    var onFile: ((URL) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var pending: DispatchWorkItem?
    private let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")

    var isRunning: Bool { source != nil }

    func start() {
        guard source == nil else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        known = Set(contents().map(\.path))
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleScan() }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private func contents() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles])) ?? []
    }

    /// Waits for the folder to go quiet (the transfer finished) before looking.
    private func scheduleScan() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func scan() {
        let items = contents()
        for url in items where !known.contains(url.path) {
            if Self.cameByAirDrop(url) { onFile?(url) }
        }
        known = Set(items.map(\.path))
    }

    static func cameByAirDrop(_ url: URL) -> Bool {
        let size = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)
        guard size > 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, "com.apple.quarantine", &buffer, size, 0, 0) == size else { return false }
        let value = String(decoding: buffer, as: UTF8.self).lowercased()
        return value.contains("sharingd") || value.contains("airdrop")
    }
}

// MARK: - Clock app

/// Timers and the stopwatch of the Clock app (also what Siri sets), read from
/// mobiletimerd's preferences once a second. A running timer is stored with its
/// end date, a paused one with the time left; the stopwatch with its start date
/// and the time it had before.
final class ClockMonitor {
    struct ClockTimer: Equatable {
        let id: String
        var title: String
        var duration: TimeInterval
        /// Running: when it ends.
        var ends: Date?
        /// Paused: the time left.
        var remaining: TimeInterval?
        var modified: Date?
    }
    struct Stopwatch: Equatable {
        /// Running since, with `offset` seconds before that.
        var started: Date?
        var offset: TimeInterval
        var laps = 0
    }
    struct Snapshot: Equatable {
        var timers: [ClockTimer] = []
        var stopwatch: Stopwatch?
    }

    var onChange: ((Snapshot) -> Void)?
    private var source: DispatchSourceTimer?
    private var last: Snapshot?
    private let queue = DispatchQueue(label: "com.gng.MacNotch.clock", qos: .utility)

    func start() {
        guard source == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in
            let snap = Self.read()
            DispatchQueue.main.async {
                guard let self, self.source != nil, snap != self.last else { return }
                self.last = snap
                self.onChange?(snap)
            }
        }
        source = t
        t.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        last = nil
    }

    /// Reads again right away (after pressing one of Clock's buttons).
    func refresh() {
        guard let source else { return }
        for delay in [0.15, 0.5] {
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                let snap = Self.read()
                DispatchQueue.main.async {
                    guard let self, self.source === source, snap != self.last else { return }
                    self.last = snap
                    self.onChange?(snap)
                }
            }
        }
    }

    nonisolated static func read() -> Snapshot {
        let domain = "com.apple.mobiletimerd" as CFString
        CFPreferencesAppSynchronize(domain)
        var snap = Snapshot()
        if let box = CFPreferencesCopyAppValue("MTTimers" as CFString, domain) as? [String: Any],
           let list = box["MTTimers"] as? [[String: Any]] {
            for entry in list {
                guard let t = entry["$MTTimer"] as? [String: Any],
                      let id = t["MTTimerID"] as? String,
                      let state = t["MTTimerState"] as? Int, state != 1 else { continue }   // 1: not running
                let fire = t["MTTimerFireTime"] as? [String: Any]
                let date = (fire?["$MTTimerDate"] as? [String: Any])?["MTTimerTimeDate"] as? Date
                let left = (fire?["$MTTimerTimeInterval"] as? [String: Any])?["MTTimerTimeInterval"] as? Double
                var title = (t["MTTimerTitle"] as? String) ?? ""
                if title == "CURRENT_TIMER" { title = "" }
                var item = ClockTimer(id: id, title: title, duration: (t["MTTimerDuration"] as? Double) ?? 0,
                                      modified: t["MTTimerLastModifiedDate"] as? Date)
                if state == 2 {                         // paused
                    item.remaining = left ?? date.map { max(0, $0.timeIntervalSinceNow) }
                } else if let date {                    // running (3) or ringing
                    item.ends = date
                } else if let left {
                    item.remaining = left
                } else { continue }
                snap.timers.append(item)
            }
        }
        if let box = CFPreferencesCopyAppValue("MTStopwatches" as CFString, domain) as? [String: Any],
           let s = (box["MTStopwatches"] as? [[String: Any]])?.first?["$MTStopwatch"] as? [String: Any] {
            let state = s["MTStopwatchState"] as? Int ?? 0
            // The current lap's time so far, plus the laps before it.
            let offset = (s["MTStopwatchOffset"] as? Double ?? 0)
                + (s["MTStopwatchPreviousLapsTotalInterval"] as? Double ?? 0)
            let laps = (s["MTStopwatchLaps"] as? [Any])?.count ?? 0
            if state == 2, let started = s["MTStopwatchStartDate"] as? Date {
                snap.stopwatch = Stopwatch(started: started, offset: offset, laps: laps)
            } else if offset > 0.05 {
                snap.stopwatch = Stopwatch(started: nil, offset: offset, laps: laps)   // stopped, not reset
            }
        }
        return snap
    }
}

/// Presses Clock's own buttons through Accessibility, in the background: Clock's
/// timer service only talks to Apple's apps, so this is the way to pause, resume
/// or lap from the island. The buttons are found by where they are (not by their
/// titles), so it works in any language.
enum ClockControl {
    enum Action {
        /// Pause or resume the timer that has about this much time left.
        case toggleTimer(remaining: TimeInterval)
        case toggleStopwatch
        case lap
    }

    static let bundleID = "com.apple.clock"

    static func perform(_ action: Action, completion: @escaping (Bool) -> Void) {
        guard AXIsProcessTrusted() else { completion(false); return }
        withClockWindow { pid in
            guard let pid else { completion(false); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = press(action, pid: pid)
                DispatchQueue.main.async { completion(ok) }
            }
        }
    }

    /// Clock's pid once it has a window, launching it (hidden, in the background) if needed.
    private static func withClockWindow(attempt: Int = 0, _ done: @escaping (pid_t?) -> Void) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           hasWindow(app.processIdentifier) {
            done(app.processIdentifier)
            return
        }
        guard attempt < 15 else { done(nil); return }
        if attempt == 0, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { withClockWindow(attempt: attempt + 1, done) }
    }

    private static func hasWindow(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return !(children(app, kAXWindowsAttribute)).isEmpty
    }

    // MARK: Accessibility

    private struct Node {
        let element: AXUIElement
        let role: String
        let subrole: String
        let frame: CGRect
        var text: String
    }

    nonisolated private static func press(_ action: Action, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let windows = children(app, kAXWindowsAttribute)
        guard let window = windows.first(where: { string($0, kAXSubroleAttribute) == kAXStandardWindowSubrole })
                ?? windows.first else { return false }

        // The toolbar's segments: World Clock, Alarms, Stopwatch, Timers.
        let wantStopwatch: Bool
        if case .toggleTimer = action { wantStopwatch = false } else { wantStopwatch = true }
        var nodes = collect(window)
        let segments = nodes.filter { $0.role == kAXRadioButtonRole }.sorted { $0.frame.minX < $1.frame.minX }
        if segments.count >= 4 {
            let tab = segments[wantStopwatch ? 2 : 3]
            if (value(tab.element) as? Int) != 1 {
                AXUIElementPerformAction(tab.element, kAXPressAction as CFString)
                usleep(450_000)
                nodes = collect(window)
            }
        }
        let toolbarBottom = nodes.filter { $0.role == kAXToolbarRole }.map(\.frame.maxY).max() ?? 0
        let buttons = nodes.filter {
            $0.role == kAXButtonRole && $0.subrole.isEmpty && $0.frame.minY > toolbarBottom && $0.frame.width > 4
        }

        switch action {
        case .toggleStopwatch, .lap:
            // The bottom row: Lap / Reset on the left, Start / Stop on the right.
            guard let bottom = buttons.map(\.frame.minY).max() else { return false }
            let row = buttons.filter { abs($0.frame.minY - bottom) < 6 }.sorted { $0.frame.minX < $1.frame.minX }
            guard row.count >= 2 else { return false }
            let target = { if case .lap = action { return row[0] } else { return row[row.count - 1] } }()
            return AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success

        case .toggleTimer(let remaining):
            // Running and paused timers are the rows above "Recents" in the sidebar,
            // each with its time and a pause / play button.
            guard let windowFrame = frame(window) else { return false }
            let sidebarEdge = windowFrame.minX + windowFrame.width * 0.42
            let recents = nodes.filter { $0.role == kAXHeadingRole && $0.frame.minX < sidebarEdge }
                .map(\.frame.minY).min() ?? .greatestFiniteMagnitude
            let rows = buttons.filter { $0.frame.maxX < sidebarEdge && $0.frame.midY < recents }
            guard !rows.isEmpty else { return false }
            let texts = nodes.filter { $0.role == kAXStaticTextRole && $0.frame.minX < sidebarEdge }
            func timeLeft(_ button: Node) -> TimeInterval? {
                texts.filter { $0.frame.minY <= button.frame.midY && $0.frame.maxY >= button.frame.midY }
                    .lazy.compactMap { seconds(in: $0.text) }.first
            }
            let target = rows.min { a, b in
                abs((timeLeft(a) ?? .infinity) - remaining) < abs((timeLeft(b) ?? .infinity) - remaining)
            }!
            if rows.count > 1, let left = timeLeft(target), abs(left - remaining) > 5 { return false }
            return AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success
        }
    }

    /// "2:49:13" or "00:58" → seconds.
    nonisolated private static func seconds(in text: String) -> TimeInterval? {
        guard let match = text.firstMatch(of: /(\d{1,2}):(\d{2})(?::(\d{2}))?/) else { return nil }
        let a = Double(match.1) ?? 0, b = Double(match.2) ?? 0
        if let c = match.3.flatMap({ Double($0) }) { return a * 3600 + b * 60 + c }
        return a * 60 + b
    }

    nonisolated private static func collect(_ root: AXUIElement) -> [Node] {
        var out: [Node] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 30, out.count < 3000 else { return }
            let role = string(element, kAXRoleAttribute) ?? ""
            if let f = frame(element) {
                let text = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
                    .compactMap { string(element, $0) }.joined(separator: " ")
                out.append(Node(element: element, role: role, subrole: string(element, kAXSubroleAttribute) ?? "",
                                frame: f, text: text))
            }
            for child in children(element, kAXChildrenAttribute) { walk(child, depth: depth + 1) }
        }
        walk(root, depth: 0)
        return out
    }

    nonisolated private static func children(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return [] }
        return (ref as? [AXUIElement]) ?? []
    }

    nonisolated private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    nonisolated private static func value(_ element: AXUIElement) -> Any? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref) == .success else { return nil }
        return ref
    }

    nonisolated private static func frame(_ element: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
}

// MARK: - Developer API

/// Lets other apps, scripts and Shortcuts run their own live activities:
///
///     open -g "macnotch://activity?id=pizza&title=Pizza&subtitle=On%20its%20way&icon=bicycle&color=orange&minutes=12"
///     open -g "macnotch://activity?id=pizza&progress=0.8&trailing=2%20min"
///     open -g "macnotch://activity/end?id=pizza"
///
/// or the same keys as the userInfo of the distributed notification
/// `com.gng.MacNotch.activity` (plus `"action": "end"` to finish one).
enum LiveActivityAPI {
    static let notificationName = Notification.Name("com.gng.MacNotch.activity")
    static let maxExternal = 6

    enum Request {
        case upsert(id: String, fields: [String: String])
        case end(id: String)
        case endAll
    }

    static func request(from url: URL) -> Request? {
        guard url.scheme?.lowercased() == "macnotch",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // macnotch://activity/end?id=…  or  macnotch://activity?action=end&id=…
        var fields: [String: String] = [:]
        for item in comps.queryItems ?? [] { if let v = item.value { fields[item.name.lowercased()] = v } }
        let path = ((url.host ?? "") + url.path).lowercased()
        guard path.hasPrefix("activity") else { return nil }
        if path.hasSuffix("/end") { fields["action"] = "end" }
        if path.hasSuffix("/endall") { fields["action"] = "endall" }
        return request(from: fields)
    }

    static func request(from userInfo: [AnyHashable: Any]?) -> Request? {
        var fields: [String: String] = [:]
        for (key, value) in userInfo ?? [:] {
            guard let key = key as? String else { continue }
            fields[key.lowercased()] = "\(value)"
        }
        return request(from: fields)
    }

    private static func request(from fields: [String: String]) -> Request? {
        let action = fields["action"]?.lowercased() ?? "update"
        if action == "endall" { return .endAll }
        guard let id = fields["id"]?.trimmingCharacters(in: .whitespaces), !id.isEmpty, id.count <= 64 else { return nil }
        return action == "end" ? .end(id: id) : .upsert(id: id, fields: fields)
    }

    /// Applies the fields to an existing activity (or a new one).
    static func apply(_ fields: [String: String], to existing: LiveItem?, id: String) -> LiveItem {
        var item = existing ?? LiveItem(id: "ext:" + id, style: .custom, title: "", icon: "app.badge.fill",
                                        tint: .white, external: true)
        func text(_ key: String, _ limit: Int) -> String? {
            fields[key].map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)) }
        }
        if let title = text("title", 40) { item.title = title }
        if let subtitle = text("subtitle", 60) { item.subtitle = subtitle }
        if let trailing = text("trailing", 12) { item.trailing = trailing.isEmpty ? nil : trailing }
        if let icon = fields["icon"], NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil { item.icon = icon }
        if let color = fields["color"].flatMap(Self.color) { item.tint = color }
        if let p = fields["progress"].flatMap(Double.init) {
            item.progress = min(1, max(0, p > 1 ? p / 100 : p))
        } else if fields["progress"] == "" { item.progress = nil }
        if let minutes = fields["minutes"].flatMap(Double.init), minutes > 0 {
            item.ends = Date().addingTimeInterval(minutes * 60)
        } else if let seconds = fields["seconds"].flatMap(Double.init), seconds > 0 {
            item.ends = Date().addingTimeInterval(seconds)
        } else if let ends = fields["ends"].flatMap(Double.init), ends > 0 {
            item.ends = Date(timeIntervalSince1970: ends)
        }
        if let app = fields["app"], !app.isEmpty { item.bundleID = app }
        if let link = fields["url"].flatMap(URL.init(string:)), let scheme = link.scheme?.lowercased(),
           !["file", "javascript", "macnotch"].contains(scheme) {
            item.url = link
        }
        if item.title.isEmpty { item.title = id }
        item.updated = Date()
        return item
    }

    static func color(_ text: String) -> Color? {
        let named: [String: Color] = ["red": .red, "orange": .orange, "yellow": .yellow, "green": .green,
                                      "mint": .mint, "teal": .teal, "cyan": .cyan, "blue": .blue,
                                      "indigo": .indigo, "purple": .purple, "pink": .pink, "white": .white,
                                      "brown": .brown, "gray": .gray]
        if let c = named[text.lowercased()] { return c }
        let hex = text.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}
