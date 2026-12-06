import SwiftUI
import AppKit
import Combine

// Simple Haptic manager (unchanged)
class HapticManager {
    static let shared = HapticManager()
    private var lastHapticTime: Date = .distantPast
    private let hapticCooldown: TimeInterval = 0.5
    func triggerHaptic() {
        let now = Date()
        guard now.timeIntervalSince(lastHapticTime) >= hapticCooldown else { return }
        lastHapticTime = now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
}

// MARK: - NotchContentView
struct NotchContentView: View {
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    @EnvironmentObject private var activityManager: ActivityManager
    @State private var isHovered = false

    var body: some View {
        ZStack {
            if let activity = activityManager.currentActivity {
                contentForActivity(activity)
            } else {
                idleContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func hoverChanged(_ hovered: Bool) {
        activityManager.pointerInside = hovered
        withAnimation(Motion.spring(0.3, 0.8)) { isHovered = hovered }
        if hovered { HapticManager.shared.triggerHaptic() }
    }

    private var idleContent: some View {
        // Stays perfectly still while Spotlight is open.
        let grow = isHovered && !activityManager.spotlightActive
        return CustomNotchShape()
            .fill(Color.black)
            .frame(width: grow ? initialWidth + 10 : initialWidth,
                   height: grow ? initialHeight + 2 : initialHeight)
            .contentShape(CustomNotchShape())
            .onHover(perform: hoverChanged)
    }

    @ViewBuilder
    private func contentForActivity(_ activity: Activity) -> some View {
        let isOut = activityManager.isOut
        switch activity {
        case .charging(let isAC, let percent):
            ChargingView(isOut: isOut, isHovered: isHovered, isAC: isAC, percent: percent,
                         initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .lowBattery(let percent):
            LowBatteryView(isOut: isOut, isHovered: isHovered, percent: percent,
                           initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .update(let version, let installed):
            UpdateBannerView(isOut: isOut, isHovered: isHovered, version: version, installed: installed,
                             initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .music(let title, let artist, _):
            MusicView(isOut: isOut, isHovered: isHovered, isExpanded: activityManager.musicExpanded,
                      title: title, artist: artist,
                      initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .chargedComplete:
            ChargedCompleteView(isOut: isOut, initialWidth: initialWidth, initialHeight: initialHeight,
                                onHoverChange: hoverChanged)

        case .screenLocked(let unlocked):
            LockView(isOut: isOut, unlocked: unlocked, initialWidth: initialWidth, initialHeight: initialHeight,
                     onHoverChange: hoverChanged)

        case .volume(let level, let muted):
            LevelHUDView(isOut: isOut, icon: Self.volumeIcon(level: level, muted: muted),
                         level: muted ? 0 : level,
                         initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .assistant:
            AssistantView(isOut: isOut, assistant: activityManager.assistant,
                          initialWidth: initialWidth, initialHeight: initialHeight,
                          onDismiss: { activityManager.dismissAssistant() }, onHoverChange: hoverChanged)

        case .brightness(let level):
            LevelHUDView(isOut: isOut, icon: level < 0.5 ? "sun.min.fill" : "sun.max.fill",
                         level: level,
                         initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)
        }
    }

    static func volumeIcon(level: Float, muted: Bool) -> String {
        if muted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

/// Content fades and blurs as the island tucks back into the notch.
private extension View {
    func tucked(_ isOut: Bool) -> some View {
        opacity(isOut ? 1 : 0)
            .blur(radius: isOut ? 0 : 6)
    }
}

// MARK: - ChargingView
struct ChargingView: View {
    let isOut: Bool
    let isHovered: Bool
    let isAC: Bool
    let percent: Int
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    private var currentWidth: CGFloat {
        (isOut ? initialWidth + 140 : initialWidth) + (isHovered ? 10 : 0)
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: currentWidth, height: initialHeight)
            .overlay(
                HStack {
                    Text(isAC ? "Charging" : "On Battery")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.leading, 12)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("\(percent)%")
                            .font(.system(size: 10))
                        Image(systemName: isAC ? "battery.100.bolt" : "battery.100")
                            .font(.system(size: 15))
                    }
                    .foregroundColor(isAC ? .green : .white)
                    .padding(.trailing, 12)
                }
                .tucked(isOut)
            )
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
    }
}

// MARK: - Volume / brightness HUD
struct LevelHUDView: View {
    let isOut: Bool
    let icon: String
    let level: Float
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: isOut ? initialWidth + 140 : initialWidth, height: initialHeight)
            .overlay(
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 22, alignment: .leading)
                        .padding(.leading, 13)
                    Spacer()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.2))
                            Capsule().fill(Color.white)
                                .frame(width: max(0, geo.size.width * CGFloat(level)))
                        }
                    }
                    .frame(width: 50, height: 5)
                    .padding(.trailing, 14)
                    .animation(Motion.spring(0.25, 0.9), value: level)
                }
                .tucked(isOut)
            )
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
    }
}

