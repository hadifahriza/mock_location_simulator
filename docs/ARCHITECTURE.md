# Architecture

The app uses a simple Clean Architecture with three layers. Dependencies point inward: presentation → domain ← data. The domain layer has no Flutter, HTTP or storage imports. That keeps the simulation algorithm fast to unit test and lets every external system be replaced with a fake.

```mermaid
flowchart TB
  subgraph Presentation["Presentation (Flutter + Riverpod)"]
    Screens["Screens & widgets"]
    RDC["RouteDraftController"]
    SC["SimulationController"]
  end
  subgraph Domain["Domain (pure Dart)"]
    Entities["Entities: SimRoute, Waypoint, Vehicle, SimulationState"]
    Engine["SimulationEngine + PolylineTrack + SpeedModel"]
    Ifaces["Interfaces: RoutingEngine, MockLocationProvider,\nBackgroundRunner, PlaceSearchService, Repositories"]
  end
  subgraph Data["Data"]
    Routing["OSRM / Google / StraightLine\n+ CachingRoutingEngine"]
    Hive["Hive repositories"]
    Channels["Android channel clients"]
    Codecs["GPX / JSON codecs"]
  end
  subgraph Android["Android (Kotlin)"]
    App["MockLocationApplication\n(cached FlutterEngine)"]
    MLC["MockLocationController\n(LocationManager test providers)"]
    FGS["SimulationForegroundService\n(notification + wake lock)"]
  end

  Screens --> RDC & SC
  RDC --> Ifaces
  SC --> Engine
  SC --> Ifaces
  Routing -. implements .-> Ifaces
  Hive -. implements .-> Ifaces
  Channels -. implements .-> Ifaces
  Channels <-->|MethodChannel / EventChannel| MLC & FGS
  App --> Channels
```

## Layers

| Layer | Folder | Responsibility |
|---|---|---|
| Presentation | `lib/presentation/` | Screens, widgets and Riverpod controllers. Turns user intent into domain calls and domain state into UI. |
| Domain | `lib/domain/`, `lib/core/` | Entities, interfaces, and the simulation engine. Has no I/O and no timers. |
| Data | `lib/data/` | Implements the domain interfaces: HTTP routing and search, Hive storage, platform channels, and file formats. |
| Platform | `android/app/src/main/kotlin/` | Test location providers, foreground service, notification, wake lock. |

## Technology choices

- **State management: Riverpod 3** (`flutter_riverpod`). Providers double as the dependency-injection container, so tests swap any interface with `overrideWithValue` (see `test/helpers/fakes.dart`). We use plain `Notifier` classes without code generation, to keep the build simple. Bloc would also work. Riverpod was chosen because DI and state come from a single library.
- **Map: `flutter_map`** with OpenStreetMap tiles. It needs no API key, so the app runs right after cloning. `google_maps_flutter` would require a Maps SDK key and Play services before anything renders.
- **Local storage: Hive (`hive_ce`)**. It's pure Dart, fast, and needs no native setup. Values are stored as JSON strings, so there are no generated type adapters, and the stored shape matches the JSON export format. We use `hive_ce`, not `hive_ce_flutter`, because the latter compiles a native helper with the host C toolchain, which makes CI and Windows setups fragile.
- **Background work: a custom Kotlin foreground service** plus a cached Flutter engine, instead of `flutter_foreground_task` or `flutter_background_service`. Those plugins run Dart in a *second* isolate, where our own platform channel for mock locations isn't registered, and they add a second copy of the app state. Keeping a single engine alive is simpler and keeps one source of truth (see below).

## How the UI talks to the foreground service

On Android, the Flutter engine is created by `MockLocationApplication`, not by the activity, and stored in `FlutterEngineCache`. `MainActivity` attaches to that engine and returns `false` from `shouldDestroyEngineWithHost()`. As a result:

- The Dart isolate, including `SimulationController` and its one-second `Timer`, lives as long as the **process**.
- `SimulationForegroundService` keeps the process alive at foreground priority and holds a partial wake lock, so the timer keeps firing with the screen off and after the activity is destroyed.
- The service has no simulation logic. It shows the notification and forwards button presses to Dart.

Three channels connect the two sides (names in `lib/data/platform/platform_channels.dart` and `PlatformChannels.kt`):

| Channel | Type | Purpose |
|---|---|---|
| `mock_location_simulator/mock_location` | Method | `getStatus`, `start`, `setLocation`, `stop`, `openDeveloperOptions` |
| `mock_location_simulator/background` | Method | `startService`, `updateNotification`, `stopService` |
| `mock_location_simulator/background_events` | Event | Notification actions `pause` / `resume` / `stop` → Dart |

