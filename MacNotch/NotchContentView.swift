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

    /// Space between the island and the bubble beside it.
    static let bubbleGap: CGFloat = 6

    var body: some View {
        ZStack {
            if let activity = activityManager.currentActivity {
                contentForActivity(activity)
            } else {
                idleContent
            }
        }
        // The second activity hangs just right of the island.
        // Being an overlay of the island's own frame, they ride along as it grows,
        // shrinks and swaps content.
        .overlay(alignment: .topTrailing) {
            TrailingAccessories(height: initialHeight)
                .alignmentGuide(.trailing) { d in d[.leading] - Self.bubbleGap }
        }
        // With a bubble beside it, the island and the bubble are centred on the notch
        // together, not the island alone.
        .offset(x: activityManager.bubbleVisible ? -Self.bubbleRoom(initialHeight) / 2 : 0)
        .animation(ActivityManager.islandSpring, value: activityManager.bubbleVisible)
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

    /// Room the bubble takes on the right (the gap plus the circle).
    static func bubbleRoom(_ height: CGFloat) -> CGFloat { bubbleGap + CompanionBubble.width(height) }

    @ViewBuilder
    private func contentForActivity(_ activity: Activity) -> some View {
        let isOut = activityManager.isOut
        // With the bubble beside it the group shifts left by half the bubble's room
        // to stay centred, so the island grows by that room: all of it on the left,
        // and the right wing keeps its full width outside the notch.
        let initialWidth = self.initialWidth + (activityManager.bubbleVisible ? Self.bubbleRoom(initialHeight) : 0)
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

        case .live(let item):
            LiveActivityView(isOut: isOut, isHovered: isHovered, item: item,
                             initialWidth: initialWidth, initialHeight: initialHeight, onHoverChange: hoverChanged)

        case .device(let event):
            DeviceEventView(isOut: isOut, event: event,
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
        (isOut ? initialWidth + 180 : initialWidth) + (isHovered ? 10 : 0)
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
                    HStack(spacing: 5) {
                        Text("\(percent)%")
                            .font(.system(size: 10).monospacedDigit())
                        BatteryGlyph(percent: percent, charging: isAC, color: isAC ? .green : .white)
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
        (isOut ? initialWidth + 180 : initialWidth) + (isHovered ? 10 : 0)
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

    // Open panel: the artwork grows big from its place beside the notch, and the bars
    // beside the notch grow a little.
    static let bigArtwork: CGFloat = 62
    static let bigArtworkTop: CGFloat = 10
    static let bigBars = CGSize(width: 28, height: 23)

    /// The title row beside the big artwork, under the notch.
    private var titleRowTop: CGFloat { initialHeight + 2 }
    private var titleRowHeight: CGFloat { max(38, Self.bigArtworkTop + Self.bigArtwork - titleRowTop) }
    /// Open panel: the bars sit at the right end of the title row, a little above its middle.
    private var bigBarsTop: CGFloat { titleRowTop + (titleRowHeight - Self.bigBars.height) / 2 - 6 }

    /// Most output devices shown at once; more scroll.
    static let maxOutputRows = 4

    /// `outputRows` > 0: the panel is listing that many output devices.
    static func panelSize(initialWidth: CGFloat, initialHeight: CGFloat, outputRows: Int = 0) -> CGSize {
        let listHeight = outputRows > 0 ? initialHeight + 104 + CGFloat(min(outputRows, maxOutputRows)) * 27 : 0
        return CGSize(width: max(initialWidth + 210, 400), height: max(initialHeight + 136, listHeight))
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
                    // In the open panel the artwork grows big, down past the notch.
                    HStack {
                        ArtworkView(image: manager.artworkImage, size: panelOpen ? Self.bigArtwork : 20)
                            .shadow(color: (manager.artworkColors.first ?? .clear).opacity(panelOpen ? 0.45 : 0),
                                    radius: 12, y: 3)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, panelOpen ? 20 : 11)
                    .padding(.top, panelOpen ? Self.bigArtworkTop : (initialHeight - 20) / 2)
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    HStack {
                        Spacer(minLength: 0)
                        NowPlayingBars(colors: manager.artworkColors, isPlaying: manager.isPlaying,
                                       bpm: manager.bpm, position: manager.position(at:),
                                       audio: manager.audioLevels,
                                       barWidth: panelOpen ? 4 : 3, barHeight: panelOpen ? Self.bigBars.height : 16,
                                       spacing: panelOpen ? 3.5 : 2.5)
                            .frame(width: panelOpen ? Self.bigBars.width : 22, height: panelOpen ? Self.bigBars.height : 16)
                    }
                    .padding(.trailing, panelOpen ? 20 : 11)
                    .padding(.top, panelOpen ? bigBarsTop : (initialHeight - 16) / 2)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)

                    if panelOpen {
                        panel
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)),
                                // Gone almost at once on close, before the island shrinks past it.
                                removal: .opacity.animation(Motion.easeOut(0.08))))
                    } else if isExpanded {
                        MarqueeText(text: artist.isEmpty ? title : "\(title) · \(artist)",
                                    font: .system(size: 11, weight: .medium),
                                    color: .white.opacity(0.9), alignment: .center)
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
            .onLongPressGesture(minimumDuration: 0.35) { openPanel() }
            // A click on any empty part of the open panel opens the player.
            .onTapGesture {
                if !panelOpen { openPanel() } else if !manager.showingOutputs { manager.openPlayer() }
            }
    }

    // MARK: Panel

    private var panel: some View {
        let tint = manager.artworkColors.first ?? .white
        return VStack(spacing: 0) {
            // Beside the big artwork (drawn above, from beside the notch), under the notch.
            HStack(alignment: .center, spacing: 12) {
                Color.clear.frame(width: Self.bigArtwork, height: 1)
                VStack(alignment: .leading, spacing: 3) {
                    MarqueeText(text: title, font: .system(size: 15, weight: .semibold), color: .white)
                    // The badge sits right after the artist; a long artist scrolls.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1).fixedSize()
                            if let badge = manager.qualityBadge { QualityBadge(text: badge).fixedSize() }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 6) {
                            MarqueeText(text: artist, font: .system(size: 12), color: .white.opacity(0.6))
                            if let badge = manager.qualityBadge { QualityBadge(text: badge).fixedSize() }
                        }
                    }
                }
                Spacer(minLength: 8)
                Color.clear.frame(width: Self.bigBars.width, height: 1)   // the bars, drawn above
            }
            .frame(height: titleRowHeight)

            if manager.showingOutputs {
                VStack(spacing: 0) {
                    OutputList(tint: tint)
                        .padding(.top, 8)
                    // AirPlay stays in its corner, to close the list again.
                    AirPlayButton(tint: tint)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 6)
                }
                .transition(.opacity.combined(with: .offset(y: 6)))
            } else {
                VStack(spacing: 0) {
                    MusicTimeline(tint: tint)
                        .padding(.top, 14)

                    // Shuffle and repeat on the left, AirPlay on the right; play stays centred.
                    HStack(spacing: 0) {
                        HStack(spacing: 18) {
                            ControlButton(systemName: "shuffle", size: 12,
                                          color: manager.shuffleOn ? tint : .white.opacity(0.45)) { manager.toggleShuffle() }
                            ControlButton(systemName: manager.repeatMode == .one ? "repeat.1" : "repeat", size: 12,
                                          color: manager.repeatMode == .off ? .white.opacity(0.45) : tint) { manager.cycleRepeat() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 26) {
                            ControlButton(systemName: "backward.fill", size: 15) { manager.previousTrack() }
                            ControlButton(systemName: manager.isPlaying ? "pause.fill" : "play.fill", size: 21) {
                                manager.togglePlayPause()
                            }
                            ControlButton(systemName: "forward.fill", size: 15) { manager.nextTrack() }
                        }
                        AirPlayButton(tint: tint)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.top, 6)
                }
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 20)
        .padding(.top, initialHeight + 2)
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

/// Circular artwork that turns clockwise while music plays and holds its angle when paused.
struct SpinningArtwork: View {
    let image: NSImage?
    let size: CGFloat
    let spinning: Bool
    var secondsPerTurn: Double = 8

    @State private var base: Double = 0      // angle banked from earlier spins
    @State private var since: Date?          // when the current spin started

    private func angle(at date: Date) -> Double {
        let live = since.map { date.timeIntervalSince($0) } ?? 0
        return (base + live * 360 / secondsPerTurn).truncatingRemainder(dividingBy: 360)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spinning)) { context in
            ArtworkView(image: image, size: size)
                .clipShape(Circle())
                .rotationEffect(.degrees(angle(at: context.date)))   // positive = clockwise
        }
        .onAppear { if spinning { since = Date() } }
        .onChange(of: spinning) { _, isOn in
            if isOn {
                since = Date()
            } else {
                base = angle(at: Date())   // freeze where it stopped
                since = nil
            }
        }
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
    var barWidth: CGFloat = 3
    var barHeight: CGFloat = 16
    var spacing: CGFloat = 2.5

    private let order = [1, 0, 2, 3]   // low-mid, bass, mid, high

    var body: some View {
        // Live audio drives redraws itself; the timeline only runs for the fallback.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying || audio.hasSignal)) { context in
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(LinearGradient(colors: [colors.first ?? .white, colors.last ?? .white],
                                             startPoint: .bottom, endPoint: .top))
                        .frame(width: barWidth, height: barHeight)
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

// MARK: - Battery glyph
/// A battery that fills up to the charge as the banner opens.
struct BatteryGlyph: View {
    let percent: Int
    let charging: Bool
    let color: Color
    @State private var shown: CGFloat = 0

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(color.opacity(0.45), lineWidth: 1)
                    .frame(width: 24, height: 12)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, 20 * shown), height: 8)
                    .padding(.leading, 2)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .frame(width: 24)
                        .scaleEffect(shown > 0 ? 1 : 0.3)
                }
            }
            RoundedRectangle(cornerRadius: 1)
                .fill(color.opacity(0.45))
                .frame(width: 1.5, height: 4)
        }
        .onAppear {
            shown = 0
            withAnimation(.easeOut(duration: 0.9 * Motion.factor).delay(0.2 * Motion.factor)) {
                shown = CGFloat(min(100, max(0, percent))) / 100
            }
        }
        .onChange(of: percent) { _, p in withAnimation(Motion.ease(0.3)) { shown = CGFloat(p) / 100 } }
    }
}