// MARK: - LowBatteryView
/// Same layout as the charging banner: "Low Battery" on the left, the charge and a
/// red battery on the right.
struct LowBatteryView: View {
    let isOut: Bool
    let isHovered: Bool
    let percent: Int
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    private var currentWidth: CGFloat {
        (isOut ? initialWidth + 140 : initialWidth) + (isHovered ? 10 : 0)
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: currentWidth, height: initialHeight)
            .overlay(
                HStack {
                    Text("Low Battery")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.leading, 12)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("\(percent)%")
                            .font(.system(size: 10))
                        Image(systemName: percent <= 10 ? "battery.0percent" : "battery.25percent")
                            .font(.system(size: 15))
                    }
                    .foregroundColor(.red)
                    .padding(.trailing, 12)
                }
                .tucked(isOut)
            )
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
    }
}

// MARK: - UpdateBannerView
/// "Update Available · 1.3" (click to open Updates in Settings), or "Updated · 1.2".
struct UpdateBannerView: View {
    let isOut: Bool
    let isHovered: Bool
    let version: String
    let installed: Bool
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    private var currentWidth: CGFloat {
        (isOut ? initialWidth + 150 : initialWidth) + (isHovered ? 10 : 0)
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: currentWidth, height: initialHeight)
            .overlay(
                HStack {
                    Text(installed ? "Updated" : "Update Available")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.leading, 12)
                    Spacer()
                    HStack(spacing: 4) {
                        Text(version)
                            .font(.system(size: 10))
                        Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 14))
                    }
                    .foregroundColor(installed ? .green : Color(red: 0.35, green: 0.65, blue: 1.0))
                    .padding(.trailing, 12)
                }
                .tucked(isOut)
            )
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
            .onTapGesture {
                NotificationCenter.default.post(name: .macNotchShowUpdates, object: nil)
            }
    }
}

extension Notification.Name {
    /// Opens Settings on the Updates page.
    static let macNotchShowUpdates = Notification.Name("MacNotchShowUpdates")
}

// MARK: - AssistantView
// Hold the mic key: the island listens (bars follow your voice, live transcript
// underneath), thinks, then opens up with the answer. Click to dismiss.
struct AssistantView: View {
    let isOut: Bool
    @ObservedObject var assistant: VoiceAssistant
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onDismiss: () -> Void
    let onHoverChange: (Bool) -> Void

    static let voiceColors: [Color] = [Color(red: 0.36, green: 0.55, blue: 1.0),
                                       Color(red: 0.93, green: 0.45, blue: 0.85)]

    private var showsAnswer: Bool { assistant.phase == .answer }

    private var size: CGSize {
        guard isOut else { return CGSize(width: initialWidth, height: initialHeight) }
        if showsAnswer {
            let panel = MusicView.panelSize(initialWidth: initialWidth, initialHeight: initialHeight)
            // Roughly fit the reply: ~46 characters a line, up to 5 lines.
            let lines = min(5, max(1, ceil(Double(assistant.reply.count) / 46)))
            return CGSize(width: panel.width - 20, height: initialHeight + 40 + CGFloat(lines) * 17)
        }
        return CGSize(width: initialWidth + 150, height: initialHeight + 30)
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) { content.tucked(isOut) }
            .animation(ActivityManager.islandSpring, value: showsAnswer)
            .contentShape(CustomNotchShape())
            .onTapGesture { if assistant.phase != .listening { onDismiss() } }
            .onHover(perform: onHoverChange)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top row, beside the notch: orb on the left, voice bars on the right.
            HStack {
                AssistantOrb(active: assistant.phase == .listening || assistant.phase == .thinking,
                             thinking: assistant.phase == .thinking,
                             failed: assistant.phase == .failed)
                    .frame(width: 18, height: 18)
                Spacer()
                NowPlayingBars(colors: Self.voiceColors, isPlaying: assistant.phase == .listening,
                               bpm: 0, position: { _ in 0 }, audio: assistant.levels)
                    .frame(width: 22, height: 18)
                    .opacity(assistant.phase == .listening ? 1 : 0.35)
            }
            .padding(.horizontal, 14)
            .frame(height: initialHeight)

