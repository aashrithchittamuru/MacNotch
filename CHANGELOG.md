# Changelog

## 1.3

### New
- **Two activities at once.** When two things are going on, the newer one fills the island and the other waits in a small circle on its right.
  - Charging while music plays: the charging banner is in front and the album artwork rides along beside it in the circle, moving as the island grows and shrinks.
  - The island and the circle are centred on the notch together.
  - Click the circle, or swipe sideways on the island with two fingers, to swap them.
- **Timers and the stopwatch in the island.** Timers and the stopwatch you start in the Clock app, with Siri or with the voice assistant count live in the island, with a ring in the circle. Pause and resume them, and take stopwatch laps, from the island's large view; MacNotch presses Clock's own buttons for you. A paused one shows its time with a pause sign and leaves the island after 30 seconds. Clicking one opens Clock.
- **Calls and recordings.** When an app uses the microphone, the island shows it with its icon and a running time:
  - FaceTime, Zoom, Teams, Slack, Discord, WhatsApp, Webex and other calls in green, with a video icon when the camera is on.
  - Voice Memos, QuickTime and other recordings in red.
  - The large view has a microphone mute button.
- **Headphones and speakers.** AirPods, Beats and Bluetooth speakers show their name when they connect, with the battery level when the device reports it. AirPlay audio shows too.
- **Displays.** A banner when a monitor, an AirPlay display or Sidecar connects, or when the screen starts mirroring.
- **AirDrop** (optional). A banner when a file arrives by AirDrop; click it to see the file in Finder.
- **Live activities for any app.** Scripts, Shortcuts and other apps can show their own live activity, such as a delivery, a ride, a score or a build, with a `macnotch://activity` link: a title, an icon, a colour, a countdown, progress and the app that a click opens. See the README.
- **New ways to use the island.**
  - Long-press opens the large view straight away.
  - Swipe up on the island to tuck a banner or the large view away, and down to open it.
  - Click any empty part of the island to open the app behind it: Clock, the call, the app that started an activity, or Music or Spotify from the music controls.
- **Bigger music controls.** Hover over the island and the album artwork grows big from its place beside the notch, with a soft glow in its colours. The sound bars sit beside the song title, AirPlay moves to the bottom-right corner, and shuffle and repeat sit together on the left.
- **Long titles scroll.** A song title, artist, activity or device name that's too long for its space scrolls through instead of being cut off.
- **One font everywhere.** The song title shown when a track starts, and the live activity times, now use the same font as the rest of the island.
- **Charging animation.** The battery in the charging banner fills up to its level as the banner opens, and the banner stays up a little longer. The charging and low-battery banners are longer, so the percentage is always clear of the notch, even with the circle beside them.
- **Settings › Live Activities** to turn each of these on or off.

### Fixed
- **Smoother song changes.** When the next song starts, its title, artwork and colours change together, and the island no longer flicks back to the previous song for a moment.

## 1.2

### New
- **Automatic updates.** MacNotch checks this repository's GitHub releases once a day.
  - When a new version is out, a banner appears in the notch. Click it to see what's new.
  - **Install and Relaunch** downloads the new version, checks it, swaps it in and reopens. Settings and permissions carry over.
  - The update is only installed if it's MacNotch, the version the release says, and signed with the same certificate as the copy you have.
  - Can't replace itself (for example when run from the disk image)? MacNotch opens the downloaded disk image instead.
- **Settings › Updates.** The installed version, Check Now, automatic checks on or off, Skip This Version, and the release notes.
- **MacNotch › Check for Updates…** in the menu.
- **An "Updated" banner** in the notch after an update.
- Settings now know which version you're upgrading from, so later versions can carry your settings forward when something changes.

## 1.1

### New
- **Settings window.** Click MacNotch in the Dock to open it.
  - Animation speed: Relaxed, Normal or Snappy.
  - Bounce on or off, and preview buttons for each animation.
  - Turn each feature on or off.
  - Now Playing options: players, hover delay, title on track change, live or animated bars, and how long a paused song stays.
  - Low-battery warning level.
  - How long the volume and brightness banner stays up.
  - Open at login.
  - Permission status.
- **Low battery warning** at your chosen level, then again at 10% and 5%. It shows "Low Battery" with the charge and a red battery.
- **AirPlay speakers listed inside the island**, in place of a pop-up menu.
- **New app icon and installer disk image.**

### Fixed
- The island's invisible window no longer blocks clicks near the notch, so text in Spotlight and menu-bar items next to the notch can be clicked again.
- The playback controls no longer flash for a moment after you move the pointer away from the island.
- The AirPlay list no longer opens behind the island or freezes the Mac.

## 1.0
- First release:
  - Now Playing for Apple Music and Spotify.
  - Charging banner.
  - Volume and brightness banners.
  - Lock-screen island.
  - On-device voice assistant.
