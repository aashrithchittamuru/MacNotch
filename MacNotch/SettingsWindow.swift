// SettingsWindow.swift
// The window that opens when MacNotch is clicked in the Dock (or launched again).
// While it's open the app shows in the Dock and ⌘-Tab like a normal app; once it's
// closed MacNotch goes back to living only in the notch.

import SwiftUI
import AppKit
import AVFoundation
import Speech
import ServiceManagement
import ApplicationServices
import Combine

// MARK: - Window

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let manager: ActivityManager

    init(manager: ActivityManager) {
        self.manager = manager
    }

    func show() {
        if window == nil {
            let view = SettingsView()
                .environmentObject(AppSettings.shared)
                .environmentObject(manager)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "MacNotch Settings"
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.contentViewController = NSHostingController(rootView: view)
            window.setContentSize(NSSize(width: 760, height: 540))
            window.minSize = NSSize(width: 680, height: 460)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("MacNotchSettings")
            self.window = window
        }
        // Show in the Dock and app switcher while settings are open.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    var isVisible: Bool { window?.isVisible == true }

    func windowWillClose(_ notification: Notification) {
        // Back to a notch-only app.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }
}

// MARK: - Root view

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, animations, music, live, battery, controls, lock, assistant, permissions, updates, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .animations: return "Animations"
        case .music: return "Now Playing"
        case .live: return "Live Activities"
        case .battery: return "Battery"
        case .controls: return "Volume & Brightness"
        case .lock: return "Lock Screen"
        case .assistant: return "Voice Assistant"
        case .permissions: return "Permissions"
        case .updates: return "Updates"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .animations: return "wand.and.stars"
        case .music: return "music.note"
        case .live: return "circle.grid.2x1.right.filled"
        case .battery: return "battery.75percent"
        case .controls: return "speaker.wave.2.fill"
        case .lock: return "lock.fill"
        case .assistant: return "waveform"
        case .permissions: return "hand.raised.fill"
        case .updates: return "arrow.down.circle.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .animations: return .purple
        case .music: return .pink
        case .live: return .orange
        case .battery: return .green
        case .controls: return .blue
        case .lock: return .indigo
        case .assistant: return .orange
        case .permissions: return .teal
        case .updates: return .cyan
        case .about: return .secondary
        }
    }
}

/// Which page Settings shows, so other parts of the app can open a specific one.
final class SettingsNavigation: ObservableObject {
    static let shared = SettingsNavigation()
    @Published var page: SettingsPage = .general
}

struct SettingsView: View {
    @ObservedObject private var navigation = SettingsNavigation.shared

    private var page: SettingsPage { navigation.page }

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding(get: { navigation.page },
                                                           set: { if let p = $0 { navigation.page = p } })) { page in
                Label {
                    Text(page.title)
                } icon: {
                    Image(systemName: page.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(page.tint.gradient))
                }
                .tag(page)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
        } detail: {
            Group {
                switch page {
                case .general: GeneralPage()
                case .animations: AnimationsPage()
                case .music: MusicPage()
                case .live: LiveActivitiesPage()
                case .battery: BatteryPage()
                case .controls: ControlsPage()
                case .lock: LockPage()
                case .assistant: AssistantPage()
                case .permissions: PermissionsPage()
                case .updates: UpdatesPage()
                case .about: AboutPage()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(page.title)
        }
    }
}

// MARK: - Pages

private struct GeneralPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open MacNotch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                Text("Click MacNotch in the Dock or open it again at any time to come back to these settings.")
            }

            Section("Show in the island") {
                Toggle("Now Playing", isOn: $settings.showNowPlaying)
                Toggle("Charging", isOn: $settings.showCharging)
                Toggle("Fully charged", isOn: $settings.showFullyCharged)
                Toggle("Low battery", isOn: $settings.showLowBattery)
                Toggle("Volume", isOn: $settings.showVolume)
                Toggle("Brightness", isOn: $settings.showBrightness)
                Toggle("Lock & unlock", isOn: $settings.showLockScreen)
                Toggle("Voice assistant (hold the mic key)", isOn: $settings.assistantEnabled)
                Toggle("Calls & recordings", isOn: $settings.showAppSessions)
                Toggle("Headphones & displays", isOn: $settings.showDevices)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset All Settings…", role: .destructive) { confirmReset() }
                }
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Every option goes back to how MacNotch first started. Open at login and permissions aren't changed."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { settings.resetToDefaults() }
    }
}