// MARK: - Second activity
/// What hangs to the right of the island: the second activity's bubble.
struct TrailingAccessories: View {
    let height: CGFloat
    @EnvironmentObject private var manager: ActivityManager

    private var showsBubble: Bool { manager.bubbleVisible }

    var body: some View {
        HStack(spacing: 7) {
            if showsBubble, let companion = manager.companion {
                CompanionBubble(activity: companion, height: height)
                    .id(companion.key)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.2, anchor: .leading).combined(with: .opacity),
                        removal: .scale(scale: 0.2, anchor: .leading).combined(with: .opacity)))
            }
        }
        .frame(height: height, alignment: .top)
        .animation(ActivityManager.islandSpring, value: showsBubble)
    }
}

/// The small "minimal" view of the second activity. Tap it (or swipe sideways on the
/// island) to put it in front.
struct CompanionBubble: View {
    /// A small black circle, a little shorter than the island.
    static func width(_ height: CGFloat) -> CGFloat { (height - 6).rounded() }

    let activity: Activity
    let height: CGFloat
    @EnvironmentObject private var manager: ActivityManager
    @ObservedObject private var settings = AppSettings.shared
    @State private var hovering = false

    var body: some View {
        let diameter = Self.width(height)
        return Circle()
            .fill(Color.black)
            .frame(width: diameter, height: diameter)
            .overlay { content.frame(width: diameter * 0.66, height: diameter * 0.66) }
            .scaleEffect(hovering ? 1.08 : 1)
            .animation(Motion.spring(0.25, 0.7), value: hovering)
            .frame(height: height)          // centred on the island's line
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .onTapGesture { manager.promote(activity) }
            .help(helpText)
    }

