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
  <img src="docs/images/panel.png" width="560" alt="Music controls in the island">
</p>

## Features

| | |
|---|---|
| **Now Playing** | Album art and live sound bars, coloured from the artwork, for Apple Music and Spotify. Hover to open the controls: play/pause, skip, scrubbing, shuffle, repeat, a Lossless/Dolby Atmos badge, and switching between AirPlay speakers. |
| **Charging** | A banner with the battery level when you plug in, and another when the Mac is fully charged. |
| **Low battery** | A red warning at the level you choose (20% by default), then again at 10% and 5%. |
| **Volume and brightness** | Shown in the island in place of the macOS pop-ups. |
| **Lock screen** | The island stays on the lock screen, and the lock springs open when you unlock. |
| **Voice assistant** | Hold the microphone (F5) key and speak. It opens apps and Settings pages, turns Wi‑Fi, Bluetooth and Dark Mode on or off, sets timers and reminders, controls music, runs Shortcuts and answers questions. Everything runs on your Mac with Apple Intelligence. |
| **Settings** | Animation speed and bounce, every feature on or off, hover delay, the low-battery level and more. Click MacNotch in the Dock to open them. |

<p align="center">
  <img src="docs/images/charging.png" width="400" alt="Charging">
  <img src="docs/images/lowbattery.png" width="400" alt="Low battery">
</p>
<p align="center">
  <img src="docs/images/volume.png" width="400" alt="Volume">
  <img src="docs/images/lock.png" width="330" alt="Lock screen">
</p>

## Requirements

- A MacBook with a notch (Air or Pro with Apple silicon)
- macOS 26 Tahoe or later
- Apple Intelligence turned on, for the voice assistant

## Installation

1. Download **MacNotch-1.1.dmg** from the [latest release](../../releases/latest).
2. Open it and drag **MacNotch** onto the **Applications** folder.
3. Open MacNotch. macOS blocks it the first time, because the app isn't notarized by Apple (that needs a paid developer account). Click **Done**, then go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
   > Or run this in Terminal: `xattr -dr com.apple.quarantine /Applications/MacNotch.app`
4. Allow the permissions it asks for (see below). For the volume, brightness and mic keys to work, MacNotch needs **Accessibility**.

## Settings

Click **MacNotch in the Dock**, or open it again from Applications, to open its settings. They don't open by themselves when MacNotch starts at login.

<p align="center">
  <img src="docs/images/settings.jpg" width="560" alt="MacNotch settings">
</p>

- **General:** open at login, and switch each feature on or off.
- **Animations:** speed (Relaxed, Normal or Snappy), bounce on or off, and buttons that preview each animation in the notch.
- **Now Playing:** pick players, set the hover delay, choose whether to show the song title on track changes, use the real audio or a beat animation for the bars, and how long a paused song stays visible.
- **Battery:** charging and fully-charged banners, and the low-battery warning level (5–50%).
- **Volume & Brightness:** how long the banner stays up. Turn one off and macOS shows its usual pop-up for it again.
- **Lock Screen** and **Voice Assistant** switches. With the assistant off, the mic key goes back to macOS.
- **Permissions:** what's been allowed, with buttons that open the right System Settings page.

## Permissions

| Permission | Why |
|---|---|
| Accessibility | To take over the volume, brightness and microphone keys. MacNotch only acts on those keys and never reads or records your typing. |
| Automation (Music, Spotify, System Events) | To read what's playing, control playback and switch Dark Mode. |
| Microphone and Speech Recognition | For the voice assistant. It only listens while you hold the mic key, and speech is recognised on your Mac. |
| Reminders, Calendars, Bluetooth | Only when you ask the assistant for them. |

## Privacy

- Speech recognition and the assistant's answers run on your Mac. Nothing is sent to a server.
- MacNotch only goes online to look up the song that's playing with Apple: album artwork from the public iTunes Search API, and the album's Apple Music page to see if it's Lossless or Dolby Atmos. Web searches you ask the assistant for open in your browser.
- No analytics and no tracking.

## Building from source

Requirements: Xcode 26 or later.

```bash
git clone <this repository>
cd MacNotch
open MacNotch.xcodeproj
```

The project signs with a self-signed certificate called **MacNotch Local Signing**. Either create one in Keychain Access (**Certificate Assistant › Create a Certificate…**, type **Code Signing**), or set Signing to **Sign to Run Locally** in Xcode. With a certificate that stays the same, macOS keeps the Accessibility permission between builds.

To build the installer disk image:

```bash
./scripts/make-dmg.sh
```

This writes `dist/MacNotch-<version>.dmg` with its background and layout. The first run asks to let Terminal control Finder; that's what saves the window layout. The app icon is drawn by code:

```bash
swift scripts/make-icon.swift MacNotch/Assets.xcassets/AppIcon.appiconset
```

## Known limitations

- MacNotch uses a few private macOS interfaces: the lock-screen window layer, Bluetooth on/off and screen locking. That's why it can't be on the Mac App Store, and a future macOS update could break those features.
- It's designed for the built-in display of notched MacBooks.

## Credits

Built by **Aashrith Narayan Reddy Chittamuru**.

## License

[MIT](LICENSE)