```mermaid
sequenceDiagram
  actor User
  participant UI as SimulationScreen
  participant SC as SimulationController (Dart)
  participant MLC as MockLocationController (Kotlin)
  participant FGS as SimulationForegroundService
  participant LM as LocationManager

  User->>UI: Start
  UI->>SC: start(route, path)
  SC->>MLC: getStatus / start
  MLC->>LM: addTestProvider(gps, network) + setTestProviderEnabled
  SC->>FGS: startService(title, text)
  FGS->>FGS: startForeground(type=location), acquire wake lock
  loop every second
    SC->>SC: engine.tick(dt)
    SC->>MLC: setLocation(lat, lng, bearing, speed, accuracy)
    MLC->>LM: setTestProviderLocation(...)
    SC->>FGS: updateNotification(progress)
  end
  User->>FGS: taps "Pause" in notification
  FGS-->>SC: event "pause" (EventChannel)
  SC->>SC: engine.pause()
  User->>UI: Stop
  UI->>SC: stop()
  SC->>MLC: stop → removeTestProvider(gps, network)
  SC->>FGS: stopService → release wake lock, remove notification
```

### Process death and restore

Every five ticks, and on pause, `SimulationController` saves a snapshot to Hive: the route, the routed path and the engine state. If the OS kills the process, the service is not restarted (`START_NOT_STICKY`), and any restart with a null intent removes the test providers. On the next launch, `MapHomeScreen` offers to **Restore** (the simulation comes back paused) or **Discard** (which also removes any leftover test providers).

## Simulation state machine

```mermaid
stateDiagram-v2
  [*] --> idle
  idle --> running: start()
  running --> paused: pause() / notification Pause
  paused --> running: resume() / notification Resume
  running --> stopped: stop() / notification Stop
  paused --> stopped: stop()
  running --> stopped: reached destination (completed = true, loop off)
  running --> running: reached destination (loop on, loopCount++)
  stopped --> running: restart()
  stopped --> [*]
  note right of paused: Restored snapshots\nalways start here
```

A waypoint pause is **not** a separate status. The engine stays `running` with `dwellRemainingS > 0` and speed 0, so the ETA, the notification and loop behave consistently.

## Data flow: route → position → OS

```mermaid
flowchart LR
  W["Waypoints\n(RouteDraft)"] -->|debounced| RE["RoutingEngine.route()\n(cached)"]
  RE --> P["RoutedPath\n(polyline)"]
  P --> T["PolylineTrack\n(cumulative distances)"]
  T --> E["SimulationEngine.tick(dt)\nspeed model · stops · loop"]
  E --> S["SimulationState → UI"]
  E --> F["MockFix (+ jitter, accuracy)"]
  F --> MP["MockLocationProvider.push()"]
  MP -->|MethodChannel| K["MockLocationController.push()"]
  K --> LM["LocationManager.setTestProviderLocation\n(gps + network)"]
```

1. `RouteDraftController` debounces waypoint edits (500 ms). It then asks the selected `RoutingEngine` for a path, ignoring any response that arrives after a newer request was sent.
2. `PolylineTrack` precomputes cumulative distances, so a position by distance takes a binary search plus one interpolation.
3. `SimulationEngine` advances the distance using the speed model. The algorithm is described in [SIMULATION_ALGORITHM.md](SIMULATION_ALGORITHM.md).
4. `SimulationController` publishes the state to the UI and delivers `engine.currentFix` to the OS.

## The routing engine abstraction

```dart
abstract interface class RoutingEngine {
  String get id;                                             // cache key prefix
  Future<RoutedPath> route(List<GeoPoint> waypoints, RoutingProfile profile);
}
```

Implementations: `OsrmRoutingEngine`, `GoogleDirectionsRoutingEngine` and `StraightLineRoutingEngine`. `CachingRoutingEngine` is a decorator that stores responses in Hive for 30 days. Its keys are built from the engine id, the profile and the waypoints rounded to about 1 m.

### Adding a new routing engine

1. Create `lib/data/routing/my_engine.dart` that implements `RoutingEngine`. Throw `RoutingException` with a user-friendly message on failure. Map `RoutingProfile.foot/bike/car` to the provider's modes.
2. Add a value to `RoutingEngineType` in `lib/domain/entities/app_settings.dart`.
3. Add a `case` in `routingEngineProvider` (`lib/presentation/providers.dart`). The engine is wrapped in `CachingRoutingEngine` automatically.
4. Add a `RadioListTile` (and any key field) in `SettingsScreen`.
5. Add tests that use `MockClient` from `package:http/testing.dart`, as in `test/data/route_codecs_test.dart`.

## Testing seams

Every external dependency is a provider holding an interface. `test/helpers/fakes.dart#testOverrides` swaps in in-memory storage, a straight-line router with no debounce, a recording `FakeMockLocationProvider` and a `FakeBackgroundRunner`. Widget and controller tests therefore run without platform channels, network access or disk.