private struct AnimationsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var manager: ActivityManager

    var body: some View {
        Form {
            Section {
                Picker("Speed", selection: $settings.animationSpeed) {
                    ForEach(AppSettings.AnimationSpeed.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Bouncy", isOn: $settings.bouncy)
            } header: {
                Text("Motion")
            } footer: {
                Text("Bouncy gives the island a little elastic overshoot as it grows, like the iPhone's Dynamic Island. Turn it off for a smooth, settled motion.")
            }

            Section {
                HStack(spacing: 10) {
                    PreviewButton(title: "Charging", symbol: "bolt.fill") { manager.preview(.charging) }
                    PreviewButton(title: "Volume", symbol: "speaker.wave.2.fill") { manager.preview(.volume) }
                    PreviewButton(title: "Low battery", symbol: "battery.25percent") { manager.preview(.lowBattery) }
                    PreviewButton(title: "Lock", symbol: "lock.fill") { manager.preview(.lock) }
                }
            } header: {
                Text("Preview")
            } footer: {
                Text("Plays the animation in the notch with your current settings.")
            }
        }
    }
}

private struct PreviewButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.bordered)
    }
}

private struct MusicPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show what's playing", isOn: $settings.showNowPlaying)
            }
            Section("Players") {
                Toggle("Apple Music", isOn: $settings.appleMusic)
                Toggle("Spotify", isOn: $settings.spotify)
            }
            .disabled(!settings.showNowPlaying)

            Section {
                LabeledContent("Open controls after hovering for") {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0.05...1.0, step: 0.05).frame(width: 160)
                        Text(String(format: "%.2f s", settings.hoverDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle("Show the song title when the track changes", isOn: $settings.peekOnTrackChange)
                Picker("Hide a paused song after", selection: $settings.hidePausedAfter) {
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("5 minutes").tag(300.0)
                    Text("15 minutes").tag(900.0)
                    Text("Never").tag(0.0)
                }
            } header: {
                Text("Behaviour")
            }
            .disabled(!settings.showNowPlaying)

            Section {
                Toggle("Bars follow the actual audio", isOn: $settings.liveBars)
            } footer: {
                Text("Listens to the music's sound so the bars move with it. macOS shows a purple recording dot in the menu bar while this is on; turn it off to use a beat-matched animation instead.")
            }
            .disabled(!settings.showNowPlaying)
        }
    }
}

private struct BatteryPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show when the charger is connected", isOn: $settings.showCharging)
                Toggle("Show when fully charged", isOn: $settings.showFullyCharged)
            }
            Section {
                Toggle("Warn when the battery is low", isOn: $settings.showLowBattery)
                LabeledContent("Warn at") {
                    HStack {
                        Slider(value: Binding(get: { Double(settings.lowBatteryThreshold) },
                                              set: { settings.lowBatteryThreshold = Int($0) }),
                               in: 5...50, step: 5).frame(width: 160)
                        Text("\(settings.lowBatteryThreshold)%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                .disabled(!settings.showLowBattery)
            } header: {
                Text("Low battery")
            } footer: {
                Text("You're warned once at this level, and again at 10% and 5% if they're lower.")
            }
        }
    }
}

