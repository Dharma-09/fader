<div align="center">

# Fader

**A volume knob for every app on your Mac.**

Turn Safari down, boost a quiet call, mute Slack, give your music more bass, switch to your AirPods and skip a track, all from the menu bar.

[![Build](https://github.com/Dharma-09/fader/actions/workflows/build.yml/badge.svg)](https://github.com/Dharma-09/fader/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14.2+](https://img.shields.io/badge/macOS-14.2%2B-black)
![Free](https://img.shields.io/badge/price-free-brightgreen)

<img src="docs/fader-light.png" width="360" alt="Fader menu, light mode"> <img src="docs/fader-dark.png" width="360" alt="Fader menu, dark mode">

</div>

## What it does

- **Volume per app, 0–200%.** Every app that is making sound gets its own slider. Past 100% it boosts, with a soft limiter so it never crackles.
- **Mute any app** with one click, without touching the others.
- **EQ per app.** Bass, mid and treble, ±12 dB each, so your music can have more low end while a podcast stays clear.
- **Switch output.** Speakers, AirPods, a display or AirPlay, from the top of the menu.
- **Mac volume.** The same volume your keyboard keys change, with mute.
- **Music and Spotify controls.** See what's playing, play, pause, skip and scrub.
- **Remembers your settings** for each app, and picks them up again next time the app plays.

Fader only steps in for apps you change. An app left at 100%, unmuted and with a flat EQ plays straight to your speakers, untouched.

## Install

**Homebrew**

```sh
brew install --cask dharma-09/studionine/fader
```

**Download:** get the `.dmg` from the [latest release](https://github.com/Dharma-09/fader/releases/latest) and drag Fader to Applications.

Fader isn't notarized yet, so the first time, right-click Fader in Applications and choose **Open**.

**Needs** macOS 14.2 Sonoma or later, on Apple silicon or Intel.

## Permissions

| Permission | Why | When it's asked |
|---|---|---|
| Screen & System Audio Recording | Fader takes an app's sound, changes its volume and EQ, and plays it back. Sound is processed on your Mac and is never recorded or sent. | The first time you change an app's volume, mute it or touch its EQ |
| Automation for Music or Spotify | To show the current track and play, pause and skip | The first time Fader sees Music or Spotify open |

Fader never opens Music or Spotify by itself.

## How it works

Since macOS 14.2, Core Audio can tap the sound of a single process. For each app you change, Fader:

1. creates a **process tap** for that app (and its helper processes, such as Chrome's renderers or Safari's web content) with *muted when tapped*, so the original sound stops going to the speakers;
2. creates a private **aggregate device** that pairs the tap with your output device;
3. runs the sound through its own path in the IO callback: **3-band EQ** (RBJ biquads: low shelf 110 Hz, peak 1 kHz, high shelf 7.5 kHz), **volume** on a squared curve (50% ≈ -12 dB, 200% ≈ +12 dB) that glides between values so sliders don't click, and a **soft limiter**.

Change the output device and the taps are rebuilt for it. Set an app back to 100% and flat, and its tap is removed.

The sound path (`FaderCore`) is plain Swift with no Apple frameworks, and is unit-tested on macOS and Linux.

## Build from source

```sh
git clone https://github.com/Dharma-09/fader
cd fader
swift test                # the sound path's tests
./scripts/build-app.sh    # dist/Fader.app and dist/Fader-<version>.dmg
```

`Fader --snapshot out.png [--dark]` draws the menu with sample data, which is how the screenshots above are made.

| Folder | What's in it |
|---|---|
| `Sources/FaderCore` | Gain curve, limiter, EQ filters, the per-app sound path, saved settings |
| `Sources/Fader` | The menu bar app: Core Audio taps, devices, Music and Spotify, SwiftUI |
| `Tests/FaderCoreTests` | Tests for the sound path |

## Limits

- Apps that play through their own audio driver, or that play to a device other than the Mac's current output, can't be changed.
- Fader handles the output device's first stream. Multi-stream audio interfaces get the app's sound on their first outputs.
- Now playing works with Music and Spotify. Other players still get per-app volume.

## Free, from studio nine

Fader is free and open source under the [MIT licence](LICENSE). It's made by [studio nine](https://getstudionine.com/?ref=fader-github), who also make small paid apps for your Mac.

## Star history

[![Star History Chart](https://api.star-history.com/svg?repos=Dharma-09/fader&type=Date)](https://star-history.com/#Dharma-09/fader&Date)
