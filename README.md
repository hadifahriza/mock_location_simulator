# Mock Location Simulator

Mock Location Simulator is a Flutter app for developers and QA testers. You build a route with several stops, pick a vehicle, and the app moves the device's reported location along that route. It keeps going when the app is in the background or the screen is off. Use it to test location-aware features (tracking, geofences, navigation, ETA logic) without leaving your desk.

![Simulation screen](docs/images/simulation.gif)

> The screenshot or GIF above is a placeholder. Record one from a device and save it as `docs/images/simulation.gif` (see [docs/images/README.md](docs/images/README.md)).

> **For testing and development only.** Don't use mock locations to deceive third-party services, break their terms, or get around location-based security or fraud controls. See [SECURITY.md](SECURITY.md).

## Key features

- **Google Maps-like map** (OpenStreetMap tiles): zoom, compass and recenter controls, your current location, tap to add waypoints, and place search with autocomplete.
- **Multi-point routes**: add, remove and drag-and-drop reorder waypoints, with an optional pause at each one. Total distance and estimated time update as you edit.
- **Road-following routing** through OSRM (free) or the Google Directions API, or straight lines when offline. The routing engine is behind an interface, and responses are cached to save quota.
- **Four vehicles**: walking, bicycle, motorcycle and car. Each has its own speed range and routing profile. Speed varies randomly within the range, and the vehicle slows for sharp turns and before stops.
- **Simulation controls**: start, pause, resume, stop, playback at 0.5x, 1x or 2x, and loop. A live panel shows distance traveled, distance remaining, ETA, speed, heading and accuracy.
- **Optional realism**: Gaussian positional jitter and accuracy noise, each of which can be switched off.
- **Background execution** on Android: a foreground service with a persistent notification (Pause/Resume/Stop) and a partial wake lock. If the OS kills the app, the simulation can be restored.
- **Clean mock delivery**: the GPS and network test providers are removed when the simulation stops.
- **Import and export**: GPX (standard, and a timed variant for Xcode) and the app's own JSON format.
- **Setup guide**: step-by-step onboarding for permissions, Developer Options and selecting the mock location app.

## Supported platforms

| Platform | Status | Notes |
|---|---|---|
| Android 7.0+ (API 24+) | Full | Mocks the location for every app on the device. Requires Developer Options. |
| iOS | Limited | iOS doesn't let apps change the system location. You can build and preview routes in the app, then export them as GPX for Xcode's *Simulate Location*. |

Details: [docs/PLATFORM_SETUP.md](docs/PLATFORM_SETUP.md).

## Prerequisites

