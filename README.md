# Tente

A Dynamic Island for the Mac's notch, modelled on Canopy 2, without Face ID, the iPhone portal and per-app EQ.

## Features

- **Media player.** Hover the notch to open it. It shows artwork, title and artist, a scrubbable progress bar, play/pause and next/previous. The left button can be like, shuffle, repeat or nothing; the right button switches audio output. The player picks up Apple-Music-style colours from the album art, shows time-synced lyrics (from LRCLIB) and has a visualiser. It works with any app, via MediaRemoteAdapter.
- **Compact mode.** Artwork on one side of the notch, dancing bars on the other. It can collapse when music pauses.
- **Overlays.**
  - Volume and brightness, in a notch style or an Apple style.
  - Charger connect, in a macOS 26 or macOS 27 style.
  - Earbuds connecting, with left/right/case battery. This works for **AirPods** and **Samsung Galaxy Buds2** (read over Samsung's RFCOMM channel).
  - Output changes, Focus on/off, and the Galaxy Buds noise-control mode.
- **Pages.** Swipe across the open island to flip between the player, the weather (Open-Meteo) and a file shelf. To use the shelf, drag files onto the notch.
- **Lock screen.** A Liquid Glass player card (clear or frosted) with an adjustable position, widgets (weather, battery, Focus), lyrics, an optional full-art background and Keep Awake.
- **General.** Expand on hover, haptics, hide in fullscreen, hide from screen capture, all screens or the notch screen only, a simulated notch on displays without one, and size tuning with a red outline.

## Install

Download `Tente.dmg` from [Releases → latest](https://github.com/parobitaagency/tente/releases/latest) and drag Tente into Applications. The app is ad-hoc signed, so the first time you open it, right-click it and choose **Open**.

Permissions:

- **Bluetooth:** earbud battery.
- **Location:** weather. You can type a city instead.
- **Full Disk Access:** only needed to see which Focus is on.
- **Automation → Music:** only for the heart button with Apple Music.

## Build

Every push to `main` builds on GitHub Actions (macOS 26 runner) and publishes the DMG as the `latest` release. To build locally (requires Xcode 26 and cmake), run `bash Scripts/build.sh`.

## Credits

- [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) (BSD-3)
- [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow)
- Galaxy Buds message format as documented by [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)
- Lyrics: [LRCLIB](https://lrclib.net)
- Weather: [Open-Meteo](https://open-meteo.com)
