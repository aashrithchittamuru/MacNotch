// AppSettings.swift
// Everything the user can change in the Settings window, saved in UserDefaults.
// The island reads these at the moment it decides what to show, so changes apply
// immediately.

import SwiftUI
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum AnimationSpeed: String, CaseIterable, Identifiable {
        case relaxed, normal, snappy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .relaxed: return "Relaxed"
            case .normal: return "Normal"
            case .snappy: return "Snappy"
            }
        }
        /// Multiplies every animation's duration.
        var factor: Double {
            switch self {
            case .relaxed: return 1.45
            case .normal: return 1.0
            case .snappy: return 0.7
            }
        }
    }

    private let store = UserDefaults.standard

    // MARK: Animations
    @Published var animationSpeed: AnimationSpeed { didSet { store.set(animationSpeed.rawValue, forKey: Key.animationSpeed) } }
    @Published var bouncy: Bool { didSet { store.set(bouncy, forKey: Key.bouncy) } }

    // MARK: Now Playing
    @Published var showNowPlaying: Bool { didSet { store.set(showNowPlaying, forKey: Key.showNowPlaying) } }
    @Published var appleMusic: Bool { didSet { store.set(appleMusic, forKey: Key.appleMusic) } }
    @Published var spotify: Bool { didSet { store.set(spotify, forKey: Key.spotify) } }
    @Published var peekOnTrackChange: Bool { didSet { store.set(peekOnTrackChange, forKey: Key.peekOnTrackChange) } }
    @Published var liveBars: Bool { didSet { store.set(liveBars, forKey: Key.liveBars) } }
    /// Seconds of hovering before the controls panel opens.
    @Published var hoverDelay: Double { didSet { store.set(hoverDelay, forKey: Key.hoverDelay) } }
    /// Seconds a paused song stays in the island (0 = until the player quits).
    @Published var hidePausedAfter: Double { didSet { store.set(hidePausedAfter, forKey: Key.hidePausedAfter) } }

    // MARK: Battery
    @Published var showCharging: Bool { didSet { store.set(showCharging, forKey: Key.showCharging) } }
    @Published var showFullyCharged: Bool { didSet { store.set(showFullyCharged, forKey: Key.showFullyCharged) } }
    @Published var showLowBattery: Bool { didSet { store.set(showLowBattery, forKey: Key.showLowBattery) } }
    @Published var lowBatteryThreshold: Int { didSet { store.set(lowBatteryThreshold, forKey: Key.lowBatteryThreshold) } }

    // MARK: Volume & brightness
    @Published var showVolume: Bool { didSet { store.set(showVolume, forKey: Key.showVolume) } }
    @Published var showBrightness: Bool { didSet { store.set(showBrightness, forKey: Key.showBrightness) } }
    /// Seconds the volume / brightness banner stays up.
    @Published var hudDuration: Double { didSet { store.set(hudDuration, forKey: Key.hudDuration) } }

    // MARK: Lock screen & assistant
    @Published var showLockScreen: Bool { didSet { store.set(showLockScreen, forKey: Key.showLockScreen) } }
    @Published var assistantEnabled: Bool { didSet { store.set(assistantEnabled, forKey: Key.assistantEnabled) } }

    // MARK: Live activities
    /// A second activity rides along as a bubble on the island's right.
    @Published var showSecondActivity: Bool { didSet { store.set(showSecondActivity, forKey: Key.showSecondActivity) } }
    /// Timers and the stopwatch from the Clock app (and Siri).
    @Published var showClock: Bool { didSet { store.set(showClock, forKey: Key.showClock) } }
    /// Calls and recordings: apps using the microphone.
    @Published var showAppSessions: Bool { didSet { store.set(showAppSessions, forKey: Key.showAppSessions) } }
    /// Orange (microphone) and green (camera) dots beside the island.
    /// AirPods, Beats, Bluetooth speakers and AirPlay audio connecting.
    @Published var showDevices: Bool { didSet { store.set(showDevices, forKey: Key.showDevices) } }
    /// Monitors, AirPlay / Sidecar displays and mirroring.
    @Published var showDisplays: Bool { didSet { store.set(showDisplays, forKey: Key.showDisplays) } }
    /// Files arriving by AirDrop (needs access to Downloads).
    @Published var showAirDrop: Bool { didSet { store.set(showAirDrop, forKey: Key.showAirDrop) } }
    /// Other apps and scripts may start live activities (macnotch:// links).
    @Published var allowExternalActivities: Bool { didSet { store.set(allowExternalActivities, forKey: Key.allowExternalActivities) } }

    private enum Key {
        static let animationSpeed = "animationSpeed", bouncy = "bouncy"
        static let showNowPlaying = "showNowPlaying", appleMusic = "appleMusic", spotify = "spotify"
        static let peekOnTrackChange = "peekOnTrackChange", liveBars = "liveBars"
        static let hoverDelay = "hoverDelay", hidePausedAfter = "hidePausedAfter"
        static let showCharging = "showCharging", showFullyCharged = "showFullyCharged"
        static let showLowBattery = "showLowBattery", lowBatteryThreshold = "lowBatteryThreshold"
        static let showVolume = "showVolume", showBrightness = "showBrightness", hudDuration = "hudDuration"
        static let showLockScreen = "showLockScreen", assistantEnabled = "assistantEnabled"
        static let showSecondActivity = "showSecondActivity", showAppSessions = "showAppSessions"
        static let showDevices = "showDevices", showDisplays = "showDisplays"
        static let showAirDrop = "showAirDrop", allowExternalActivities = "allowExternalActivities"
        static let showClock = "showClock"
    }

    static let defaults: [String: Any] = [
        Key.animationSpeed: AnimationSpeed.normal.rawValue, Key.bouncy: true,
        Key.showNowPlaying: true, Key.appleMusic: true, Key.spotify: true,
        Key.peekOnTrackChange: true, Key.liveBars: true,
        Key.hoverDelay: 0.22, Key.hidePausedAfter: 60.0,
        Key.showCharging: true, Key.showFullyCharged: true,
        Key.showLowBattery: true, Key.lowBatteryThreshold: 20,
        Key.showVolume: true, Key.showBrightness: true, Key.hudDuration: 1.6,
        Key.showLockScreen: true, Key.assistantEnabled: true,
        Key.showSecondActivity: true, Key.showAppSessions: true,
        Key.showDevices: true, Key.showDisplays: true, Key.showAirDrop: false, Key.allowExternalActivities: true,
        Key.showClock: true,
    ]

    private init() {
        store.register(defaults: Self.defaults)
        animationSpeed = AnimationSpeed(rawValue: store.string(forKey: Key.animationSpeed) ?? "") ?? .normal
        bouncy = store.bool(forKey: Key.bouncy)
        showNowPlaying = store.bool(forKey: Key.showNowPlaying)
        appleMusic = store.bool(forKey: Key.appleMusic)
        spotify = store.bool(forKey: Key.spotify)
        peekOnTrackChange = store.bool(forKey: Key.peekOnTrackChange)
        liveBars = store.bool(forKey: Key.liveBars)
        hoverDelay = store.double(forKey: Key.hoverDelay)
        hidePausedAfter = store.double(forKey: Key.hidePausedAfter)
        showCharging = store.bool(forKey: Key.showCharging)
        showFullyCharged = store.bool(forKey: Key.showFullyCharged)
        showLowBattery = store.bool(forKey: Key.showLowBattery)
        lowBatteryThreshold = store.integer(forKey: Key.lowBatteryThreshold)
        showVolume = store.bool(forKey: Key.showVolume)
        showBrightness = store.bool(forKey: Key.showBrightness)
        hudDuration = store.double(forKey: Key.hudDuration)
        showLockScreen = store.bool(forKey: Key.showLockScreen)
        assistantEnabled = store.bool(forKey: Key.assistantEnabled)
        showSecondActivity = store.bool(forKey: Key.showSecondActivity)
        showAppSessions = store.bool(forKey: Key.showAppSessions)
        showDevices = store.bool(forKey: Key.showDevices)
        showDisplays = store.bool(forKey: Key.showDisplays)
        showAirDrop = store.bool(forKey: Key.showAirDrop)
        allowExternalActivities = store.bool(forKey: Key.allowExternalActivities)
        showClock = store.bool(forKey: Key.showClock)
    }

    func resetToDefaults() {
        for key in Self.defaults.keys { store.removeObject(forKey: key) }
        let fresh = AppSettings()   // reads the registered defaults
        animationSpeed = fresh.animationSpeed; bouncy = fresh.bouncy
        showNowPlaying = fresh.showNowPlaying; appleMusic = fresh.appleMusic; spotify = fresh.spotify
        peekOnTrackChange = fresh.peekOnTrackChange; liveBars = fresh.liveBars
        hoverDelay = fresh.hoverDelay; hidePausedAfter = fresh.hidePausedAfter
        showCharging = fresh.showCharging; showFullyCharged = fresh.showFullyCharged
        showLowBattery = fresh.showLowBattery; lowBatteryThreshold = fresh.lowBatteryThreshold
        showVolume = fresh.showVolume; showBrightness = fresh.showBrightness; hudDuration = fresh.hudDuration
        showLockScreen = fresh.showLockScreen; assistantEnabled = fresh.assistantEnabled
        showSecondActivity = fresh.showSecondActivity; showAppSessions = fresh.showAppSessions
        showDevices = fresh.showDevices; showDisplays = fresh.showDisplays
        showAirDrop = fresh.showAirDrop; allowExternalActivities = fresh.allowExternalActivities
        showClock = fresh.showClock
    }
}

/// The island's animations, scaled by the chosen speed (and with or without bounce).
enum Motion {
    private static var settings: AppSettings { .shared }
    static var factor: Double { settings.animationSpeed.factor }

    static func spring(_ response: Double, _ damping: Double) -> Animation {
        .spring(response: response * factor, dampingFraction: settings.bouncy ? damping : max(damping, 0.98))
    }
    static func ease(_ duration: Double) -> Animation { .easeInOut(duration: duration * factor) }
    static func easeOut(_ duration: Double) -> Animation { .easeOut(duration: duration * factor) }
    /// A pause that belongs to an animation (e.g. waiting for a collapse to finish).
    static func delay(_ seconds: Double) -> Double { seconds * factor }
}