            if showsAnswer {
                VStack(alignment: .leading, spacing: 6) {
                    Text(assistant.transcript)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.head)
                    Text(assistant.reply)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(5)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            } else {
                Text(statusLine)
                    .font(.system(size: 12, weight: assistant.transcript.isEmpty ? .regular : .medium))
                    .foregroundStyle(.white.opacity(lineIsPlaceholder ? 0.5 : 0.95))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .contentTransition(.opacity)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 26)
            }
        }
    }

    private var lineIsPlaceholder: Bool {
        assistant.phase != .failed && assistant.transcript.isEmpty
    }

    private var statusLine: String {
        switch assistant.phase {
        case .failed: return assistant.reply
        case .thinking: return assistant.transcript.isEmpty ? "Thinking…" : assistant.transcript
        default: return assistant.transcript.isEmpty ? "Listening…" : assistant.transcript
        }
    }
}

/// A small glowing, slowly turning gradient orb (faster while thinking).
struct AssistantOrb: View {
    let active: Bool
    let thinking: Bool
    let failed: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = (t * (thinking ? 300 : 120)).truncatingRemainder(dividingBy: 360)
            let pulse = active ? 1 + 0.08 * sin(t * (thinking ? 7 : 3)) : 1
            Circle()
                .fill(AngularGradient(colors: failed
                                      ? [.orange, .red, .orange]
                                      : [Color(red: 0.36, green: 0.55, blue: 1.0), .purple,
                                         Color(red: 0.93, green: 0.45, blue: 0.85), .orange,
                                         Color(red: 0.36, green: 0.55, blue: 1.0)],
                                      center: .center))
                .rotationEffect(.degrees(angle))
                .overlay(Circle().fill(.white.opacity(0.25)).scaleEffect(0.35).blur(radius: 2))
                .scaleEffect(pulse)
                .shadow(color: .purple.opacity(active ? 0.7 : 0.3), radius: 4)
        }
    }
}

// MARK: - LockView
// Like the iPhone island: grows sideways with a lock on the left wing while the
// Mac is locked; on unlock the lock springs open, then the island tucks back in.
struct LockView: View {
    let isOut: Bool
    let unlocked: Bool
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    private let wing: CGFloat = 34

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: initialWidth + (isOut ? wing * 2 : 0), height: initialHeight)
            .overlay(alignment: .leading) {
                Image(systemName: unlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(unlocked ? Color.white : Color.white.opacity(0.92))
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .frame(width: wing, height: initialHeight)
                    .padding(.leading, 4)
                    .scaleEffect(isOut ? 1 : 0.5, anchor: .trailing)
                    .tucked(isOut)
            }
            .animation(Motion.spring(0.3, 0.7), value: unlocked)
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
    }
}

// MARK: - ChargedCompleteView
struct ChargedCompleteView: View {
    let isOut: Bool
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: initialWidth, height: initialHeight + (isOut ? 20 : 0))
            .overlay(
                Text("100% Charged")
                    .font(.system(size: 9))
                    .foregroundColor(.white)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
                    .tucked(isOut),
                alignment: .bottom
            )
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
    }
}

// MARK: - MusicView
//
// States (all grow outward from the notch):
//   tucked   – notch size (between activities)
//   compact  – artwork left, bars right
//   hover    – slightly bigger
//   expanded – 3 s after a track change: adds a title strip
//   panel    – click, or hover briefly: full controls
struct MusicView: View {
    let isOut: Bool
    let isHovered: Bool
    let isExpanded: Bool
    let title: String
    let artist: String
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    @EnvironmentObject private var manager: ActivityManager
    @State private var openWork: DispatchWorkItem?

    private var panelOpen: Bool { manager.musicPanelOpen }

    /// Most output devices shown at once; more scroll.
    static let maxOutputRows = 4

