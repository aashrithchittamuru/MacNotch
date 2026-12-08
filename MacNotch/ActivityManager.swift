// ActivityManager.swift
import Foundation
import Cocoa
import Combine
import SwiftUI
import IOKit.pwr_mgt
import os

enum Activity: Equatable {
    case charging(isAC: Bool, percent: Int)
    case music(title: String, artist: String, artwork: Data?)
    case chargedComplete
    case lowBattery(percent: Int)
    /// A new version is out (`installed: false`) or was just installed.
    case update(version: String, installed: Bool)
    /// `unlocked` flips to true for the short "lock opens" animation after unlocking.
    case screenLocked(unlocked: Bool)
    case volume(level: Float, muted: Bool)
    case brightness(level: Float)
    /// The island's Siri replacement (state lives in `ActivityManager.assistant`).
    case assistant
    /// A timer, stopwatch, call, recording or an outside app's activity.
    case live(LiveItem)
    /// Headphones / a display connected, or an AirDrop arrived.
    case device(DeviceEvent)

    enum Kind { case charging, music, chargedComplete, lowBattery, update, screenLocked, volume, brightness, assistant, live, device }

    /// Tells activities of the same kind apart (two timers, two devices).
    var key: String {
        switch self {
        case .live(let item): return "live:" + item.id
        case .device(let event): return "device:" + event.id
        default: return "\(kind)"
        }
    }

    var kind: Kind {
        switch self {
        case .charging: return .charging
        case .music: return .music
        case .chargedComplete: return .chargedComplete
        case .lowBattery: return .lowBattery
        case .update: return .update
        case .screenLocked: return .screenLocked
        case .volume: return .volume
        case .brightness: return .brightness
        case .assistant: return .assistant
        case .live: return .live
        case .device: return .device
        }
    }
}

/// Drives everything the island shows.
///
/// * **Long-lived** activities (music, timers, calls, recordings, outside apps' live
///   activities) can run together. The newest one, or the one you tapped, is the
///   **base**; the next one shows as a small bubble on the island's right
///   (`companion`) and rides along as the island grows and shrinks.
/// * A **transient** activity (charging, volume, brightness, lock…) temporarily
///   replaces the base: the base shrinks back into the notch and waits in the bubble,
///   the transient expands out, and when it times out the base expands again.
final class ActivityManager: ObservableObject {

    // MARK: - Island presentation
    @Published private(set) var currentActivity: Activity?
    /// Whether the current content is expanded out of the notch (false = tucked in).
    @Published private(set) var isOut = false
    @Published var musicExpanded = false
    @Published var musicPanelOpen = false {
        didSet {
            if musicPanelOpen != oldValue {
                musicLog.notice("Controls panel \(self.musicPanelOpen ? "opened" : "closed", privacy: .public)")
                // Always open on the controls. (Not reset on close: swapping the list
                // for the controls while the panel shrinks would flash them.)
                if musicPanelOpen { showingOutputs = false; refreshAirPlayDevices() }
            }
        }
    }
    /// Spotlight is open: the island stays a plain, still notch.
    @Published private(set) var spotlightActive = false
    /// Pointer is over the island (used to keep the panel open).
    var pointerInside = false
    /// The music panel is showing the AirPlay / output list instead of the controls.
    @Published var showingOutputs = false

    // Long-lived activities
    private var music: Activity?
    /// Timers, the stopwatch, calls, recordings and outside apps' activities.
    @Published private(set) var liveItems: [LiveItem] = []
    /// When each long-lived activity started (the newest leads).
    private var arrival: [String: Date] = [:]
    /// The one you put in front by tapping its bubble or swiping.
    private var focusedKey: String?
    /// The second activity, shown small to the right of the island.
    @Published private(set) var companion: Activity?
    /// The bubble is on screen. The large views have the stage to themselves.
    var bubbleVisible: Bool {
        guard companion != nil, !musicPanelOpen, !liveExpanded else { return false }
        return currentActivity?.kind != .assistant
    }
    /// The live activity in front shows its large view (hover, long-press, or an alert).
    @Published var liveExpanded = false

    /// Long-lived activities, the one in front first.
    private var longLived: [Activity] {
        var all: [Activity] = []
        if let music { all.append(music) }
        all += liveItems.map { .live($0) }
        return all.sorted { a, b in
            if a.key == focusedKey { return true }
            if b.key == focusedKey { return false }
            return (arrival[a.key] ?? .distantPast) > (arrival[b.key] ?? .distantPast)
        }
    }
    private var baseActivity: Activity? { longLived.first }
    private var transient: Activity?

    private let privacyMonitor = PrivacyMonitor()
    private let deviceMonitor = DeviceMonitor()
    private let airDrop = AirDropWatcher()
    private let clockMonitor = ClockMonitor()
    private var clockSnapshot = ClockMonitor.Snapshot()
    /// Clock timers / the stopwatch seen running since MacNotch started, and when each was paused.
    private var clockSeenRunning: Set<String> = []
    private var clockPausedSince: [String: Date] = [:]
    private var clockRingWork: [String: DispatchWorkItem] = [:]
    private var clockExpiryWork: DispatchWorkItem?
    /// Paused timers and stopwatches leave the island after this long.
    private var pausedExpiry: [String: DispatchWorkItem] = [:]
    private var lastPrivacy = PrivacyMonitor.Snapshot()
    /// When each app started using the microphone (shown after a couple of seconds).
    private var micSince: [String: Date] = [:]
    private var liveCleanupTimer: Timer?
    private var liveAlertWork: DispatchWorkItem?
    private var scrollMonitor: Any?
    private var swipe = CGVector.zero
    private var transientTimer: Timer?
    private var transitionWork: DispatchWorkItem?
    private enum Target { case base, transient }
    private var pendingTarget: Target?

    private let chargingDuration: TimeInterval = 3.0
    private let settings = AppSettings.shared
    private var hudDuration: TimeInterval { settings.hudDuration }
    private var settingsObserver: AnyCancellable?
    private let musicExpandDuration: TimeInterval = 3.0

    private let islandLog = Logger(subsystem: "com.gng.MacNotch", category: "island")
    private let musicLog = Logger(subsystem: "com.gng.MacNotch", category: "music")

    // MARK: - Now playing (published for the UI)
    @Published private(set) var nowPlaying: NowPlayingInfo?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var positionBase: Double = 0
    @Published private(set) var positionDate = Date()
    @Published private(set) var artworkImage: NSImage?
    @Published private(set) var artworkColors: [Color] = ActivityManager.defaultColors
    @Published private(set) var shuffleOn = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var qualityBadge: String?
    @Published private(set) var bpm = 0
    @Published private(set) var airPlayDevices: [OutputChoice] = []

    // MARK: - System controls
    @Published private(set) var systemVolume: Float = 0.5
    @Published private(set) var systemMuted = false

    enum RepeatMode: String { case off, one, all }

    struct OutputChoice: Identifiable, Hashable {
        enum Kind: Hashable { case musicAirPlay(String), coreAudio(AudioDeviceID) }
        let id: String
        let name: String
        let icon: String
        let selected: Bool
        let kind: Kind
    }

    /// Dynamic Island–style motion: quick, with a little elastic overshoot.
    static var islandSpring: Animation { Motion.spring(0.38, 0.8) }

    static let defaultColors: [Color] = [Color(red: 0.55, green: 0.78, blue: 1.0),
                                         Color(red: 0.78, green: 0.58, blue: 1.0)]

    // Music internals
    private let scriptQueue = DispatchQueue(label: "MacNotch.nowPlaying")
    private var artworkCache: [String: Data] = [:]
    private var paletteCache: [String: [Color]] = [:]
    private var artworkRequestsInFlight: Set<String> = []
    private var artworkAttempts: [String: Int] = [:]
    private var pausedSince: Date?
    /// Bumped on every player notification; polls started before the latest one are stale.
    private var playerEventGen = 0
    /// A new track waiting (briefly) for its artwork, so title and artwork change together.
    private var pendingTrack: PlayerSnapshot?
    private var pendingTrackWork: DispatchWorkItem?
    /// Low-battery levels already announced on this discharge (reset when plugged in).
    private var lowBatteryWarned: Set<Int> = []
    private var loggedQualityFor: String?
    private var musicPollingTimer: Timer?
    private var musicCollapseTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    // Power / lock / keys
    private var powerSource: CFRunLoopSource?
    private var lastIsAC = false
    private var lastPercent = 0
    private let mediaKeys = MediaKeyTap()
    private let spotlight = SpotlightController()
    /// Live audio levels for the bars (purple recording dot while it runs).
    let audioLevels = AudioLevelMonitor()
    /// Hold-the-mic-key voice assistant.
    let assistant = VoiceAssistant()
    private var volumeListener: SystemAudio.Listener?