    private var helpText: String {
        switch activity {
        case .music(let title, _, _): return title
        case .live(let item): return item.title
        default: return ""
        }
    }

    @ViewBuilder private var content: some View {
        switch activity {
        case .music:
            SpinningArtwork(image: manager.artworkImage,
                            size: Self.width(height) * 0.66,
                            spinning: settings.spinArtwork && manager.isPlaying)
        case .live(let item):
            MinimalLiveIcon(item: item)
        default:
            EmptyView()
        }
    }
}

/// A live activity at its smallest: an icon, or a ring for anything with progress.
struct MinimalLiveIcon: View {
    let item: LiveItem

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ZStack {
                if let fraction = fraction(at: context.date) {
                    Circle().stroke(item.tint.opacity(0.25), lineWidth: 2.5)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(item.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: fraction)
                    Image(systemName: item.icon)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(item.tint)
                } else {
                    Image(systemName: item.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(item.tint)
                }
            }
        }
    }

    /// Remaining share of a countdown, or the progress of an outside activity.
    private func fraction(at date: Date) -> CGFloat? {
        if let progress = item.progress { return CGFloat(progress) }
        if let ends = item.ends {
            let total = ends.timeIntervalSince(item.started)
            guard total > 0 else { return 0 }
            return CGFloat(max(0, min(1, ends.timeIntervalSince(item.clockDate(date)) / total)))
        }
        return nil
    }
}