- Flutter **3.50 or newer** (stable). Developed with Flutter 3.50.2 and Dart 3.14.
- Android SDK with platform 36 and a JDK 17 (Android Studio's bundled JDK works).
- An Android device or emulator with Developer Options enabled.
- For iOS GPX playback: a Mac with Xcode 16 or newer.

## Setup

```bash
git clone <your-fork-url> mock_location_simulator
cd mock_location_simulator
flutter pub get
flutter run            # pick your Android device
```

### API keys (optional)

No key is needed. By default, routing uses the free public OSRM servers at `routing.openstreetmap.de`, and place search uses OpenStreetMap Nominatim.

To use Google Directions instead:

1. Enable the **Directions API** in a Google Cloud project with billing, and create an API key. Restrict the key to the Directions API.
2. In the app, open **Settings → Routing**, choose **Google Directions** and paste the key.

The key is stored only on the device, in local Hive storage, and is never committed to the repository.

To use your own OSRM server, choose **OSRM** in Settings and enter its base URL, for example `http://192.168.1.10:5000`.

## Enable mock locations on Android

1. **Enable Developer Options:** open *Settings → About phone* and tap **Build number** seven times. On Samsung, it's under *About phone → Software information*.
2. **Select the mock location app:** open *Settings → System → Developer options → Select mock location app* and choose **Mock Location Simulator**.
3. In the app, open **☰ → Setup guide**. Every step should show a green check.

If you skip step 2, the simulation still runs inside the app, but Android rejects the fake locations and other apps keep seeing your real position. The simulation screen shows a red banner with a **Fix** button when this happens.

## Quick usage

1. **Create a route:** tap the map to drop waypoints, or search for a place. Open **Edit route** to rename waypoints, set pauses and drag rows to reorder them. Tap 💾 to save.
2. **Choose a vehicle:** tap the vehicle chip on the home card. The sheet shows the estimated time for each vehicle.
3. **Start:** tap **Start**. Then lock the phone or switch apps. The notification shows progress and has Pause and Stop buttons.

To try the app right away, open **☰ → Saved routes → ✨ Load sample routes**. This loads the files from [`examples/routes/`](examples/routes).

## Project structure

```
lib/
  core/geo/                 Haversine, bearing, interpolation (pure Dart)
  domain/
    entities/               SimRoute, Waypoint, Vehicle, SimulationState, AppSettings
    repositories/           Storage interfaces
    services/               RoutingEngine, MockLocationProvider, BackgroundRunner, PlaceSearchService
    simulation/             PolylineTrack, SpeedModel, SimulationEngine (no Flutter imports)
  data/
    routing/                OSRM, Google Directions, straight line, caching decorator
    storage/                Hive (hive_ce) repositories + in-memory versions
    platform/               Method/event channel clients for Android
    io/                     GPX and JSON codecs
    geocoding/              Nominatim place search
  presentation/
    controllers/            RouteDraftController, SimulationController (Riverpod Notifiers)
    screens/                The seven screens
    widgets/                Map helpers, search field
android/app/src/main/kotlin/…/
  MockLocationApplication   Owns the cached Flutter engine
  MockLocationController    LocationManager test providers
  SimulationForegroundService + SimulationNotifications
  PlatformChannels          Channel wiring and notification event bus
examples/routes/            Sample JSON and GPX routes (bundled as assets)
test/                       Unit and widget tests
docs/                       Architecture, platform setup, algorithm
```

## Running tests

```bash
flutter test                         # everything
flutter test test/domain             # interpolation, distance, heading, engine
flutter test test/presentation       # RouteBuilderScreen widget tests, controller
flutter analyze                      # static analysis (must be clean)
```

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Red banner: "Android blocked the mock location" (`SecurityException`) | The app isn't selected in *Developer options → Select mock location app*. Select it and restart the simulation. |
| Simulation stops after a few minutes with the screen off | Your phone maker's battery manager is killing background apps. Set the app's battery usage to **Unrestricted** (Setup guide, step 5) and see [dontkillmyapp.com](https://dontkillmyapp.com). If the process is killed, reopening the app offers to restore the simulation. |
| No notification while simulating | Notifications are denied (Android 13+). Allow them in the Setup guide. The simulation runs either way. |
| Other apps still show the real location | Check that the Setup guide is all green. Some apps read `Location.isMock()` and ignore mock fixes on purpose; this is expected. |
| "Routing server is busy" or no route | The public OSRM server is rate-limited, or no road connects the points for this profile. Retry, pick another vehicle, switch to straight lines, or use your own OSRM server. |
| Fake location remains after a crash | Start and stop any simulation, or reopen the app and choose **Discard** in the restore prompt. Both remove the test providers. |
| Gradle: `Could not close incremental caches` on Windows | The Kotlin compiler fails when the pub cache and the project are on different drives. `android/gradle.properties` already sets `kotlin.incremental=false` to avoid it. |
| `Building assets for package:… failed` on Windows during `flutter test` | A malformed entry in your `PATH` (for example, stray quotes) breaks `vcvars64.bat`. Fix the PATH entry. This project avoids packages with native build hooks for this reason. |

## Documentation

- [Architecture](docs/ARCHITECTURE.md): layers, the UI ↔ service link, data flow, and adding a routing engine
- [Platform setup](docs/PLATFORM_SETUP.md): Android versions and manifest, and iOS GPX workflow
- [Simulation algorithm](docs/SIMULATION_ALGORITHM.md): interpolation, speed, jitter, heading and formulas
- [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Code of Conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md)

## License

[MIT](LICENSE), pending confirmation by the maintainer.

Map data © OpenStreetMap contributors. Routing by OSRM / FOSSGIS. Geocoding by Nominatim. Follow each service's usage policy.