    init() {
        setupPowerObserver()
        setupScreenLockObserver()
        setupMusicObservers()
        setupSystemControls()
        setupLiveActivities()
        // Settings change → re-evaluate right away (e.g. Now Playing switched off).
        settingsObserver = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.settingsChanged() }
        #if DEBUG
        setupDebugHooks()
        #endif
    }

    deinit {
        musicPollingTimer?.invalidate()
        musicCollapseTimer?.invalidate()
        transientTimer?.invalidate()
        liveCleanupTimer?.invalidate()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    // MARK: - Island state machine

    /// Music started, changed or stopped.
    private func setMusic(_ activity: Activity?) {
        if activity != nil && music == nil { arrival["music"] = Date() }
        if activity == nil { forget("music") }
        music = activity
        refreshBase()
    }

    private func forget(_ key: String) {
        arrival[key] = nil
        if focusedKey == key { focusedKey = nil }
    }

    /// Re-evaluates which long-lived activity leads, after one started, changed or ended.
    private func refreshBase() {
        defer { updateCompanion() }
        if spotlightActive { return }   // shown once Spotlight closes
        // A transient is showing, or we're already on our way to the base:
        // the swap will pick up the new base when it happens.
        if transient != nil || pendingTarget == .base { return }
        let activity = baseActivity
        if let activity, currentActivity?.key == activity.key {
            // The same activity changed (new song, progress…): update in place.
            if currentActivity != activity { currentActivity = activity }
            if !isOut { withAnimation(Motion.spring(0.38, 0.82)) { isOut = true } }
        } else if currentActivity != activity {
            transition(to: .base)
        }
    }

    /// The bubble shows the leading long-lived activity that isn't the island itself.
    /// It changes when content swaps in at notch size, so it seems to merge into (or
    /// split off from) the island.
    private func updateCompanion() {
        var next: Activity?
        if settings.showSecondActivity, let shown = currentActivity, !spotlightActive {
            next = longLived.first { $0.key != shown.key }
        }
        guard next != companion else { return }
        if next?.key == companion?.key {
            companion = next   // same activity, new details: no animation
        } else {
            withAnimation(Self.islandSpring) { companion = next }
        }
    }

    /// Puts a long-lived activity in front (tapping its bubble, or swiping).
    func promote(_ activity: Activity) {
        guard longLived.contains(where: { $0.key == activity.key }) else { return }
        guard transient?.kind != .screenLocked else { return }
        islandLog.notice("Promoted \(activity.key, privacy: .public)")
        focusedKey = activity.key
        liveExpanded = false
        if transient != nil {
            transientTimer?.invalidate()
            if transient?.kind == .assistant { assistant.cancel() }
            endTransient()
        } else {
            refreshBase()
        }
    }

    /// Swipe left / right: the bubble and the island trade places.
    func swapWithCompanion() {
        if let companion { promote(companion) }
    }

    /// Swipe up: close the large view, or send a banner away early.
    func collapse() {
        if musicPanelOpen {
            withAnimation(Motion.spring(0.36, 0.86)) { musicPanelOpen = false }
        } else if liveExpanded {
            withAnimation(Motion.spring(0.36, 0.86)) { liveExpanded = false }
        } else if let t = transient, t.kind != .screenLocked {
            transientTimer?.invalidate()
            if t.kind == .assistant { assistant.cancel() }
            endTransient()
        } else if musicExpanded {
            withAnimation(Motion.spring(0.35, 0.85)) { musicExpanded = false }
        }
    }

    /// Swipe down / long-press: open the large view of what's in front.
    func expand() {
        guard isOut, transient == nil else { return }
        switch currentActivity {
        case .music: withAnimation(ActivityManager.islandSpring) { musicExpanded = false; musicPanelOpen = true }
        case .live: withAnimation(ActivityManager.islandSpring) { liveExpanded = true }
        default: break
        }
    }

    /// Show something briefly over the base activity, then hand the island back.
    /// `duration == nil` keeps it up until replaced (used while the screen is locked).
    func showTransient(_ activity: Activity, duration: TimeInterval?) {
        if spotlightActive { return }   // nothing animates while Spotlight is open
        if transient?.kind == .screenLocked && activity.kind != .screenLocked { return }
        // Don't let a volume change etc. wipe out a request or answer in progress.
        if transient?.kind == .assistant && activity.kind != .assistant && activity.kind != .screenLocked { return }
        transientTimer?.invalidate()
        let sameKind = transient?.kind == activity.kind
        transient = activity
        if sameKind {
            // e.g. repeated volume key presses: update the value in place.
            if currentActivity?.kind == activity.kind { currentActivity = activity }
        } else {
            islandLog.notice("Transient: \(String(describing: activity.kind), privacy: .public)")
            transition(to: .transient)
        }
        if let duration {
            transientTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
                self?.endTransient()
            }
        }
    }

    private func endTransient() {
        if transient?.kind == .assistant {
            // Reset once the island has tucked away (unless a new request started).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.transient?.kind != .assistant else { return }
                self.assistant.cancel()
            }
        }
        transientTimer = nil
        transient = nil
        islandLog.notice("Transient ended → back to \(self.baseActivity.map { String(describing: $0.kind) } ?? "idle", privacy: .public)")
        transition(to: .base)
    }

    private func resolve(_ target: Target) -> Activity? {
        if spotlightActive { return nil }
        return target == .base ? baseActivity : transient
    }

    /// Shrink whatever is showing back into the notch, swap content, expand again.
    private func transition(to target: Target) {
        transitionWork?.cancel()
        pendingTarget = target
        if currentActivity != nil && isOut {
            musicCollapseTimer?.invalidate()
            withAnimation(Motion.ease(0.25)) {
                isOut = false
                musicExpanded = false
                musicPanelOpen = false
                liveExpanded = false
            }
            schedule(after: Motion.delay(0.27)) { [weak self] in self?.swapIn() }
        } else {
            isOut = false
            swapIn()
        }
    }

    private func swapIn() {
        guard let target = pendingTarget else { return }
        let activity = resolve(target)
        currentActivity = activity
        updateCompanion()
        guard activity != nil else {
            pendingTarget = nil
            return
        }
        // Let one frame render at notch size, then grow out.
        schedule(after: Motion.delay(0.03)) { [weak self] in
            guard let self else { return }
            self.pendingTarget = nil
            withAnimation(Self.islandSpring) { self.isOut = true }
        }
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let work = DispatchWorkItem(block: block)
        transitionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Power

    private func setupPowerObserver() {
        (lastIsAC, lastPercent) = getPowerInfo()
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<ActivityManager>.fromOpaque(context).takeUnretainedValue().powerChanged()
        }, context)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
    }

    private func powerChanged() {
        let (isAC, percent) = getPowerInfo()
        defer { lastIsAC = isAC; lastPercent = percent }
        if isAC != lastIsAC {
            islandLog.notice("Power \(isAC ? "connected" : "disconnected", privacy: .public) at \(percent)%")
            if isAC {
                lowBatteryWarned = []
                if settings.showCharging { showTransient(.charging(isAC: true, percent: percent), duration: chargingDuration) }
            }
        } else if isAC && percent == 100 && lastPercent < 100 {
            if settings.showFullyCharged { showTransient(.chargedComplete, duration: 2.5) }
        }
        if !isAC { checkLowBattery(percent) }
    }

    /// Warns once when the battery drops to the chosen threshold, and again at 10 % and
    /// 5 % if those are lower.
    private func checkLowBattery(_ percent: Int) {
        guard settings.showLowBattery, percent > 0 else { return }
        let levels = Set([settings.lowBatteryThreshold, 10, 5].filter { $0 <= settings.lowBatteryThreshold })
        guard let level = levels.filter({ percent <= $0 }).min(), !lowBatteryWarned.contains(level) else { return }
        // Mark this level and every higher one, so starting at 8 % warns only once.
        lowBatteryWarned.formUnion(levels.filter { $0 >= level })
        islandLog.notice("Low battery: \(percent)% (threshold \(self.settings.lowBatteryThreshold)%)")
        showTransient(.lowBattery(percent: percent), duration: 3.5)
    }

    private func getPowerInfo() -> (Bool, Int) {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(snapshot).takeRetainedValue() as Array<CFTypeRef>
        for ps in sources {
            if let desc = IOPSGetPowerSourceDescription(snapshot, ps).takeUnretainedValue() as? [String: Any] {
                let isAC = (desc[kIOPSPowerSourceStateKey] as? String ?? "") == kIOPSACPowerValue
                let percent = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
                return (isAC, percent)
            }
        }
        return (false, 0)
    }

    // MARK: - Screen lock

    /// True from "screen locked" until the unlock animation has finished. The app
    /// delegate shows a second copy of the island above the lock screen meanwhile.
    @Published private(set) var screenIsLocked = false
    private var unlockWork: DispatchWorkItem?

    private func setupScreenLockObserver() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.screenLocked() })
        observers.append(center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.screenUnlocked() })
    }

    private func screenLocked() {
        guard settings.showLockScreen else { return }
        unlockWork?.cancel()
        islandLog.notice("Screen locked")
        screenIsLocked = true
        // Stays up (no timer) for as long as the Mac is locked.
        showTransient(.screenLocked(unlocked: false), duration: nil)
    }

    private func screenUnlocked() {
        islandLog.notice("Screen unlocked")
        guard transient?.kind == .screenLocked else { screenIsLocked = false; return }
        // Same kind → swaps the icon in place to an open lock, then hands back to music.
        showTransient(.screenLocked(unlocked: true), duration: 0.9)
        let work = DispatchWorkItem { [weak self] in self?.screenIsLocked = false }
        unlockWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: - Volume & brightness

    private func setupSystemControls() {
        systemVolume = SystemAudio.volume ?? 0.5
        systemMuted = SystemAudio.isMuted
        volumeListener = SystemAudio.Listener { [weak self] in self?.systemVolumeChanged(fromKey: false) }
        mediaKeys.handler = { [weak self] key, fine in self?.handleMediaKey(key, fine: fine) ?? false }
        // A switched-off banner leaves the key to macOS, which shows its own pop-up.
        mediaKeys.canHandle = { key in
            let settings = AppSettings.shared
            switch key {
            case .volumeUp, .volumeDown: return settings.showVolume && SystemAudio.canSetVolume
            case .mute: return settings.showVolume && SystemAudio.canMute
            case .brightnessUp, .brightnessDown: return settings.showBrightness && DisplayBrightness.get() != nil
            }
        }
        mediaKeys.onSpotlightHotkey = { [weak self] in self?.spotlight.hotkeyPressed() }
        mediaKeys.onAssistantKey = { [weak self] down in self?.assistantKey(down: down) }
        AssistantBridge.manager = self
        assistant.onShow = { [weak self] seconds in self?.showTransient(.assistant, duration: seconds) }
        spotlight.onActiveChange = { [weak self] active in self?.setSpotlightActive(active) }
        mediaKeys.onActivated = { [weak self] in self?.brightnessPoll?.invalidate(); self?.brightnessPoll = nil }
        mediaKeys.start()
        // Until the key tap is running, notice brightness changes by polling.
        lastBrightness = DisplayBrightness.get()
        if !mediaKeys.isActive {
            brightnessPoll = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                self?.pollBrightness()
            }
        }
    }

    private var brightnessPoll: Timer?
    private var lastBrightness: Float?

    private func pollBrightness() {
        guard settings.showBrightness, let b = DisplayBrightness.get() else { return }
        defer { lastBrightness = b }
        guard let last = lastBrightness else { return }
        let delta = abs(b - last)
        // Key presses jump ~1/16; auto-brightness drifts far more slowly.
        if delta > 0.02 || (transient?.kind == .brightness && delta > 0.001) {
            showTransient(.brightness(level: b), duration: hudDuration)
        }
    }

    /// The island keeps running while Spotlight is open (music, HUDs, …); this is
    /// only logged.
    // MARK: - Voice assistant

    private func assistantKey(down: Bool) {
        if down {
            guard transient?.kind != .screenLocked else { return }
            islandLog.notice("Assistant: listening")
            assistant.start()
            showTransient(.assistant, duration: nil)
        } else {
            assistant.stop()
        }
    }

    /// A message from the assistant with no request (e.g. a timer finishing).
    func announce(_ title: String, _ message: String) {
        guard transient?.kind != .screenLocked else { return }
        if transient?.kind == .assistant,
           assistant.phase == .listening || assistant.phase == .thinking { return }
        assistant.announce(title, message)
    }

    /// Click on the island while it shows a request / answer.
    func dismissAssistant() {
        guard transient?.kind == .assistant else { return }
        assistant.cancel()
        transientTimer?.invalidate()
        endTransient()
    }

    private func setSpotlightActive(_ active: Bool) {
        islandLog.notice("Spotlight \(active ? "opened" : "closed", privacy: .public)")
    }

    private func handleMediaKey(_ key: MediaKeyTap.Key, fine: Bool) -> Bool {
        guard mediaKeys.canHandle(key) else { return false }
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16
        func stepped(_ v: Float, up: Bool) -> Float {
            max(0, min(1, (v / step).rounded() * step + (up ? step : -step)))
        }
        switch key {
        case .volumeUp, .volumeDown:
            guard SystemAudio.canSetVolume, let v = SystemAudio.volume else { return false }
            if key == .volumeUp && SystemAudio.isMuted { SystemAudio.setMuted(false) }
            SystemAudio.setVolume(stepped(v, up: key == .volumeUp))
            systemVolumeChanged(fromKey: true)
            return true
        case .mute:
            guard SystemAudio.canMute else { return false }
            SystemAudio.setMuted(!SystemAudio.isMuted)
            systemVolumeChanged(fromKey: true)
            return true
        case .brightnessUp, .brightnessDown:
            guard let b = DisplayBrightness.get() else { return false }
            let target = stepped(b, up: key == .brightnessUp)
            guard DisplayBrightness.set(target) else { return false }
            showTransient(.brightness(level: target), duration: hudDuration)
            return true
        }
    }

    private func systemVolumeChanged(fromKey: Bool) {
        let v = SystemAudio.volume ?? systemVolume
        let muted = SystemAudio.isMuted
        let changed = abs(v - systemVolume) > 0.001 || muted != systemMuted
        if changed {
            systemVolume = v
            systemMuted = muted
        }
        // Also shown without the key tap (Control Center slider, or before
        // Accessibility is granted, when Apple's OSD shows as well).
        guard settings.showVolume, !musicPanelOpen, fromKey || changed else { return }
        showTransient(.volume(level: v, muted: muted), duration: hudDuration)
    }

    /// From the panel's volume slider.
    func setSystemVolume(_ v: Float) {
        if systemMuted && v > 0 { SystemAudio.setMuted(false); systemMuted = false }
        systemVolume = v
        SystemAudio.setVolume(v)
    }

    // MARK: - Now Playing (Apple Music + Spotify)

    struct NowPlayingInfo: Equatable {
        enum Source: String { case appleMusic = "com.apple.Music", spotify = "com.spotify.client" }
        let source: Source
        let title: String
        let artist: String
        var album: String = ""
        var signature: String { "\(source.rawValue)|\(title)|\(artist)" }
    }

    private struct PlayerSnapshot {
        let info: NowPlayingInfo
        let isPlaying: Bool
        let duration: Double?
        let position: Double?
        var shuffle: Bool? = nil
        var repeatMode: RepeatMode? = nil
        var kind: String? = nil
        var bitRate = 0
        var sampleRate = 0
        var bpm: Int? = nil
    }

    private enum QueryResult { case snapshot(PlayerSnapshot), stopped, failed }

    /// Current playback position, interpolated between polls.
    func position(at now: Date = Date()) -> Double {
        let p = positionBase + (isPlaying ? now.timeIntervalSince(positionDate) : 0)
        return duration > 0 ? min(max(0, p), duration) : max(0, p)
    }

    private func setPosition(_ p: Double) {
        positionBase = p
        positionDate = Date()
    }

    private func setupMusicObservers() {
        let dnc = DistributedNotificationCenter.default()
        // Both players broadcast these on play / pause / track change.
        observers.append(dnc.addObserver(forName: NSNotification.Name("com.apple.Music.playerInfo"),
                                         object: nil, queue: .main) { [weak self] note in
            self?.handlePlayerNotification(note.userInfo, source: .appleMusic)
        })
        observers.append(dnc.addObserver(forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
                                         object: nil, queue: .main) { [weak self] note in
            self?.handlePlayerNotification(note.userInfo, source: .spotify)
        })
        // Player quit → tuck the music back into the notch right away.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == self.nowPlaying?.source.rawValue else { return }
            self.musicLog.notice("Player quit")
            self.clearMusic()
        })

        musicPollingTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.pollNowPlaying()
        }
        pollNowPlaying()
    }

    private func handlePlayerNotification(_ userInfo: [AnyHashable: Any]?, source: NowPlayingInfo.Source) {
        guard isEnabled(source) else { return }
        playerEventGen += 1
        // Push the next timed poll back, so it can't hold up this track's artwork.
        musicPollingTimer?.fireDate = Date().addingTimeInterval(1.5)
        guard let u = userInfo else { pollNowPlaying(); return }
        let state = (u["Player State"] as? String ?? "").lowercased()
        let title = u["Name"] as? String ?? ""
        musicLog.notice("\(source.rawValue, privacy: .public) notification: \(state, privacy: .public) – \(title, privacy: .public)")

        if (state == "playing" || state == "paused"), !title.isEmpty {
            var duration: Double?
            if let t = u["Total Time"] as? NSNumber { duration = t.doubleValue / 1000 }   // Music (ms)
            else if let d = u["Duration"] as? NSNumber { duration = d.doubleValue / 1000 } // Spotify (ms)
            let position = (u["Playback Position"] as? NSNumber)?.doubleValue               // Spotify (s)
            let info = NowPlayingInfo(source: source, title: title,
                                      artist: u["Artist"] as? String ?? "",
                                      album: u["Album"] as? String ?? "")
            apply(.snapshot(PlayerSnapshot(info: info, isPlaying: state == "playing",
                                           duration: duration, position: position)))
        } else if state == "stopped", nowPlaying?.source == source {
            apply(.stopped)
        }
        // Follow up with a full query (position, shuffle, quality…).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.pollNowPlaying() }
    }

    private func isRunning(_ source: NowPlayingInfo.Source) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: source.rawValue).isEmpty
    }

    private func isEnabled(_ source: NowPlayingInfo.Source) -> Bool {
        guard settings.showNowPlaying else { return false }
        return source == .appleMusic ? settings.appleMusic : settings.spotify
    }

    private func pollNowPlaying() {
        let running = [NowPlayingInfo.Source.appleMusic, .spotify].filter { isEnabled($0) && isRunning($0) }
        if running.isEmpty {
            apply(.stopped)
            return
        }
        let current = nowPlaying?.source
        let ordered = running.sorted { a, _ in a == current }
        let gen = playerEventGen
        scriptQueue.async { [weak self] in
            guard let self else { return }
            var best: PlayerSnapshot?
            var anyFailed = false
            loop: for source in ordered {
                switch self.queryPlayer(source) {
                case .snapshot(let snap):
                    if snap.isPlaying { best = snap; break loop }
                    if best == nil { best = snap }
                case .failed:
                    anyFailed = true
                case .stopped:
                    break
                }
            }
            DispatchQueue.main.async {
                // A notification arrived while we were asking: it's newer than this answer.
                guard gen == self.playerEventGen else { return }
                if let best { self.apply(.snapshot(best)) }
                else if !anyFailed { self.apply(.stopped) }
                // A failed query (e.g. no Automation permission) keeps the state
                // we got from notifications instead of hiding the music.
            }
        }
    }

    /// Wraps a script so it never launches a player that isn't running.
    private func guarded(_ source: NowPlayingInfo.Source, _ body: String, otherwise: String = "return {\"stopped\"}") -> String {
        """
        if application id "\(source.rawValue)" is running then
            tell application id "\(source.rawValue)"
        \(body)
            end tell
        end if
        \(otherwise)
        """
    }

    /// Runs on `scriptQueue`.
    private func queryPlayer(_ source: NowPlayingInfo.Source) -> QueryResult {
        let common = """
                if player state is playing then
                    set s to "playing"
                else if player state is paused then
                    set s to "paused"
                else
                    return {"stopped"}
                end if
                set n to ""
                set a to ""
                set al to ""
                set d to 0
                set p to 0
                set k to ""
                set br to 0
                set sr to 0
                set bp to 0
                set sh to false
                set rp to "off"
                try
                    set t to current track
                    try
                        set n to (name of t) as text
                    end try
                    try
                        set a to (artist of t) as text
                    end try
                    try
                        set al to (album of t) as text
                    end try
                    try
                        set d to duration of t
                    end try
        """
        let specific: String
        switch source {
        case .appleMusic:
            specific = """
                    try
                        set k to (kind of t) as text
                    end try
                    try
                        set br to bit rate of t
                    end try
                    try
                        set sr to sample rate of t
                    end try
                    try
                        set bp to bpm of t
                    end try
                end try
                try
                    set sh to shuffle enabled
                end try
                try
                    if song repeat is one then
                        set rp to "one"
                    else if song repeat is all then
                        set rp to "all"
                    end if
                end try
        """
        case .spotify:
            specific = """
                end try
                try
                    set sh to shuffling
                end try
                try
                    if repeating then set rp to "all"
                end try
        """
        }
        let body = common + "\n" + specific + """

                try
                    set p to player position
                end try
                return {s, n, a, al, d, p, sh, rp, k, br, sr, bp}
        """
        guard let r = runAppleScript(guarded(source, body)) else { return .failed }
        guard r.numberOfItems >= 12, let state = r.atIndex(1)?.stringValue else { return .stopped }
        var duration = r.atIndex(5)?.doubleValue ?? 0
        if source == .spotify { duration /= 1000 }   // Spotify reports ms
        let title = r.atIndex(2)?.stringValue ?? ""
        let info = NowPlayingInfo(source: source,
                                  title: title.isEmpty ? "Unknown" : title,
                                  artist: r.atIndex(3)?.stringValue ?? "",
                                  album: r.atIndex(4)?.stringValue ?? "")
        return .snapshot(PlayerSnapshot(
            info: info,
            isPlaying: state == "playing",
            duration: duration > 0 ? duration : nil,
            position: r.atIndex(6)?.doubleValue,
            shuffle: r.atIndex(7)?.booleanValue,
            repeatMode: RepeatMode(rawValue: r.atIndex(8)?.stringValue ?? "off"),
            kind: r.atIndex(9)?.stringValue ?? "",
            bitRate: Int(r.atIndex(10)?.int32Value ?? 0),
            sampleRate: Int(r.atIndex(11)?.int32Value ?? 0),
            bpm: Int(r.atIndex(12)?.int32Value ?? 0)))
    }

    private var lastScriptErrorCode: Int?
    private func runAppleScript(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code != lastScriptErrorCode {   // avoid log spam every poll
                let msg = error[NSAppleScript.errorMessage] as? String ?? ""
                musicLog.error("AppleScript error \(code): \(msg, privacy: .public)")
                if code == -1743 {
                    musicLog.error("Automation permission denied: enable MacNotch → Music/Spotify in System Settings › Privacy & Security › Automation")
                }
            }
            lastScriptErrorCode = code
            return nil
        }
        lastScriptErrorCode = nil
        return result
    }

    private func apply(_ result: QueryResult) {
        switch result {
        case .failed: return
        case .stopped: if nowPlaying != nil { clearMusic() }
        case .snapshot(let snap): applySnapshot(snap)
        }
    }

    private func applySnapshot(_ snap: PlayerSnapshot, holdForArtwork: Bool = true) {
        let info = snap.info
        let sig = info.signature
        // Don't pop up for a player that was already paused before we launched.
        if nowPlaying == nil && !snap.isPlaying { return }
        let isNew = nowPlaying?.signature != sig

        // Track change while the music is showing: wait a moment for the new artwork
        // (usually ~0.1 s) so the title, artwork and colours swap in one go instead of
        // the title changing first and the artwork popping in after it.
        if isNew, holdForArtwork, nowPlaying != nil, artworkCache[sig] == nil {
            let alreadyWaiting = pendingTrack?.info.signature == sig
            pendingTrack = snap
            if !alreadyWaiting {
                fetchArtwork(for: info)
                pendingTrackWork?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.flushPendingTrack() }
                pendingTrackWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
            return
        }
        if pendingTrack != nil, pendingTrack?.info.signature != sig || !isNew {
            // Something else won (the old track resumed, or another one started).
            pendingTrack = nil
            pendingTrackWork?.cancel()
        }

        if isNew {
            nowPlaying = info
            artworkImage = artworkCache[sig].flatMap { NSImage(data: $0) }
            artworkColors = paletteCache[sig] ?? Self.defaultColors
            duration = snap.duration ?? 0
            setPosition(snap.position ?? 0)
            isPlaying = snap.isPlaying
            qualityBadge = nil
            bpm = 0
            musicLog.notice("Now playing: \(info.title, privacy: .public) — \(info.artist, privacy: .public) [\(info.album, privacy: .public)]")
        } else {
            if !info.album.isEmpty, info.album != nowPlaying?.album { nowPlaying = info }
            if let d = snap.duration, abs(d - duration) > 0.5 { duration = d }
            if snap.isPlaying != isPlaying {
                setPosition(snap.position ?? position())
                isPlaying = snap.isPlaying
            } else if let p = snap.position, abs(position() - p) > 1.5 {
                setPosition(p)
            }
        }
        if let s = snap.shuffle, s != shuffleOn { shuffleOn = s }
        if let r = snap.repeatMode, r != repeatMode { repeatMode = r }
        if let b = snap.bpm, b != bpm { bpm = b }
        if let kind = snap.kind {
            var badge = Self.qualityBadge(kind: kind, bitRate: snap.bitRate, sampleRate: snap.sampleRate)
            // Streamed Apple Music tracks ("HLS media") don't say; ask Apple's album page.
            if badge == nil, info.source == .appleMusic, !info.album.isEmpty {
                if let cached = albumBadgeCache[Self.albumKey(info)] {
                    badge = cached.isEmpty ? nil : cached
                } else {
                    lookUpAlbumBadge(for: info)
                }
            }
            if badge != qualityBadge { qualityBadge = badge }
            if loggedQualityFor != sig {
                loggedQualityFor = sig
                musicLog.notice("Format: kind=\(kind, privacy: .public) bitRate=\(snap.bitRate) sampleRate=\(snap.sampleRate) bpm=\(snap.bpm ?? 0) → \(badge ?? "no badge", privacy: .public)")
            }
        }
        if artworkCache[sig] == nil { fetchArtwork(for: info) }

        if snap.isPlaying { pausedSince = nil } else if pausedSince == nil { pausedSince = Date() }
        let hideAfter = settings.hidePausedAfter
        let pausedTooLong = hideAfter > 0 && (pausedSince.map { Date().timeIntervalSince($0) > hideAfter } ?? false)
        let wasShowing = music != nil && currentActivity?.kind == .music

        updateAudioTap()
        if pausedTooLong && !musicPanelOpen {
            if music != nil { setMusic(nil) }
            return
        }
        setMusic(.music(title: info.title, artist: info.artist, artwork: artworkCache[sig]))
        if isNew && settings.peekOnTrackChange { expandMusicBriefly(after: wasShowing ? 0 : 0.5) }
    }

    static func qualityBadge(kind: String, bitRate: Int, sampleRate: Int) -> String? {
        let k = kind.lowercased()
        if k.contains("atmos") || k.contains("dolby") || k.contains("spatial") { return "Dolby Atmos" }
        let lossless = ["lossless", "alac", "flac", "aiff", "wav"].contains { k.contains($0) } || bitRate >= 700
        guard lossless else { return nil }
        return sampleRate > 48_000 ? "Hi-Res Lossless" : "Lossless"
    }

    private var albumBadgeCache: [String: String] = [:]   // "" = no badge
    private var albumBadgeInFlight: Set<String> = []

    private static func albumKey(_ info: NowPlayingInfo) -> String { "\(info.artist)|\(info.album)".lowercased() }

    /// Apple Music album pages carry `"audioBadges":{"dolbyAtmos":…,"lossless":…,"hiResLossless":…}`.
    private func lookUpAlbumBadge(for info: NowPlayingInfo) {
        let key = Self.albumKey(info)
        guard !albumBadgeInFlight.contains(key) else { return }
        albumBadgeInFlight.insert(key)

        let finish: (String?) -> Void = { [weak self] badge in
            DispatchQueue.main.async {
                guard let self else { return }
                self.albumBadgeInFlight.remove(key)
                self.albumBadgeCache[key] = badge ?? ""
                self.musicLog.notice("Album badge for \(info.album, privacy: .public): \(badge ?? "none", privacy: .public)")
                if let now = self.nowPlaying, Self.albumKey(now) == key, self.qualityBadge != badge {
                    self.qualityBadge = badge
                }
            }
        }

        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [URLQueryItem(name: "term", value: "\(info.artist) \(info.album)"),
                            URLQueryItem(name: "entity", value: "album"),
                            URLQueryItem(name: "limit", value: "5")]
        guard let searchURL = comps.url else { finish(nil); return }
        let wantedAlbum = info.album.lowercased()
        URLSession.shared.dataTask(with: searchURL) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  let match = results.first(where: {
                      let name = ($0["collectionName"] as? String ?? "").lowercased()
                      return name == wantedAlbum || name.hasPrefix(wantedAlbum) || wantedAlbum.hasPrefix(name)
                  }) ?? results.first,
                  let page = (match["collectionViewUrl"] as? String).flatMap(URL.init(string:))
            else { finish(nil); return }

            URLSession.shared.dataTask(with: page) { html, _, _ in
                guard let html, let text = String(data: html, encoding: .utf8),
                      let start = text.range(of: "\"audioBadges\":{"),
                      let end = text[start.upperBound...].firstIndex(of: "}"),
                      let obj = try? JSONSerialization.jsonObject(
                        with: Data(("{" + text[start.upperBound..<end] + "}").utf8)) as? [String: Bool]
                else { finish(nil); return }
                if obj["dolbyAtmos"] == true { finish("Dolby Atmos") }
                else if obj["hiResLossless"] == true { finish("Hi-Res Lossless") }
                else if obj["lossless"] == true { finish("Lossless") }
                else { finish(nil) }
            }.resume()
        }.resume()
    }

    private func flushPendingTrack() {
        pendingTrackWork?.cancel()
        pendingTrackWork = nil
        guard let snap = pendingTrack else { return }
        pendingTrack = nil
        applySnapshot(snap, holdForArtwork: false)
    }

    private func clearMusic() {
        pendingTrack = nil
        pendingTrackWork?.cancel()
        musicLog.notice("Music stopped")
        nowPlaying = nil
        isPlaying = false
        pausedSince = nil
        musicCollapseTimer?.invalidate()
        updateAudioTap()
        setMusic(nil)   // shrinks back into the notch (or hands over to a timer, call…)
    }

    /// Listen to the audio only while music is actually playing.
    private func updateAudioTap() {
        if isPlaying && nowPlaying != nil && settings.liveBars { audioLevels.start() } else { audioLevels.stop() }
    }

    private func expandMusicBriefly(after delay: TimeInterval) {
        musicCollapseTimer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.currentActivity?.kind == .music, self.isOut, !self.spotlightActive,
                  self.transient == nil, !self.musicPanelOpen else { return }
            withAnimation(Motion.spring(0.32, 0.82)) { self.musicExpanded = true }
            self.musicCollapseTimer = Timer.scheduledTimer(withTimeInterval: self.musicExpandDuration, repeats: false) { [weak self] _ in
                withAnimation(Motion.spring(0.35, 0.85)) { self?.musicExpanded = false }
            }
        }
    }

    // MARK: - Settings

    private func settingsChanged() {
        // A player that was switched off disappears; one switched on shows up.
        if let source = nowPlaying?.source, !isEnabled(source) { clearMusic() }
        updateAudioTap()
        pollNowPlaying()
        applyLiveSettings()
        updateCompanion()
    }

    // MARK: - Live activities

    private func setupLiveActivities() {
        privacyMonitor.onChange = { [weak self] snap in self?.privacyChanged(snap) }
        deviceMonitor.onEvent = { [weak self] event in self?.showDevice(event) }
        deviceMonitor.onBatteries = { [weak self] id, batteries in self?.deviceBatteries(id, batteries) }
        deviceMonitor.start()
        clockMonitor.onChange = { [weak self] snap in
            self?.clockSnapshot = snap
            self?.syncClock()
        }
        airDrop.onFile = { [weak self] url in
            self?.showDevice(DeviceEvent(id: "airdrop:" + url.path, kind: .airDrop, title: url.lastPathComponent,
                                         subtitle: "AirDrop", icon: "square.and.arrow.down.fill", fileURL: url))
        }
        applyLiveSettings()

        // Outside apps and scripts (see LiveActivityAPI).
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: LiveActivityAPI.notificationName, object: nil, queue: .main
        ) { [weak self] note in
            guard let request = LiveActivityAPI.request(from: note.userInfo) else { return }
            self?.handle(request)
        })
        liveCleanupTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.removeStaleActivities()
        }

        // Two-finger swipes over the island.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScroll(event)
            return event
        }
    }

    private func applyLiveSettings() {
        if settings.showAppSessions { privacyMonitor.start() } else { privacyMonitor.stop() }
        if settings.showAirDrop { airDrop.start() } else { airDrop.stop() }
        if settings.showClock {
            clockMonitor.start()
        } else {
            clockMonitor.stop()
            clockSnapshot = .init()
            syncClock()
        }
        if !settings.showAppSessions {
            for item in liveItems where item.style == .call || item.style == .recording { endLive(item.id) }
        }
        if !settings.allowExternalActivities {
            for item in liveItems where item.external { endLive(item.id) }
        }
    }

    /// Starts a live activity, or updates the one with the same id. A new one goes in
    /// front of the others.
    func upsertLive(_ item: LiveItem) {
        if item.paused == nil || item.id.hasPrefix("clock:") {
            pausedExpiry.removeValue(forKey: item.id)?.cancel()
        } else if pausedExpiry[item.id] == nil {
            // An assistant timer or stopwatch left paused goes away.
            let id = item.id
            let work = DispatchWorkItem { [weak self] in
                guard let self, let current = self.liveItems.first(where: { $0.id == id }), current.paused != nil
                else { return }
                self.pausedExpiry[id] = nil
                self.finishLive(current)
            }
            pausedExpiry[id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.clockPausedFor, execute: work)
        }
        if let i = liveItems.firstIndex(where: { $0.id == item.id }) {
            liveItems[i] = item
        } else {
            islandLog.notice("Live activity started: \(item.id, privacy: .public)")
            liveItems.append(item)
            arrival["live:" + item.id] = Date()
            focusedKey = nil
        }
        refreshBase()
    }

    func endLive(_ id: String) {
        guard let i = liveItems.firstIndex(where: { $0.id == id }) else { return }
        islandLog.notice("Live activity ended: \(id, privacy: .public)")
        pausedExpiry.removeValue(forKey: id)?.cancel()
        liveItems.remove(at: i)
        forget("live:" + id)
        if currentActivity?.key == "live:" + id { liveExpanded = false }
        refreshBase()
    }

    /// Briefly opens a live activity's large view (an outside app's "alert" update).
    private func alertLive(_ id: String) {
        focusedKey = "live:" + id
        refreshBase()
        liveAlertWork?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.delay(0.6)) { [weak self] in
            guard let self, self.currentActivity?.key == "live:" + id, self.transient == nil else { return }
            withAnimation(Self.islandSpring) { self.liveExpanded = true }
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.pointerInside else { return }
                withAnimation(Motion.spring(0.36, 0.86)) { self.liveExpanded = false }
            }
            self.liveAlertWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
        }
    }

    /// Tap on a live activity: open its app or link; otherwise show its large view.
    func openLive(_ item: LiveItem) {
        if let url = item.url {
            NSWorkspace.shared.open(url)
        } else if item.bundleID != nil || item.pid != nil {
            AppIcons.open(bundleID: item.bundleID, pid: item.pid)
        } else {
            expand()
        }
    }

    /// The pause / play button of a timer or the stopwatch.
    func togglePauseLive(_ item: LiveItem) {
        if item.bundleID == Self.clockBundle {
            let action: ClockControl.Action
            if item.style == .timer {
                let left = item.paused ?? item.ends.map { $0.timeIntervalSinceNow } ?? 0
                action = .toggleTimer(remaining: left)
            } else {
                action = .toggleStopwatch
            }
            clockAction(action, item)
        } else if item.style == .timer {
            AssistantBridge.toggleTimer(id: item.id)
        } else if item.style == .stopwatch {
            AssistantBridge.toggleStopwatch()
        }
    }

    /// The stopwatch's lap button.
    func lapLive(_ item: LiveItem) {
        if item.bundleID == Self.clockBundle {
            clockAction(.lap, item)
        } else {
            AssistantBridge.lapStopwatch()
        }
    }

    private func clockAction(_ action: ClockControl.Action, _ item: LiveItem) {
        ClockControl.perform(action) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.clockMonitor.refresh()
            } else {
                islandLog.error("Couldn't press Clock's button; opening Clock")
                AppIcons.open(bundleID: Self.clockBundle, pid: nil)
            }
        }
    }

    /// The large view's ✕ / stop button.
    func finishLive(_ item: LiveItem) {
        switch item.style {
        case _ where item.bundleID == Self.clockBundle:
            AppIcons.open(bundleID: item.bundleID, pid: nil)   // Clock's own controls
        case .timer: AssistantBridge.cancelTimer(id: item.id)
        case .stopwatch: _ = AssistantBridge.stopwatch(start: false)
        case .custom: endLive(item.id)
        case .call, .recording: AppIcons.open(bundleID: item.bundleID, pid: item.pid)
        }
    }

    func handleURL(_ url: URL) {
        guard let request = LiveActivityAPI.request(from: url) else { return }
        handle(request)
    }

    private func handle(_ request: LiveActivityAPI.Request) {
        guard settings.allowExternalActivities else { return }
        switch request {
        case .upsert(let id, let fields):
            let existing = liveItems.first { $0.id == "ext:" + id }
            if existing == nil && liveItems.filter(\.external).count >= LiveActivityAPI.maxExternal { return }
            let item = LiveActivityAPI.apply(fields, to: existing, id: id)
            upsertLive(item)
            if ["1", "true", "yes"].contains(fields["alert"]?.lowercased() ?? "") { alertLive(item.id) }
        case .end(let id):
            endLive("ext:" + id)
        case .endAll:
            for item in liveItems where item.external { endLive(item.id) }
        }
    }

    /// Outside activities nobody updated for 8 hours, or 15 minutes past their end.
    private func removeStaleActivities() {
        syncClock()   // paused Clock timers go after a while
        let now = Date()
        for item in liveItems where item.external {
            let idle = now.timeIntervalSince(item.updated) > 8 * 3600
            let over = item.ends.map { now.timeIntervalSince($0) > 15 * 60 } ?? false
            if idle || over { endLive(item.id) }
        }
    }

    // Clock app timers and stopwatch

    private static let clockBundle = "com.apple.clock"
    private static let clockPausedFor: TimeInterval = 30

    /// Mirrors Clock's running (and recently paused) timers and stopwatch as live activities.
    private func syncClock() {
        let now = Date()
        var keep: Set<String> = []
        // A fixed anchor for a frozen clock, so a paused item doesn't change every second.
        let anchor = Date(timeIntervalSinceReferenceDate: 0)

        for t in clockSnapshot.timers {
            let id = "clock:" + t.id
            var item = LiveItem(id: id, style: .timer, title: t.title.isEmpty ? "Timer" : t.title,
                                subtitle: "Clock", icon: "timer", tint: .orange, bundleID: Self.clockBundle)
            if let ends = t.ends {
                clockSeenRunning.insert(id)
                clockPausedSince[id] = nil
                item.started = ends.addingTimeInterval(-max(t.duration, 1))
                item.ends = ends
                scheduleClockRing(id, at: ends)
            } else if let remaining = t.remaining {
                let since = clockPausedSince[id]
                    ?? (clockSeenRunning.contains(id) ? now : (t.modified ?? .distantPast))
                clockPausedSince[id] = since
                guard now.timeIntervalSince(since) < Self.clockPausedFor else { continue }
                item.started = anchor
                item.ends = anchor.addingTimeInterval(max(t.duration, remaining, 1))
                item.paused = remaining
                clockRingWork.removeValue(forKey: id)?.cancel()
            } else { continue }
            keep.insert(id)
            upsertClock(item)
        }

        if let sw = clockSnapshot.stopwatch {
            let id = "clock:stopwatch"
            var item = LiveItem(id: id, style: .stopwatch, title: "Stopwatch",
                                subtitle: sw.laps > 0 ? "Lap \(sw.laps + 1)" : "Clock",
                                icon: "stopwatch", tint: .orange, bundleID: Self.clockBundle)
            var show = true
            if let started = sw.started {
                clockSeenRunning.insert(id)
                clockPausedSince[id] = nil
                item.started = started.addingTimeInterval(-sw.offset)
            } else {
                // Shown paused only if it ran while MacNotch was open.
                let since = clockPausedSince[id] ?? (clockSeenRunning.contains(id) ? now : .distantPast)
                clockPausedSince[id] = since
                show = now.timeIntervalSince(since) < Self.clockPausedFor
                item.started = anchor
                item.paused = sw.offset
            }
            if show {
                keep.insert(id)
                upsertClock(item)
            }
        } else {
            clockSeenRunning.remove("clock:stopwatch")
        }

        for item in liveItems where item.id.hasPrefix("clock:") && !keep.contains(item.id) {
            clockRingWork.removeValue(forKey: item.id)?.cancel()
            endLive(item.id)
        }
        // Look again when the next paused one is due to go.
        clockExpiryWork?.cancel()
        if let next = keep.compactMap({ clockPausedSince[$0] }).min() {
            let work = DispatchWorkItem { [weak self] in self?.syncClock() }
            clockExpiryWork = work
            let wait = next.addingTimeInterval(Self.clockPausedFor).timeIntervalSinceNow + 0.1
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, wait), execute: work)
        }
        let present = Set(clockSnapshot.timers.map { "clock:" + $0.id })
        clockSeenRunning = clockSeenRunning.filter { $0 == "clock:stopwatch" || present.contains($0) }
    }

    /// Updates a Clock activity only when something shown changed.
    private func upsertClock(_ item: LiveItem) {
        if var existing = liveItems.first(where: { $0.id == item.id }) {
            existing.updated = item.updated
            if existing == item { return }
        }
        upsertLive(item)
    }

    /// When a Clock timer runs out, bring it to the front and open it, like on iPhone.
    private func scheduleClockRing(_ id: String, at ends: Date) {
        clockRingWork.removeValue(forKey: id)?.cancel()
        let wait = ends.timeIntervalSinceNow
        guard wait > -2 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.liveItems.contains(where: { $0.id == id && $0.paused == nil }) else { return }
            self.clockRingWork[id] = nil
            self.alertLive(id)
        }
        clockRingWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wait), execute: work)
    }

    // Microphone & camera

    private static let ignoredMicApps = ["com.apple.siri", "com.apple.SpeechRecognitionCore", "com.apple.corespeech",
                                         "com.apple.assistant", "com.apple.dictation", "com.apple.CoreSpeech",
                                         "com.apple.voicetrigger", "com.apple.accessibility"]

    private func privacyChanged(_ snap: PrivacyMonitor.Snapshot) {
        lastPrivacy = snap
        let me = getpid()
        // Leave out the system's always-on speech services ("Hey Siri", Dictation),
        // which macOS doesn't flag either.
        let others = snap.micApps.filter { app in
            app.pid != me && !Self.ignoredMicApps.contains { app.bundleID.hasPrefix($0) }
        }
        guard settings.showAppSessions else { return }

        // One activity per app (browser helpers etc. map to their app).
        var apps: [String: PrivacyMonitor.App] = [:]
        for app in others {
            guard let bundle = Self.responsibleBundle(for: app),
                  !Self.ignoredMicApps.contains(where: { bundle.hasPrefix($0) }) else { continue }
            apps[bundle] = apps[bundle] ?? app
        }
        let now = Date()
        for item in liveItems where (item.style == .call || item.style == .recording) {
            let bundle = String(item.id.dropFirst("mic:".count))
            if apps[bundle] == nil { endLive(item.id) }
        }
        micSince = micSince.filter { apps[$0.key] != nil }
        for (bundle, app) in apps {
            let id = "mic:" + bundle
            let isCall = PrivacyMonitor.callApps.contains(bundle)
            if var item = liveItems.first(where: { $0.id == id }) {
                let video = isCall && snap.cameraOn
                if item.video != video {
                    item.video = video
                    item.icon = video ? "video.fill" : "phone.fill"
                    upsertLive(item)
                }
                continue
            }
            // Only once it's been in use for a couple of seconds (not dictation blips).
            guard let since = micSince[bundle] else {
                micSince[bundle] = now
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { [weak self] in
                    guard let self else { return }
                    self.privacyChanged(self.lastPrivacy)
                }
                continue
            }
            guard now.timeIntervalSince(since) >= 2 else { continue }
            let recorder = ["com.apple.VoiceMemos", "com.apple.QuickTimePlayerX"].contains(bundle)
            upsertLive(LiveItem(
                id: id, style: isCall ? .call : .recording,
                title: AppIcons.name(for: bundle, pid: app.pid),
                subtitle: isCall ? "Call" : (recorder ? "Recording" : "Using the microphone"),
                icon: isCall ? (snap.cameraOn ? "video.fill" : "phone.fill") : "waveform",
                tint: isCall ? .green : Color(red: 1, green: 0.27, blue: 0.23),
                started: since, bundleID: bundle, pid: app.pid, video: isCall && snap.cameraOn))
        }
    }

    /// The app behind a process using the microphone (FaceTime's audio runs in a
    /// system helper; browsers and Electron apps in helper processes).
    private static func responsibleBundle(for app: PrivacyMonitor.App) -> String? {
        var bundle = app.bundleID
        if bundle.isEmpty {
            var name = [CChar](repeating: 0, count: 256)
            proc_name(app.pid, &name, 256)
            let process = String(cString: name)
            if process == "avconferenced" { return "com.apple.FaceTime" }
            guard let running = NSRunningApplication(processIdentifier: app.pid)?.bundleIdentifier else { return nil }
            bundle = running
        }
        if let range = bundle.range(of: ".helper", options: .caseInsensitive) { bundle = String(bundle[..<range.lowerBound]) }
        if let range = bundle.range(of: ".framework", options: .caseInsensitive) { bundle = String(bundle[..<range.lowerBound]) }
        return bundle
    }

    var inputMuted: Bool? { PrivacyMonitor.inputMuted }
    func toggleInputMute() {
        guard let muted = PrivacyMonitor.inputMuted else { return }
        PrivacyMonitor.setInputMuted(!muted)
        objectWillChange.send()
    }

    // Devices

    private func showDevice(_ event: DeviceEvent) {
        switch event.kind {
        case .audio: guard settings.showDevices else { return }
        case .display: guard settings.showDisplays else { return }
        case .airDrop: guard settings.showAirDrop else { return }
        }
        showTransient(.device(event), duration: event.kind == .airDrop ? 4.5 : 3.5)
    }

    private func deviceBatteries(_ id: String, _ batteries: [DeviceEvent.Battery]) {
        guard case .device(var event)? = transient, event.id == id else { return }
        event.batteries = batteries
        showTransient(.device(event), duration: 3)
    }

    /// Tap on a device banner.
    func openDevice(_ event: DeviceEvent) {
        switch event.kind {
        case .airDrop:
            if let url = event.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .audio:
            _ = AssistantBridge.openSettings("sound")
        case .display:
            _ = AssistantBridge.openSettings("displays")
        }
    }

    // Swipes

    private func handleScroll(_ event: NSEvent) {
        guard pointerInside, event.hasPreciseScrollingDeltas else { return }
        if musicPanelOpen && showingOutputs { return }   // that list scrolls
        switch event.phase {
        case .began: swipe = .zero
        case .changed:
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            swipe.dx += event.scrollingDeltaX * sign
            swipe.dy += event.scrollingDeltaY * sign
        case .ended:
            defer { swipe = .zero }
            if abs(swipe.dx) > 40 && abs(swipe.dx) > abs(swipe.dy) * 1.3 {
                swapWithCompanion()
            } else if swipe.dy > 30 {
                collapse()      // fingers moved up, toward the notch
            } else if swipe.dy < -30 {
                expand()
            }
        default: break
        }
    }

    enum Preview: String, CaseIterable { case charging, lowBattery, volume, lock }

    /// Plays a feature's animation from the Settings window.
    func preview(_ preview: Preview) {
        switch preview {
        case .charging:
            showTransient(.charging(isAC: true, percent: lastPercent), duration: chargingDuration)
        case .lowBattery:
            showTransient(.lowBattery(percent: min(lastPercent, settings.lowBatteryThreshold)), duration: 3.5)
        case .volume:
            showTransient(.volume(level: systemVolume, muted: systemMuted), duration: hudDuration)
        case .lock:
            showTransient(.screenLocked(unlocked: false), duration: 1.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard self?.transient?.kind == .screenLocked else { return }
                self?.showTransient(.screenLocked(unlocked: true), duration: 0.9)
            }
        }
    }

    // MARK: - Playback controls

    func togglePlayPause() {
        guard nowPlaying != nil else { return }
        setPosition(position())
        isPlaying.toggle()   // optimistic; the follow-up poll corrects it
        pausedSince = isPlaying ? nil : Date()
        updateAudioTap()
        sendCommand("playpause")
    }

    func nextTrack() { sendCommand("next track") }

    /// Brings the music app forward (tap on the artwork).
    func openPlayer() {
        guard let source = nowPlaying?.source else { return }
        AppIcons.open(bundleID: source.rawValue, pid: nil)
    }

    func previousTrack() {
        // Music's "back track" restarts the song if >3 s in, like the system controls.
        sendCommand(nowPlaying?.source == .appleMusic ? "back track" : "previous track")
    }

    func seek(to seconds: Double) {
        let s = max(0, duration > 0 ? min(seconds, duration) : seconds)
        setPosition(s)
        sendCommand("set player position to \(s)")
    }

    func toggleShuffle() {
        guard let source = nowPlaying?.source else { return }
        shuffleOn.toggle()
        sendCommand(source == .appleMusic ? "set shuffle enabled to \(shuffleOn)" : "set shuffling to \(shuffleOn)")
    }

    func cycleRepeat() {
        guard let source = nowPlaying?.source else { return }
        if source == .appleMusic {
            repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
            sendCommand("set song repeat to \(repeatMode.rawValue)")
        } else {
            repeatMode = repeatMode == .off ? .all : .off
            sendCommand("set repeating to \(repeatMode == .all)")
        }
    }

    private func sendCommand(_ command: String) {
        guard let source = nowPlaying?.source else { return }
        musicLog.notice("Command → \(source.rawValue, privacy: .public): \(command, privacy: .public)")
        scriptQueue.async { [weak self] in
            guard let self else { return }
            _ = self.runAppleScript(self.guarded(source, "        \(command)", otherwise: ""))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.pollNowPlaying() }
        }
    }

    // MARK: - AirPlay / output

    func refreshAirPlayDevices() {
        let systemOutputs = {
            SystemAudio.outputDevices().map {
                OutputChoice(id: "ca-\($0.id)", name: $0.name, icon: Self.outputIcon(for: $0.name),
                             selected: $0.isDefault, kind: .coreAudio($0.id))
            }
        }
        guard nowPlaying?.source == .appleMusic else {
            airPlayDevices = systemOutputs()
            musicLog.notice("Outputs: \(self.airPlayDevices.count) system device(s)")
            return
        }
        let body = """
                set out to {}
                repeat with dv in (every AirPlay device whose available is true)
                    set kd to "speaker"
                    try
                        if kind of dv is computer then
                            set kd to "computer"
                        else if kind of dv is HomePod then
                            set kd to "homepod"
                        else if kind of dv is Apple TV then
                            set kd to "appletv"
                        else if kind of dv is Bluetooth device then
                            set kd to "bluetooth"
                        else if kind of dv is TV then
                            set kd to "tv"
                        end if
                    end try
                    set end of out to {(name of dv) as text, selected of dv, kd}
                end repeat
                return out
        """
        scriptQueue.async { [weak self] in
            guard let self else { return }
            guard let r = self.runAppleScript(self.guarded(.appleMusic, body, otherwise: "return {}")) else {
                DispatchQueue.main.async { self.airPlayDevices = systemOutputs() }
                return
            }
            var choices: [OutputChoice] = []
            if r.numberOfItems > 0 {
                for i in 1...r.numberOfItems {
                    guard let item = r.atIndex(i), let name = item.atIndex(1)?.stringValue else { continue }
                    let kind = item.atIndex(3)?.stringValue ?? "speaker"
                    let icon: String
                    switch kind {
                    case "computer": icon = "laptopcomputer"
                    case "homepod": icon = "homepod.fill"
                    case "appletv": icon = "appletv.fill"
                    case "bluetooth": icon = "headphones"
                    case "tv": icon = "tv"
                    default: icon = "hifispeaker.fill"
                    }
                    choices.append(OutputChoice(id: "ap-\(name)", name: name, icon: icon,
                                                selected: item.atIndex(2)?.booleanValue ?? false,
                                                kind: .musicAirPlay(name)))
                }
            }
            DispatchQueue.main.async {
                // Music lists nothing (or couldn't be asked): offer the Mac's own outputs instead.
                withAnimation(Self.islandSpring) { self.airPlayDevices = choices.isEmpty ? systemOutputs() : choices }
                self.musicLog.notice("Outputs: \(choices.count) AirPlay device(s) from Music, showing \(self.airPlayDevices.count)")
            }
        }
    }

    func selectOutput(_ choice: OutputChoice) {
        musicLog.notice("Output → \(choice.name, privacy: .public)")
        switch choice.kind {
        case .musicAirPlay(let name):
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            sendCommand("set current AirPlay devices to {AirPlay device \"\(escaped)\"}")
        case .coreAudio(let id):
            SystemAudio.setDefaultOutput(id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refreshAirPlayDevices() }
    }

    private static func outputIcon(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods") || n.contains("headphone") || n.contains("beats") { return "headphones" }
        if n.contains("macbook") || n.contains("speakers") { return "laptopcomputer" }
        if n.contains("homepod") { return "homepod.fill" }
        if n.contains("tv") { return "tv" }
        return "hifispeaker.fill"
    }

    // MARK: - Artwork

    private func fetchArtwork(for info: NowPlayingInfo) {
        let sig = info.signature
        guard !artworkRequestsInFlight.contains(sig), artworkAttempts[sig, default: 0] < 3 else { return }
        artworkRequestsInFlight.insert(sig)
        artworkAttempts[sig, default: 0] += 1

        scriptQueue.async { [weak self] in
            guard let self else { return }
            // Ask for the track's identity *and* its artwork in one script, so the
            // artwork can never be filed under a different song than it belongs to.
            let body: String
            switch info.source {
            case .appleMusic:
                body = """
                        set t to current track
                        set n to (name of t) as text
                        set a to (artist of t) as text
                        try
                            return {n, a, raw data of artwork 1 of t}
                        end try
                        return {n, a, ""}
                """
            case .spotify:
                body = """
                        set t to current track
                        return {(name of t) as text, (artist of t) as text, (artwork url of t) as text}
                """
            }

            let r = self.runAppleScript(self.guarded(info.source, body, otherwise: "return {}"))
            let gotTitle = r?.atIndex(1)?.stringValue ?? ""
            let gotArtist = r?.atIndex(2)?.stringValue ?? ""
            let gotSig = NowPlayingInfo(source: info.source, title: gotTitle.isEmpty ? "Unknown" : gotTitle,
                                        artist: gotArtist).signature
            let payload = r?.atIndex(3)

            let finish: (Data?, String) -> Void = { data, how in
                DispatchQueue.main.async {
                    self.artworkRequestsInFlight.remove(sig)
                    guard let data, NSImage(data: data) != nil else {
                        self.musicLog.notice("No artwork for \(info.title, privacy: .public) (\(how, privacy: .public))")
                        return
                    }
                    self.musicLog.notice("Artwork for \(info.title, privacy: .public) via \(how, privacy: .public): \(data.count) bytes")
                    self.storeArtwork(data, for: sig)
                }
            }

            // The player moved on before we asked: try again on a later poll.
            if r != nil && gotSig != sig {
                finish(nil, "track changed")
                return
            }

            switch info.source {
            case .appleMusic:
                if let data = payload?.data, data.count > 100, NSImage(data: data) != nil {
                    finish(data, "Music")
                } else {
                    // Streamed Apple Music tracks often have no local artwork.
                    self.fetchArtworkFromITunes(info) { finish($0, "iTunes Search") }
                }
            case .spotify:
                if let s = payload?.stringValue, let url = URL(string: s) {
                    URLSession.shared.dataTask(with: url) { data, _, _ in finish(data, "Spotify") }.resume()
                } else {
                    self.fetchArtworkFromITunes(info) { finish($0, "iTunes Search") }
                }
            }
        }
    }

    private func fetchArtworkFromITunes(_ info: NowPlayingInfo, completion: @escaping (Data?) -> Void) {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        let useAlbum = !info.album.isEmpty
        comps.queryItems = [
            URLQueryItem(name: "term", value: "\(info.artist) \(useAlbum ? info.album : info.title)"),
            URLQueryItem(name: "entity", value: useAlbum ? "album" : "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = comps.url else { completion(nil); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let small = first["artworkUrl100"] as? String,
                  let big = URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
            else { completion(nil); return }
            URLSession.shared.dataTask(with: big) { d, _, _ in completion(d) }.resume()
        }.resume()
    }

    private func storeArtwork(_ data: Data, for sig: String) {
        artworkCache[sig] = data
        let palette = ArtworkPalette.colors(from: data)
        paletteCache[sig] = palette
        // The track that was waiting for this artwork can show now, all at once.
        if pendingTrack?.info.signature == sig { flushPendingTrack(); return }
        guard let info = nowPlaying, info.signature == sig else { return }
        withAnimation(Motion.ease(0.3)) {
            artworkImage = NSImage(data: data)
            artworkColors = palette
        }
        if music != nil {
            setMusic(.music(title: info.title, artist: info.artist, artwork: data))
        }
    }

    // MARK: - Debug hooks
    #if DEBUG
    /// Lets the island be exercised from a shell, e.g. to test the charging flow:
    /// post distributed notification "com.gng.MacNotch.debug" with object "plug".
    private func setupDebugHooks() {
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.gng.MacNotch.debug"), object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let command = note.object as? String else { return }
            self.islandLog.notice("Debug command: \(command, privacy: .public)")
            if command.hasPrefix("settings:") {
                // "settings:<page>:<png path>": open Settings on a page and save a picture of it.
                let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
                guard parts.count == 3, let page = SettingsPage(rawValue: parts[1]) else { return }
                NotificationCenter.default.post(name: .macNotchShowUpdates, object: page)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    guard let view = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible && $0.frame.width >= 600 })?.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                        self.islandLog.notice("Settings snapshot: no window"); return
                    }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[2]))) != nil
                    self.islandLog.notice("Settings snapshot \(ok ? "written" : "failed", privacy: .public)")
                }
                return
            }
            if command.hasPrefix("film:") {
                // "film:<dir>:<frames>": grab the island window as it's composited on
                // screen (real animation state), every 1/30 s.
                let parts = command.split(separator: ":").map(String.init)
                guard parts.count == 3, let frames = Int(parts[2]),
                      let window = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }),
                      let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
                typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let grab = unsafeBitCast(sym, to: Grab.self)
                let id = UInt32(window.windowNumber)
                for i in 0..<frames {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) / 30) {
                        // optionIncludingWindow = 1 << 3, boundsIgnoreFraming = 1 << 0
                        guard let image = grab(.null, 1 << 3, id, 1 << 0)?.takeRetainedValue() else { return }
                        let rep = NSBitmapImageRep(cgImage: image)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(parts[1])/f\(String(format: "%03d", i)).png"))
                    }
                }
                return
            }
            if command.hasPrefix("snapshot:") {
                // Render the island window to a PNG so its layout can be checked.
                let path = String(command.dropFirst("snapshot:".count))
                if let view = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    self.islandLog.notice("Snapshot written to \(path, privacy: .public)")
                }
                return
            }
            switch command {
            case "siri-down": self.assistantKey(down: true)
            case "siri-up": self.assistantKey(down: false)
            case let c where c.hasPrefix("ask:"):
                self.showTransient(.assistant, duration: nil)
                self.assistant.ask(String(c.dropFirst(4)))
            case let c where c.hasPrefix("preview:"):
                if let p = Preview(rawValue: String(c.dropFirst(8))) { self.preview(p) }
            case "airplay": self.showingOutputs.toggle()
            case "panel-close": withAnimation(Motion.spring(0.36, 0.86)) { self.musicPanelOpen = false }
            case "lock": self.screenLocked()
            case "unlock": self.screenUnlocked()
            case "update-check": Task { await Updater.shared.check(userInitiated: false) }
            case "update-install": if case .available(let r) = Updater.shared.state { Updater.shared.install(r) }
            case "update": self.showTransient(.update(version: "9.9", installed: false), duration: 4)
            case "updated": self.showTransient(.update(version: AppVersion.current.description, installed: true), duration: 4)
            case "plug": self.showTransient(.charging(isAC: true, percent: self.lastPercent), duration: self.chargingDuration)
            case "volume": self.showTransient(.volume(level: self.systemVolume, muted: self.systemMuted), duration: self.hudDuration)
            case "brightness": self.showTransient(.brightness(level: DisplayBrightness.get() ?? 0.5), duration: self.hudDuration)
            case "panel": withAnimation(Motion.spring(0.42, 0.78)) { self.musicPanelOpen = true }
            case let c where c.hasPrefix("fakemusic"):
                // A song without a player, to try the island with two activities.
                // "fakemusic:<title>|<artist>" sets the text.
                let parts = c.dropFirst("fakemusic".count).drop { $0 == ":" }.split(separator: "|").map(String.init)
                self.artworkImage = NSApp.applicationIconImage
                self.isPlaying = true
                self.setMusic(.music(title: parts.first ?? "Test Song", artist: parts.count > 1 ? parts[1] : "Test Artist", artwork: nil))
            case "peek": self.expandMusicBriefly(after: 0)
            case "nomusic": self.clearMusic()
            case let c where c.hasPrefix("timer:"): _ = AssistantBridge.setTimer(Int(c.dropFirst(6)) ?? 60, "Pasta")
            case "stopwatch": _ = AssistantBridge.stopwatch(start: true)
            case "stopwatch-stop": _ = AssistantBridge.stopwatch(start: false)
            case "livepause", "livelap":
                if case .live(let item)? = self.currentActivity {
                    if command == "livepause" { self.togglePauseLive(item) } else { self.lapLive(item) }
                }
            case "fakecall":
                self.upsertLive(LiveItem(id: "mic:com.apple.FaceTime", style: .call, title: "FaceTime", subtitle: "Call",
                                         icon: "phone.fill", tint: .green, started: Date().addingTimeInterval(-75),
                                         bundleID: "com.apple.FaceTime"))
            case "endcall": self.endLive("mic:com.apple.FaceTime")
            case let c where c.hasPrefix("device:"):
                let name = String(c.dropFirst(7))
                self.showDevice(DeviceEvent(id: "audio:test", kind: .audio, title: name, subtitle: "Connected",
                                            icon: DeviceMonitor.icon(forAudioName: name),
                                            batteries: [.init(label: "L", percent: 84), .init(label: "R", percent: 79),
                                                        .init(label: "Case", percent: 52)]))
            case "display":
                self.showDevice(DeviceEvent(id: "display:test", kind: .display, title: "Living Room TV",
                                            subtitle: "Mirroring", icon: "airplayvideo"))
            case "airdrop":
                self.showDevice(DeviceEvent(id: "airdrop:test", kind: .airDrop, title: "IMG_2048.HEIC",
                                            subtitle: "AirDrop", icon: "square.and.arrow.down.fill"))
            case "swap": self.swapWithCompanion()
            case "collapse": self.collapse()
            case "expand": self.expand()
            case "state":
                self.islandLog.notice("Live: companion=\(self.companion?.key ?? "nil", privacy: .public) items=\(self.liveItems.map(\.id).joined(separator: ","), privacy: .public) expanded=\(self.liveExpanded)")
                self.islandLog.notice("State: current=\(self.currentActivity.map { String(describing: $0.kind) } ?? "nil", privacy: .public) out=\(self.isOut) base=\(self.baseActivity.map { String(describing: $0.kind) } ?? "nil", privacy: .public) transient=\(self.transient.map { String(describing: $0.kind) } ?? "nil", privacy: .public) panel=\(self.musicPanelOpen) volume=\(self.systemVolume) brightness=\(DisplayBrightness.get() ?? -1) airplay=\(self.airPlayDevices.map(\.name).joined(separator: ","), privacy: .public)")
            default: break
            }
        })
    }
    #endif
}