// MARK: - Live activity
// compact  – icon on the left wing, time / status on the right
// expanded – hover (or long-press, swipe down): title, details, progress, buttons
struct LiveActivityView: View {
    let isOut: Bool
    let isHovered: Bool
    let item: LiveItem
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void

    @EnvironmentObject private var manager: ActivityManager
    @State private var openWork: DispatchWorkItem?
    /// Ticks now and then, so the island widens when a clock passes an hour.
    @State private var now = Date()
    private static let tick = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    private var expanded: Bool { manager.liveExpanded }
    private var hasBar: Bool { item.progress != nil || item.ends != nil }

    private var size: CGSize {
        if !isOut { return CGSize(width: initialWidth, height: initialHeight) }
        if expanded {
            return CGSize(width: max(initialWidth + 190, 380), height: initialHeight + (hasBar ? 100 : 96))
        }
        return CGSize(width: initialWidth + (isHovered ? 130 : 120) + (showsHours ? 56 : 0), height: initialHeight)
    }

    /// An hour or more on the clock ("2:49:13", with the pause sign): the right wing needs more room.
    private var showsHours: Bool { showsHours(at: now) }

    private func showsHours(at now: Date) -> Bool {
        switch item.style {
        case .timer:
            if let paused = item.paused { return paused >= 3600 }
            return (item.ends.map { $0.timeIntervalSince(now) } ?? 0) >= 3600 - 1
        case .stopwatch:
            return item.clockDate(now).timeIntervalSince(item.started) >= 3600 - 10
        case .custom:
            return false
        }
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    HStack(spacing: 6) {
                        leadingIcon(size: 18)
                        Spacer(minLength: 0)
                        LiveTrailing(item: item, large: false)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: initialHeight)
                    .opacity(expanded ? 0 : 1)

                    if expanded {
                        expandedContent
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)),
                                removal: .opacity.animation(Motion.easeOut(0.08))))
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(CustomNotchShape())
                .tucked(isOut)
            }
            .contentShape(CustomNotchShape())
            .onHover { hovered in
                onHoverChange(hovered)
                hovered ? scheduleExpand() : scheduleCollapse()
            }
            .onLongPressGesture(minimumDuration: 0.35) { manager.expand() }
            .onTapGesture { manager.openLive(item) }
            .onReceive(Self.tick) { date in
                if showsHours != showsHours(at: date) {
                    withAnimation(ActivityManager.islandSpring) { now = date }
                }
            }
            .animation(ActivityManager.islandSpring, value: expanded)
    }

    @ViewBuilder private func leadingIcon(size: CGFloat) -> some View {
        if let icon = item.appIcon {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: size + 2, height: size + 2)
        } else {
            Image(systemName: item.icon)
                .symbolRenderingMode(.palette)
                .font(.system(size: size * 0.72, weight: .semibold))
                .foregroundStyle(item.tint, item.tint, item.tint)
                .frame(width: size, height: size)
        }
    }

    private var expandedContent: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    if item.appIcon == nil {
                        Circle().fill(item.tint.opacity(0.18))
                    }
                    leadingIcon(size: item.appIcon == nil ? 20 : 30)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(text: item.title, font: .system(size: 13, weight: .semibold), color: .white)
                    if !item.subtitle.isEmpty {
                        MarqueeText(text: item.subtitle, font: .system(size: 11), color: .white.opacity(0.6))
                    }
                }
                Spacer(minLength: 6)
                LiveTrailing(item: item, large: true)
            }
            HStack(spacing: 10) {
                if hasBar {
                    LiveProgressBar(item: item)
                } else {
                    Spacer()
                }
                buttons
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, initialHeight + 6)
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 4) {
            switch item.style {
            case .timer:
                pauseButton
                if !fromClock {
                    ControlButton(systemName: "xmark", size: 12, color: .white.opacity(0.8)) { manager.finishLive(item) }
                        .help("Cancel the timer")
                }
            case .stopwatch:
                ControlButton(systemName: "flag.fill", size: 12,
                              color: item.paused == nil ? .white : .white.opacity(0.3)) {
                    if item.paused == nil { manager.lapLive(item) }
                }
                .help("Lap")
                pauseButton
                if !fromClock {
                    ControlButton(systemName: "stop.fill", size: 13, color: .white.opacity(0.8)) { manager.finishLive(item) }
                        .help("Stop")
                }
            case .custom:
                ControlButton(systemName: "xmark", size: 12, color: .white.opacity(0.8)) { manager.finishLive(item) }
                    .help("Dismiss")
            }
        }
    }

    private var fromClock: Bool { item.bundleID == "com.apple.clock" }

    private var pauseButton: some View {
        ControlButton(systemName: item.paused == nil ? "pause.fill" : "play.fill", size: 14, color: item.tint) {
            manager.togglePauseLive(item)
        }
        .help(item.paused == nil ? "Pause" : "Resume")
    }

    private func scheduleExpand() {
        guard !expanded else { return }
        openWork?.cancel()
        let work = DispatchWorkItem { manager.expand() }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppSettings.shared.hoverDelay + 0.15, execute: work)
    }

    private func scheduleCollapse() {
        openWork?.cancel()
        guard expanded else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard manager.liveExpanded, !manager.pointerInside else { return }
            withAnimation(Motion.spring(0.36, 0.86)) { manager.liveExpanded = false }
        }
    }
}