private struct ControlsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show volume changes in the island", isOn: $settings.showVolume)
                Toggle("Show brightness changes in the island", isOn: $settings.showBrightness)
            } footer: {
                Text("When one is off, macOS shows its usual pop-up for it instead.")
            }
            Section {
                LabeledContent("Keep the banner up for") {
                    HStack {
                        Slider(value: $settings.hudDuration, in: 0.8...4.0, step: 0.2).frame(width: 160)
                        Text(String(format: "%.1f s", settings.hudDuration)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            } footer: {
                Text("Tip: hold Shift and Option while pressing a volume or brightness key for finer steps.")
            }
            .disabled(!settings.showVolume && !settings.showBrightness)
        }
    }
}

private struct LockPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show a lock in the island when the Mac locks", isOn: $settings.showLockScreen)
            } footer: {
                Text("The island stays visible on the lock screen and the lock springs open when you unlock.")
            }
        }
    }
}

private struct LiveActivitiesPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var copied = false

    static let example = "open -g \"macnotch://activity?id=pizza&title=Pizza&subtitle=Out%20for%20delivery&icon=bicycle&color=orange&minutes=12\""

    var body: some View {
        Form {
            Section {
                Toggle("Show a second activity beside the island", isOn: $settings.showSecondActivity)
            } footer: {
                Text("When two things are going on, say charging while music plays, the newer one fills the island and the other waits in a small circle on its right that moves with it. Click the circle, or swipe sideways on the island with two fingers, to swap them. Swipe up to tuck a banner away, down to open the large view.")
            }
            Section("Apps") {
                Toggle("Calls and recordings", isOn: $settings.showAppSessions)
            }
            Section {
                Toggle("Timers and the stopwatch from the Clock app", isOn: $settings.showClock)
            } header: {
                Text("Timers")
            } footer: {
                Text("Timers and the stopwatch you start in Clock, with Siri or with MacNotch's voice assistant count down (or up) live in the island. Pause, resume and lap from the island's large view. A paused one leaves the island after 30 seconds.")
            }
            Section {
                Toggle("AirPods, headphones and speakers connecting", isOn: $settings.showDevices)
                Toggle("Displays, AirPlay and Sidecar", isOn: $settings.showDisplays)
                Toggle("Files arriving by AirDrop", isOn: $settings.showAirDrop)
            } header: {
                Text("Devices")
            } footer: {
                Text("AirDrop needs access to your Downloads folder; macOS asks the first time.")
            }
            Section {
                Toggle("Let other apps and scripts start live activities", isOn: $settings.allowExternalActivities)
                if settings.allowExternalActivities {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Self.example)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                        Button(copied ? "Copied" : "Copy Example") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.example, forType: .string)
                            copied = true
                        }
                    }
                }
            } header: {
                Text("Developers")
            } footer: {
                Text("Open a macnotch://activity link (from Terminal, a script or the Shortcuts app) to show a delivery, a ride, a score or a build in the island. Send the same id again to update it, and macnotch://activity/end?id=… to finish it. The README lists every option.")
            }
        }
    }
}

