<p align="center">
  <img src="docs/images/icon.png" width="128" alt="MacNotch icon">
</p>

<h1 align="center">MacNotch</h1>

<p align="center">
  A Dynamic Island for your MacBook's notch.<br>
  Music, charging, volume, brightness, the lock screen and an on-device voice assistant, animated right around the notch.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download the latest release</b></a>
</p>

<p align="center">
  <img src="docs/images/demo.gif" width="582" alt="MacNotch in action: music, controls, charging and AirPods">
</p>

## Features

| | |
|---|---|
| **Now Playing** | Album art and live sound bars, coloured from the artwork, for Apple Music and Spotify. Hover to open the controls: play/pause, skip, scrubbing, shuffle, repeat, a Lossless/Dolby Atmos badge, and switching between AirPlay speakers. |
| **Two activities at once** | When two things are going on, say charging while music plays, the newer one fills the island and the other waits in a small circle on its right that moves with it, and the two are centred on the notch together. Click the circle, or swipe sideways on the island with two fingers, to swap them. |
| **Timers and stopwatch** | Timers and the stopwatch you start in the Clock app, with Siri or with the voice assistant count down (or up) live in the island, with a ring in the circle. Pause, resume and take laps from the island's large view. |
| **Headphones and displays** | AirPods, Beats and Bluetooth speakers show their name and battery when they connect; monitors, AirPlay and Sidecar displays show when they connect or mirror. Optionally, files arriving by AirDrop. |
| **Live activities for any app** | Scripts, Shortcuts and other apps can show their own live activity (a delivery, a ride, a score, a build) with a `macnotch://` link. See [Live activities for developers](#live-activities-for-developers). |
| **Charging** | A banner with the battery filling up to its level when you plug in, and another when the Mac is fully charged. |
| **Low battery** | A red warning at the level you choose (20% by default), then again at 10% and 5%. |
| **Volume and brightness** | Shown in the island in place of the macOS pop-ups. |
| **Lock screen** | The island stays on the lock screen, and the lock springs open when you unlock. |
| **Voice assistant** | Hold the microphone (F5) key and speak. It opens apps and Settings pages, turns Wi‑Fi, Bluetooth and Dark Mode on or off, sets timers and reminders, controls music, runs Shortcuts and answers questions. Everything runs on your Mac with Apple Intelligence. |
| **Automatic updates** | MacNotch checks GitHub for new versions once a day, shows a banner in the notch when one is out, and installs it in place with one click. Your settings and permissions carry over. |
| **Settings** | Animation speed and bounce, every feature on or off, hover delay, the low-battery level and more. Click MacNotch in the Dock to open them. |

<p align="center">
  <img src="docs/images/charging.png" width="400" alt="Charging">
  <img src="docs/images/lowbattery.png" width="400" alt="Low battery">
</p>
<p align="center">
  <img src="docs/images/volume.png" width="400" alt="Volume">
  <img src="docs/images/lock.png" width="330" alt="Lock screen">
</p>
<p align="center">
  <img src="docs/images/twoactivities.png" width="424" alt="A timer in the island with the song waiting in the circle">
  <img src="docs/images/headphones.png" width="424" alt="AirPods connecting">
</p>
<p align="center">
  <img src="docs/images/timer.png" width="400" alt="A timer's large view">
  <img src="docs/images/liveactivity.png" width="400" alt="A live activity from another app">
</p>

## Requirements

- A MacBook with a notch (Air or Pro with Apple silicon)
- macOS 26 Tahoe or later
- Apple Intelligence turned on, for the voice assistant

## Installation

1. Download **MacNotch-&lt;version&gt;.dmg** from the [latest release](../../releases/latest).
2. Open it and drag **MacNotch** onto the **Applications** folder.
3. Open MacNotch. macOS blocks it the first time, because the app isn't notarized by Apple (that needs a paid developer account). Click **Done**, then go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
   > Or run this in Terminal: `xattr -dr com.apple.quarantine /Applications/MacNotch.app`
4. Allow the permissions it asks for (see below). For the volume, brightness and mic keys to work, MacNotch needs **Accessibility**.

## Updates

From version 1.2 on, MacNotch updates itself. When a new version comes out, a banner appears in the notch. Click it, or open **Settings › Updates**, and choose **Install and Relaunch**. MacNotch downloads the new version from this repository's releases, checks it, swaps it in and reopens. You don't need to download the disk image again, and macOS keeps MacNotch's permissions.

- **Check Now** in Settings › Updates looks right away. The **MacNotch › Check for Updates…** menu item does the same.
- Turn off **Check for updates automatically** if you'd rather check yourself.
- Coming from 1.0 or 1.1? Install the latest version from the disk image once. Updates are automatic after that.

## Settings

Click **MacNotch in the Dock**, or open it again from Applications, to open its settings. They don't open by themselves when MacNotch starts at login.

<p align="center">
  <img src="docs/images/settings.jpg" width="560" alt="MacNotch settings">
</p>

- **General:** open at login, and switch each feature on or off.
- **Animations:** speed (Relaxed, Normal or Snappy), bounce on or off, and buttons that preview each animation in the notch.
- **Live Activities:** the second-activity circle, Clock timers and the stopwatch, headphones, displays, AirDrop, and whether other apps may start live activities.
- **Now Playing:** pick players, set the hover delay, choose whether to show the song title on track changes, use the real audio or a beat animation for the bars, and how long a paused song stays visible.
- **Battery:** charging and fully-charged banners, and the low-battery warning level (5–50%).
- **Volume & Brightness:** how long the banner stays up. Turn one off and macOS shows its usual pop-up for it again.
- **Lock Screen** and **Voice Assistant** switches. With the assistant off, the mic key goes back to macOS.
- **Permissions:** what's been allowed, with buttons that open the right System Settings page.
- **Updates:** the installed version, Check Now, automatic checks on or off, and the release notes of a new version.

## Using the island

- **Hover** over the island to open its large view (music controls, timer…). **Long-press** opens it straight away.
- **Click** any empty part of the island to open the app behind it: Clock for a timer, the app that started an activity, or Music or Spotify from the music controls.
- **Click the circle** on the right to bring the second activity to the front.
- **Swipe with two fingers** over the island: sideways swaps the two activities, up tucks a banner or the large view away, down opens the large view.

## Live activities for developers

Any app, script or shortcut can put its own live activity in the island by opening a `macnotch://activity` link. Use `open -g` from Terminal so the app you're in keeps the focus, or the **Open URLs** action in Shortcuts.

```bash
open -g "macnotch://activity?id=pizza&title=Pizza&subtitle=Out%20for%20delivery&icon=bicycle&color=orange&minutes=12&app=com.apple.Maps"
```

Send the same `id` again to update it, and end it when it's over:

```bash
open -g "macnotch://activity?id=pizza&progress=0.8&trailing=2%20min&subtitle=Almost%20there&alert=1"
```

```bash
open -g "macnotch://activity/end?id=pizza"
```

| Option | What it does |
|---|---|
| `id` | Required. Names the activity, so later links update or end it. |
| `title`, `subtitle` | The text in the large view. |
| `icon` | An SF Symbol name, such as `bicycle`, `car.fill`, `airplane` or `hammer.fill`. |
| `color` | A colour name (`orange`, `green`, `blue`…) or a hex value such as `%2330D158`. |
| `minutes`, `seconds` or `ends` | A countdown, in minutes or seconds from now, or until a Unix time. |
| `progress` | 0 to 1 (or 0 to 100). Shows a ring and a progress bar. |
| `trailing` | Short text for the right of the island, such as `8 min` or `2–1`. |
| `app` | The bundle ID of the app that a click opens. Its icon is shown too. |
| `url` | A link that a click opens instead. |
| `alert=1` | Brings the activity to the front and opens its large view for a few seconds. |

`macnotch://activity/endall` ends every activity started this way. Apps can also post the distributed notification `com.gng.MacNotch.activity` with the same keys in its `userInfo` (plus `action` = `end`). Up to six outside activities can run at once; one that isn't updated for 8 hours is removed. You can turn this off in **Settings › Live Activities**.

## Permissions

| Permission | Why |
|---|---|
| Accessibility | To take over the volume, brightness and microphone keys, and to press Clock's pause and lap buttons when you use them in the island. MacNotch only acts on those keys and never reads or records your typing. |
| Automation (Music, Spotify, System Events) | To read what's playing, control playback and switch Dark Mode. |
| Microphone and Speech Recognition | For the voice assistant. It only listens while you hold the mic key, and speech is recognised on your Mac. |
| Reminders, Calendars, Bluetooth | Only when you ask the assistant for them. |
| Downloads folder | Only if you turn on AirDrop in Settings › Live Activities, to notice files arriving by AirDrop. |

## Privacy

- Speech recognition and the assistant's answers run on your Mac. Nothing is sent to a server.
- MacNotch only goes online to look up the song that's playing with Apple: album artwork from the public iTunes Search API, and the album's Apple Music page to see if it's Lossless or Dolby Atmos. Web searches you ask the assistant for open in your browser.
- Once a day MacNotch asks GitHub for its latest release, to see if there's an update. You can turn this off in Settings › Updates. Nothing about you or your Mac is sent.
- No analytics and no tracking.

## Building from source

Requirements: Xcode 26 or later.

```bash
git clone <this repository>
cd MacNotch
open MacNotch.xcodeproj
```

The project signs with a self-signed certificate called **MacNotch Local Signing**. Either create one in Keychain Access (**Certificate Assistant › Create a Certificate…**, type **Code Signing**), or set Signing to **Sign to Run Locally** in Xcode. With a certificate that stays the same, macOS keeps the Accessibility permission between builds.

## Publishing an update

Existing copies of MacNotch find new versions on their own. To release one:

1. Raise the version (**MARKETING_VERSION**, and **CURRENT_PROJECT_VERSION** by one) in the project's build settings.
2. Build the Release app (**Product › Archive**, then **Distribute App › Custom › Copy App**) and put it in a disk image named `MacNotch-<version>.dmg`.
3. On GitHub, draft a new release with the tag `v<version>` (for example `v1.3`), paste the notes and attach the disk image. The notes appear in the app's Updates page.

The updater only installs a disk image attached to a release of this repository, containing MacNotch with that exact version and signed with the **same certificate** as the copy that's running. Always build releases with the same signing certificate. If it changes, existing copies refuse the update and people have to install the new version by hand once.

## Known limitations

- MacNotch uses a few private macOS interfaces: the lock-screen window layer, Bluetooth on/off and screen locking. That's why it can't be on the Mac App Store, and a future macOS update could break those features.
- It's designed for the built-in display of notched MacBooks.

## Credits

Built by **Aashrith Narayan Reddy Chittamuru**.

## License

[MIT](LICENSE)