/// The time or status on the right: a countdown, a running clock, or the app's text.
struct LiveTrailing: View {
    let item: LiveItem
    let large: Bool

    var body: some View {
        Group {
            switch item.style {
            case .stopwatch where large:
                // The large view counts like Clock: minutes, seconds and hundredths.
                if let paused = item.paused {
                    Text(Self.stopwatchText(paused)).opacity(0.75)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        Text(Self.stopwatchText(context.date.timeIntervalSince(item.started)))
                    }
                }
            case .timer, .stopwatch where item.paused != nil:
                if let paused = item.paused {
                    HStack(spacing: 4) {
                        if !large {
                            Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold))
                        }
                        Text(LiveItem.clockText(paused))
                    }
                    .opacity(0.75)
                } else {
                    countdown
                }
            case .stopwatch:
                Text(item.started, style: .timer)
            case .custom:
                if let trailing = item.trailing {
                    Text(trailing)
                } else if item.ends != nil {
                    countdown
                } else if let progress = item.progress {
                    if large {
                        Text("\(Int((progress * 100).rounded()))%")
                    } else {
                        MinimalLiveIcon(item: item).frame(width: 16, height: 16)
                    }
                }
            }
        }
        .font(.system(size: large ? 22 : 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(item.tint)
        .lineLimit(1)
        .fixedSize()
    }

    /// "00:16.86", or "1:02:03.45" past an hour.
    static func stopwatchText(_ seconds: TimeInterval) -> String {
        let hundredths = max(0, Int((seconds * 100).rounded(.down)))
        let h = hundredths / 360_000, m = (hundredths / 6000) % 60, s = (hundredths / 100) % 60, c = hundredths % 100
        return h > 0 ? String(format: "%d:%02d:%02d.%02d", h, m, s, c) : String(format: "%02d:%02d.%02d", m, s, c)
    }

    @ViewBuilder private var countdown: some View {
        if let ends = item.ends, ends > Date() {
            Text(timerInterval: Date()...ends, countsDown: true)
        } else {
            Text("0:00")
        }
    }
}

struct LiveProgressBar: View {
    let item: LiveItem

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(item.tint)
                        .frame(width: max(5, geo.size.width * fraction(at: context.date)))
                        .animation(.linear(duration: 1), value: fraction(at: context.date))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }

    /// Timers count down; everything else fills up.
    private func fraction(at date: Date) -> CGFloat {
        if let progress = item.progress { return CGFloat(progress) }
        guard let ends = item.ends else { return 0 }
        let total = ends.timeIntervalSince(item.started)
        guard total > 0 else { return 1 }
        let elapsed = item.clockDate(date).timeIntervalSince(item.started) / total
        return CGFloat(item.style == .timer ? max(0, 1 - elapsed) : min(1, max(0, elapsed)))
    }
}