private struct AssistantPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Hold the microphone key to talk to MacNotch", isOn: $settings.assistantEnabled)
            } footer: {
                Text("Turn this off to give the microphone key back to macOS (Siri or Dictation).")
            }
            Section("Try saying") {
                ForEach(["Open Wi‑Fi settings", "Set a timer for 10 minutes", "Start the stopwatch", "Turn on Dark Mode",
                         "What's my battery?", "Remind me to call home at 6", "How many legs does a spider have?"],
                        id: \.self) { example in
                    Label(example, systemImage: "quote.bubble").foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Speech is recognised on your Mac and answered by Apple Intelligence's on-device model; nothing is sent to a server. Apple Intelligence has to be turned on in System Settings.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PermissionsPage: View {
    @State private var accessibility = AXIsProcessTrusted()
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var speech = SFSpeechRecognizer.authorizationStatus()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                PermissionRow(title: "Accessibility",
                              detail: "Volume, brightness and microphone keys",
                              granted: accessibility,
                              pane: "Privacy_Accessibility")
                PermissionRow(title: "Microphone",
                              detail: "Voice assistant",
                              granted: microphone == .authorized,
                              pane: "Privacy_Microphone")
                PermissionRow(title: "Speech Recognition",
                              detail: "Voice assistant",
                              granted: speech == .authorized,
                              pane: "Privacy_SpeechRecognition")
                PermissionRow(title: "Automation",
                              detail: "Music, Spotify and System Events (asked for the first time they're used)",
                              granted: nil,
                              pane: "Privacy_Automation")
            } footer: {
                Text("MacNotch only reacts to the volume, brightness and microphone keys. It never reads or records your typing.")
            }
        }
        .onReceive(timer) { _ in refresh() }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        accessibility = AXIsProcessTrusted()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        speech = SFSpeechRecognizer.authorizationStatus()
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    /// nil = macOS doesn't let apps check this one.
    let granted: Bool?
    let pane: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted == true ? "checkmark.circle.fill" : granted == false ? "exclamationmark.circle.fill" : "circle.dashed")
                .font(.system(size: 18))
                .foregroundStyle(granted == true ? .green : granted == false ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted != true {
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct UpdatesPage: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MacNotch \(AppVersion.current.description)").font(.headline)
                        statusLine
                    }
                    Spacer()
                    Button("Check Now") { Task { await updater.check(userInitiated: true) } }
                        .disabled(isBusy)
                }
                .padding(.vertical, 4)
                Toggle("Check for updates automatically", isOn: $updater.automaticChecks)
            } footer: {
                Text("MacNotch looks for new versions on GitHub once a day. Updates install in place and keep your settings and permissions.")
            }

            switch updater.state {
            case .available(let release):
                Section("\(release.title) is available") {
                    if !release.notes.isEmpty {
                        ScrollView {
                            Text(Self.formatted(release.notes))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 200)
                    }
                    HStack {
                        Button("Release Notes") { NSWorkspace.shared.open(release.pageURL) }
                        Button("Skip This Version") { updater.skip(release) }
                        Spacer()
                        Button("Install and Relaunch") { updater.install(release) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            case .downloading(let fraction):
                Section {
                    ProgressView(value: fraction) { Text("Downloading…") }
                }
            case .installing:
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Installing. MacNotch will reopen in a moment.")
                    }
                }
            case .failed(let message):
                Section {
                    Text(message).foregroundStyle(.red)
                    Button("Open the Releases Page") {
                        NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repository)/releases/latest")!)
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    private var isBusy: Bool {
        switch updater.state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch updater.state {
        case .checking:
            Text("Checking for updates…").foregroundStyle(.secondary)
        case .upToDate:
            Text("You're up to date.").foregroundStyle(.secondary)
        case .available(let release):
            Text("Version \(release.version.description) is available.").foregroundStyle(.blue)
        default:
            if let date = updater.lastChecked {
                Text("Last checked \(date.formatted(.relative(presentation: .named))).").foregroundStyle(.secondary)
            } else {
                Text("Not checked yet.").foregroundStyle(.secondary)
            }
        }
    }

    /// Release notes are Markdown; show them formatted (headings become bold lines).
    static func formatted(_ markdown: String) -> AttributedString {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") { return "**" + trimmed.drop(while: { $0 == "#" || $0 == " " }) + "**" }
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    let indent = line.prefix(while: { $0 == " " })
                    return indent + "• " + trimmed.dropFirst(2)
                }
                return String(line)
            }
            .joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: lines, options: options)) ?? AttributedString(markdown)
    }
}

private struct AboutPage: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("MacNotch").font(.system(size: 26, weight: .bold))
            Text(version).foregroundStyle(.secondary)
            Text("A Dynamic Island for your MacBook's notch.")
                .foregroundStyle(.secondary)
            Text("Built by Aashrith Narayan Reddy Chittamuru")
                .font(.callout)
                .padding(.top, 4)
            Spacer()
            Button("Quit MacNotch") { NSApp.terminate(nil) }
                .controlSize(.large)
            Spacer().frame(height: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