    /// `outputRows` > 0: the panel is listing that many output devices.
    static func panelSize(initialWidth: CGFloat, initialHeight: CGFloat, outputRows: Int = 0) -> CGSize {
        let listHeight = outputRows > 0 ? initialHeight + 68 + CGFloat(min(outputRows, maxOutputRows)) * 27 : 0
        return CGSize(width: max(initialWidth + 210, 400), height: max(initialHeight + 128, listHeight))
    }

    private var size: CGSize {
        if !isOut { return CGSize(width: initialWidth, height: initialHeight) }
        if panelOpen {
            return Self.panelSize(initialWidth: initialWidth, initialHeight: initialHeight,
                                  outputRows: manager.showingOutputs ? manager.airPlayDevices.count : 0)
        }
        if isExpanded { return CGSize(width: initialWidth + 120, height: initialHeight + 24) }
        if isHovered { return CGSize(width: initialWidth + 84, height: initialHeight + 4) }
        return CGSize(width: initialWidth + 64, height: initialHeight)
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    // Artwork + bars hug the outer edges beside the notch in every state.
                    HStack {
                        ArtworkView(image: manager.artworkImage, size: panelOpen ? 22 : 20)
                        Spacer(minLength: 0)
                        NowPlayingBars(colors: manager.artworkColors, isPlaying: manager.isPlaying,
                                       bpm: manager.bpm, position: manager.position(at:),
                                       audio: manager.audioLevels)
                            .frame(width: 22, height: 16)
                    }
                    .padding(.horizontal, panelOpen ? 16 : 11)
                    .frame(height: initialHeight)

                    if panelOpen {
                        panel
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)),
                                // Gone almost at once on close, before the island shrinks past it.
                                removal: .opacity.animation(Motion.easeOut(0.08))))
                    } else if isExpanded {
                        Text(artist.isEmpty ? title : "\(title) · \(artist)")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.top, initialHeight + 3)
                            .transition(.opacity)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(CustomNotchShape())   // nothing draws outside the black island
                .tucked(isOut)
            }
            .contentShape(CustomNotchShape())
            .onHover { hovered in
                onHoverChange(hovered)
                hovered ? scheduleOpen() : scheduleClose()
            }
            .onTapGesture {
                if !panelOpen { openPanel() }
            }
    }

    // MARK: Panel

    private var panel: some View {
        let tint = manager.artworkColors.first ?? .white
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    HStack(spacing: 6) {
                        Text(artist)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                        if let badge = manager.qualityBadge {
                            QualityBadge(text: badge)
                        }
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                AirPlayButton(tint: tint)
            }

            if manager.showingOutputs {
                OutputList(tint: tint)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            } else {
                VStack(spacing: 0) {
                    MusicTimeline(tint: tint)
                        .padding(.top, 10)

                    HStack(spacing: 0) {
                        ControlButton(systemName: "shuffle", size: 12,
                                      color: manager.shuffleOn ? tint : .white.opacity(0.45)) { manager.toggleShuffle() }
                        Spacer()
                        HStack(spacing: 26) {
                            ControlButton(systemName: "backward.fill", size: 15) { manager.previousTrack() }
                            ControlButton(systemName: manager.isPlaying ? "pause.fill" : "play.fill", size: 21) {
                                manager.togglePlayPause()
                            }
                            ControlButton(systemName: "forward.fill", size: 15) { manager.nextTrack() }
                        }
                        Spacer()
                        ControlButton(systemName: manager.repeatMode == .one ? "repeat.1" : "repeat", size: 12,
                                      color: manager.repeatMode == .off ? .white.opacity(0.45) : tint) { manager.cycleRepeat() }
                    }
                    .padding(.top, 6)
                }
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 20)
        .padding(.top, initialHeight + 8)
        .padding(.bottom, 18)
    }

    // MARK: Open / close

    private func scheduleOpen() {
        guard !panelOpen else { return }
        openWork?.cancel()
        let work = DispatchWorkItem { openPanel() }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppSettings.shared.hoverDelay, execute: work)
    }

    private func scheduleClose() {
        openWork?.cancel()
        guard panelOpen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { attemptClose() }
    }

    private func attemptClose() {
        guard manager.musicPanelOpen, !manager.pointerInside else { return }
        withAnimation(Motion.spring(0.36, 0.86)) { manager.musicPanelOpen = false }
    }

    private func openPanel() {
        openWork?.cancel()
        guard !panelOpen, isOut else { return }
        withAnimation(ActivityManager.islandSpring) {
            manager.musicExpanded = false
            manager.musicPanelOpen = true
        }
    }
}

