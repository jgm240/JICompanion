<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Resources/Brand/Wordmark-light.png">
  <img alt="JICompanion" src="Resources/Brand/Wordmark-dark.png" width="420">
</picture>

A macOS companion app for Garmin watches that talk the GFDI protocol over Bluetooth Multi-Link. No phone, no cloud account.

> **Independent project.** Not affiliated with, endorsed or sponsored by Garmin or Apple. See [NOTICE.md](NOTICE.md).

## What it does

- Pairs with the watch using the watch's own passkey screen, then reconnects on its own
- Sets the watch clock and downloads heart rate, sleep, stress, activity and workout files
- **Fitness hexagons**: steps, active minutes and active calories, in the app, the menu bar and a widget
- Live heart-rate chart over the last 10 to 600 seconds
- Menu bar panel, widgets, Control Center controls, Shortcuts, Siri and Spotlight actions
- Weather, calendar, Mac notifications and music controls on the watch; find my watch / find my Mac
- Sends courses (from GPX) and workouts to the watch; Quick Look previews for `.gpx` and `.fit`
- Locks the Mac when you walk away with the watch (off by default), nudges and a morning brief

## Status

Built and tried with **one** watch: a first-generation Garmin solar model on firmware 19.10. Pairing, time sync, health sync and weather have been seen working on it; several other features have only unit tests or have not been tried on hardware. Other models may behave differently.

## Build

Needs macOS 14 or later and Xcode 26 or later (Control Center controls appear on macOS 26+).

```bash
swift test
./build-app.sh
open build/JICompanion.app
```

The app is signed ad hoc for your own Mac. Put the watch in phone pairing mode, then use **Device ▸ Scan** and enter the code the watch shows.

## Permissions and privacy

Each is asked for only for the feature that needs it: Bluetooth; Location (weather); Calendars; Automation and Accessibility (music); Full Disk Access (only if you turn on notification mirroring).

- Health data, the pairing key and logs stay in `~/Library/Application Support/JICompanion/`. The log contains device identifiers and raw protocol traffic: read it before sharing it.
- The only network requests are the weather forecast (coordinates rounded to about 1 km, sent to [Open-Meteo](https://open-meteo.com/)) and Apple's reverse geocoder for the place name.

## Limits

- Uses private macOS interfaces for locking the screen and reading "now playing", so it is not suitable for the App Store.
- Not a medical device. Heart rate, sleep, stress and readiness figures are for interest only.

## Licence

[AGPL-3.0-or-later](LICENSE). Credits and third-party terms are in [NOTICE.md](NOTICE.md).