// MARK: - Device banner
// Headphones, a speaker or a display connected, or a file arrived by AirDrop:
// the icon on the left wing, battery or status on the right, the name underneath.
struct DeviceEventView: View {
    let isOut: Bool
    let event: DeviceEvent
    let initialWidth: CGFloat
    let initialHeight: CGFloat
    let onHoverChange: (Bool) -> Void
    @EnvironmentObject private var manager: ActivityManager

    private var tint: Color {
        event.kind == .airDrop ? Color(red: 0.35, green: 0.65, blue: 1.0) : .white
    }

    var body: some View {
        CustomNotchShape()
            .fill(Color.black)
            .frame(width: isOut ? initialWidth + 160 : initialWidth,   // wings wide enough for "Connected" to clear the notch
                   height: isOut ? initialHeight + 22 : initialHeight)
            .overlay(alignment: .top) {
                VStack(spacing: 2) {
                    HStack {
                        Image(systemName: event.icon)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(tint)
                            .symbolEffect(.bounce, value: isOut)
                            .frame(width: 24)
                        Spacer()
                        trailing
                    }
                    .padding(.horizontal, 13)
                    .frame(height: initialHeight)
                    MarqueeText(text: event.title, font: .system(size: 11, weight: .semibold),
                                color: .white, alignment: .center)
                        .padding(.horizontal, 18)
                }
                .tucked(isOut)
            }
            .contentShape(CustomNotchShape())
            .onHover(perform: onHoverChange)
            .onTapGesture { manager.openDevice(event) }
    }

    @ViewBuilder private var trailing: some View {
        let buds = event.batteries.filter { $0.label == "L" || $0.label == "R" }
        let main = buds.isEmpty ? event.batteries.first : buds.min { $0.percent < $1.percent }
        if let main {
            HStack(spacing: 5) {
                Text("\(main.percent)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                BatteryRing(percent: main.percent)
            }
            .foregroundStyle(main.percent <= 20 ? Color.red : Color.green)
            .transition(.opacity)
        } else {
            Text(event.subtitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint.opacity(0.8))
        }
    }
}

struct BatteryRing: View {
    let percent: Int
    @State private var shown: CGFloat = 0

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
            Circle().trim(from: 0, to: shown)
                .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 15, height: 15)
        .onAppear { withAnimation(.easeOut(duration: 0.8 * Motion.factor)) { shown = CGFloat(percent) / 100 } }
    }
}

// MARK: - Scrolling text
/// One line of text that scrolls sideways, pausing at the start of each pass, when
/// it's too long for its space. Short text just sits still.
struct MarqueeText: View {
    let text: String
    var font: Font
    var color: Color = .white
    var alignment: Alignment = .leading
    /// Points per second.
    var speed: Double = 28
    var pause: Double = 1.8
    var gap: CGFloat = 32

    @State private var textWidth: CGFloat = 0
    @State private var start = Date()

    private var label: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
    }

    var body: some View {
        // The hidden copy gives the line its height; the real text draws on top.
        Text(text).font(font).lineLimit(1).hidden()
            .frame(maxWidth: .infinity, alignment: alignment)
            .overlay {
                GeometryReader { geo in
                    if textWidth > geo.size.width + 1 {
                        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                            let x = offset(at: context.date)
                            HStack(spacing: gap) { label; label }
                                .offset(x: x)
                                .frame(width: geo.size.width, alignment: .leading)
                                .mask(edgeFade(offset: x))
                        }
                    } else {
                        label.frame(width: geo.size.width, height: geo.size.height, alignment: alignment)
                    }
                }
            }
            .background(label.hidden().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 })
            .clipped()
            .onChange(of: text) { start = Date() }
            .accessibilityLabel(text)
    }

    /// Fades the trailing edge always, and the leading edge only while the text is
    /// moving, so the first words are fully visible while the line rests at its start.
    private func edgeFade(offset x: CGFloat) -> some View {
        let travel = textWidth + gap
        let lead = max(0, min(1, -x / 12, (travel + x) / 12))
        return LinearGradient(stops: [.init(color: .black.opacity(1 - lead), location: 0), .init(color: .black, location: 0.06),
                                      .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                              startPoint: .leading, endPoint: .trailing)
    }

    private func offset(at date: Date) -> CGFloat {
        let travel = Double(textWidth + gap)
        let cycle = pause + travel / speed
        let t = date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : -CGFloat((t - pause) * speed)
    }
}