// MARK: - Artwork
struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Color.white.opacity(0.12)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.5))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .animation(Motion.ease(0.25), value: image)
    }
}

// MARK: - Quality badge (Lossless / Dolby Atmos)
// Apple's own marks from Music.app, logo only (no wordmark), all at one size:
// the Lossless wave for Lossless / Hi-Res Lossless, the double-D for Dolby Atmos.
struct QualityBadge: View {
    let text: String

    private static let musicBundle = Bundle(url: URL(fileURLWithPath: "/System/Applications/Music.app"))
    private static var cache: [String: NSImage] = [:]

    private static func image(for text: String) -> NSImage? {
        if let cached = cache[text] { return cached }
        let img: NSImage?
        if text == "Dolby Atmos" {
            img = musicBundle?.image(forResource: "dolby")
        } else {
            let name = text == "Hi-Res Lossless" ? "audioBadgeHi-ResLosslessTemplate" : "audioBadgeLosslessTemplate"
            img = musicBundle?.image(forResource: name).flatMap(logoOnly)
        }
        img?.isTemplate = true
        cache[text] = img
        return img
    }

    /// Crops a badge down to its leading logo: the first run of inked columns.
    private static func logoOnly(_ img: NSImage) -> NSImage? {
        let scale: CGFloat = 4
        let w = Int(img.size.width * scale), h = Int(img.size.height * scale)
        guard w > 0, h > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()

        func inked(_ x: Int, _ y: Int) -> Bool { (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 }
        let columns = (0..<w).map { x in (0..<h).contains { inked(x, $0) } }
        guard let start = columns.firstIndex(of: true) else { return nil }
        var end = start, gap = 0
        for x in start..<w {
            if columns[x] { end = x; gap = 0 } else { gap += 1; if gap > Int(2.5 * scale) { break } }
        }
        var top = h, bottom = 0
        for x in start...end { for y in 0..<h where inked(x, y) { top = min(top, y); bottom = max(bottom, y) } }
        let crop = NSRect(x: CGFloat(start) / scale, y: img.size.height - CGFloat(bottom + 1) / scale,
                          width: CGFloat(end - start + 1) / scale, height: CGFloat(bottom - top + 1) / scale)
        return NSImage(size: crop.size, flipped: false) { r in
            img.draw(in: r, from: crop, operation: .sourceOver, fraction: 1)
            return true
        }
    }

    var body: some View {
        if let img = Self.image(for: text) {
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: 10)
                .foregroundStyle(.white.opacity(0.7))
                .help(text)
                .accessibilityLabel(text)
        }
    }
}

// MARK: - AirPlay / output picker
/// Swaps the panel between the playback controls and the output list.
struct AirPlayButton: View {
    let tint: Color
    @EnvironmentObject private var manager: ActivityManager

    var body: some View {
        ControlButton(systemName: "airplayaudio", size: 14,
                      color: manager.showingOutputs ? tint : .white.opacity(0.85)) {
            if !manager.showingOutputs { manager.refreshAirPlayDevices() }
            withAnimation(Motion.spring(0.3, 0.86)) { manager.showingOutputs.toggle() }
        }
    }
}

/// The AirPlay / output devices, listed right inside the island.
struct OutputList: View {
    let tint: Color
    @EnvironmentObject private var manager: ActivityManager

    var body: some View {
        let devices = manager.airPlayDevices
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                if devices.isEmpty {
                    Text("No speakers found")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
                ForEach(devices) { device in
                    Button {
                        manager.selectOutput(device)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: device.icon)
                                .font(.system(size: 12))
                                .frame(width: 18)
                                .foregroundStyle(device.selected ? tint : .white.opacity(0.75))
                            Text(device.name)
                                .font(.system(size: 12, weight: device.selected ? .semibold : .regular))
                                .foregroundStyle(.white.opacity(device.selected ? 1 : 0.8))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if device.selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(tint)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 25)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(device.selected ? 0.1 : 0))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Timeline
struct MusicTimeline: View {
    let tint: Color
    @EnvironmentObject private var manager: ActivityManager
    @State private var scrubPosition: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = manager.duration
            let position = scrubPosition ?? manager.position(at: context.date)
            VStack(spacing: 3) {
                GeometryReader { geo in
                    let fraction = duration > 0 ? min(1, position / duration) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(tint)
                            .frame(width: max(5, geo.size.width * fraction))
                    }
                    .frame(height: scrubPosition == nil ? 4 : 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard duration > 0 else { return }
                                let f = min(max(0, value.location.x / geo.size.width), 1)
                                scrubPosition = f * duration
                            }
                            .onEnded { _ in
                                if let target = scrubPosition { manager.seek(to: target) }
                                scrubPosition = nil
                            }
                    )
                    .animation(Motion.easeOut(0.15), value: scrubPosition == nil)
                }
                .frame(height: 10)

                HStack {
                    Text(Self.format(position))
                    Spacer()
                    if duration > 0 { Text("-" + Self.format(max(0, duration - position))) }
                }
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Slider (volume)
struct CapsuleSlider: View {
    let value: Float
    let tint: Color
    let onChange: (Float) -> Void
    @State private var dragValue: Float?

    var body: some View {
        GeometryReader { geo in
            let v = CGFloat(dragValue ?? value)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint.opacity(0.9)).frame(width: max(4, geo.size.width * v))
            }
            .frame(height: dragValue == nil ? 4 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let f = Float(min(max(0, g.location.x / geo.size.width), 1))
                        dragValue = f
                        onChange(f)
                    }
                    .onEnded { _ in dragValue = nil }
            )
            .animation(Motion.easeOut(0.15), value: dragValue == nil)
        }
        .frame(height: 12)
    }
}

// MARK: - Control button
struct ControlButton: View {
    let systemName: String
    let size: CGFloat
    var color: Color = .white
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 28)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.14 : 0)).frame(width: 32, height: 32))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(Motion.easeOut(0.12), value: hovering)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.spring(0.2, 0.6), value: configuration.isPressed)
    }
}

// MARK: - NowPlayingBars
// Driven by the live system audio (AudioLevelMonitor). Until audio arrives, or if
// audio recording permission is denied, falls back to generated motion.
// Flat when paused. Coloured from the artwork.
struct NowPlayingBars: View {
    let colors: [Color]
    let isPlaying: Bool
    let bpm: Int
    let position: (Date) -> Double
    @ObservedObject var audio: AudioLevelMonitor

    private let order = [1, 0, 2, 3]   // low-mid, bass, mid, high

    var body: some View {
        // Live audio drives redraws itself; the timeline only runs for the fallback.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying || audio.hasSignal)) { context in
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(LinearGradient(colors: [colors.first ?? .white, colors.last ?? .white],
                                             startPoint: .bottom, endPoint: .top))
                        .frame(width: 3, height: 16)
                        .scaleEffect(x: 1, y: (3 + level(i, context.date) * 13) / 16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func level(_ i: Int, _ date: Date) -> CGFloat {
        guard isPlaying else { return 0 }
        if audio.hasSignal { return CGFloat(min(1, max(0.06, audio.levels[order[i]]))) }
        let t = date.timeIntervalSinceReferenceDate
        let d = Double(i)
        // Organic base motion from incommensurate sines (never visibly repeats).
        var v = 0.45 + 0.28 * sin(t * (3.1 + d * 0.9) + d * 2.1) + 0.2 * sin(t * (7.3 - d * 1.1) + d)
        if bpm > 0 {
            let beats = position(date) * Double(bpm) / 60
            let pulse = exp(-(beats - beats.rounded(.down)) * 5)   // hit on the beat, then decay
            let weight = [1.0, 0.7, 0.85, 0.55][i]
            v = 0.2 + 0.35 * v + 0.6 * pulse * weight
        }
        return CGFloat(min(1, max(0.1, v)))
    }
}

// MARK: - CustomNotchShape
// Dynamic Island–inspired: continuous (squircle) bottom corners that grow with the
// island's height (pill-like when compact, soft and wide when expanded), plus small
// concave fillets where it meets the top edge of the screen so it reads as one
// piece with the bezel.
struct CustomNotchShape: Shape {
    var flare: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.height / 2, max(10, rect.height * 0.3), 30)
        var p = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0),
            style: .continuous
        ).path(in: rect)

        // Concave fillets into the top edge.
        p.move(to: CGPoint(x: rect.minX - flare, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + flare),
                       control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()

        p.move(to: CGPoint(x: rect.maxX + flare, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + flare),
                       control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
