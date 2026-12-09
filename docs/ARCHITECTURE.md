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
    Rules["Routing rules: WaypointPreprocessor,\nRouteValidator, WaypointOrderOptimizer"]
    Ifaces["Interfaces: RoutingEngine, MockLocationProvider,\nBackgroundRunner, PlaceSearchService, Repositories"]
  end
  subgraph Data["Data"]
    Routing["CachingRoutingEngine → FallbackRoutingEngine\n→ OSRM / Google / StraightLine"]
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

1. `RouteDraftController` debounces waypoint edits (500 ms). It then asks the app's `RoutingEngine` (the cached fallback chain described below) for a path, ignoring any response that arrives after a newer request was sent.
2. `PolylineTrack` precomputes cumulative distances, so a position by distance takes a binary search plus one interpolation.
3. `SimulationEngine` advances the distance using the speed model. The algorithm is described in [SIMULATION_ALGORITHM.md](SIMULATION_ALGORITHM.md).
4. `SimulationController` publishes the state to the UI and delivers `engine.currentFix` to the OS.

## The routing engine abstraction

```dart
abstract interface class RoutingEngine {
  String get id;                       // cache keys, logs, debug view
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),   // optimizeOrder
  });
}
```

All routing goes through this interface. The UI and the simulation only ever see one `RoutingEngine`, built by `routingEngineProvider`:

```
CachingRoutingEngine            Hive cache, 30-day TTL, never caches errors
  └─ FallbackRoutingEngine      validation, retries, fallback, result checks
       ├─ engine 1              selected in Settings
       ├─ engine 2              fallback
       └─ engine 3              fallback
```

`RoutedPath` is the common result for every engine: polyline, distance, the engine's duration, per-waypoint `snaps` (where the engine placed each waypoint and how far it moved), the `waypointOrder` chosen by optimisation, user-facing `notices`, and `source` (the engine id, shown only in the route builder's **Routing details** section).

Failures are a `RoutingException` with a `RoutingFailureKind`: `network`, `timeout`, `rateLimited`, `serviceUnavailable`, `invalidResponse`, `noRoute`, `waypointUnreachable`, `invalidInput` or `configuration`. The first four are temporary and are retried.

### Engine fallback chain

`buildRoutingChain` (`lib/data/routing/routing_engine_chain.dart`) orders the engines from the settings. API keys and URLs are read from settings, never hard-coded.

| Selected in Settings | Chain, in order |
|---|---|
| OSRM (default) | custom OSRM server (if a URL is set) → public OSRM (FOSSGIS) → Google Directions (if an API key is set) |
| Google Directions | Google Directions → custom OSRM (if set) → public OSRM |
| Straight lines | straight lines only |

The chain never falls back to straight lines on its own: a straight line ignores roads, so it is not a valid answer to a routing request. To add GraphHopper or another self-hosted engine, implement `RoutingEngine` and insert it into `buildRoutingChain`.

### Routing decision flow

```mermaid
flowchart TD
  A["route(waypoints, profile, options)"] --> C{"Cached and\nyounger than 30 days?"}
  C -->|yes| R["Return cached RoutedPath"]
  C -->|no| V{"Coordinates valid?\nlat −90..90, lng −180..180"}
  V -->|no| E1["invalidInput: names the waypoint"]
  V -->|yes| M["Merge consecutive waypoints < 5 m apart\n(notice added)"]
  M --> O{"optimizeOrder and\n≥ 2 stops in between?"}
  O -->|yes| T["Travel-time table (OSRM table service)\nor straight-line distances\n→ Held-Karp ≤ 10 stops, else NN + 2-opt"]
  O -->|no| N
  T --> N["Next engine in chain"]
  N --> Q["engine.route()  ·  per-attempt limit 12 s, total 30 s"]
  Q -->|temporary failure| B{"Retries left\nand time left?"}
  B -->|yes| W["Wait 0.5 s, 1 s … (or Retry-After, max 4 s)"] --> Q
  B -->|no| N
  Q -->|noRoute, unreachable,\nconfig, other errors| N
  Q -->|result| K{"RouteValidator:\nendpoints, every waypoint,\ndistance, plausible speed"}
  K -->|fails| N
  K -->|passes| S["Map snaps and order back to the\ncaller's waypoints → cache → return"]
  N -->|no engines left| X["RoutingException: best reason +\n'Tried: engine: reason; …'"]
```

Details of each step:

- **Snapping (OSRM).** Each waypoint is sent with a snap radius of 50 m. When OSRM answers `NoSegment` for one waypoint, only that waypoint's radius grows to 200 m and then 500 m. Past 500 m the failure is `waypointUnreachable` and names the waypoint. Snap distances above 20 m are shown on the waypoint ("Moved 52 m to the nearest road").
- **U-turns at stops.** OSRM requests send `continue_straight=false`, so a route can turn around at a stop instead of circling the block, as reference map apps do.
- **Profiles.** Each vehicle has one `RoutingProfile` in `Vehicles` (`walk` → foot, `bicycle` → bike, `motorcycle` and `car` → car). Each engine maps the profile in one function (`OsrmRoutingEngine.profileSegment`, `GoogleDirectionsRoutingEngine.travelMode`). No supported engine has a motorcycle profile. When a profile has no route, the app says so and offers the other vehicles as buttons; it never switches vehicle by itself.
- **Multi-stop routes.** OSRM gets the whole chain in one request. Google gets up to 27 points per request as stopovers; longer routes are split into segments that share their end points and are joined with `RoutedPath.concatenate`, which drops the duplicate junction point. Waypoint pauses are not part of routing: they are added to the time estimate and projected onto the track by the simulation.
- **Validation.** `RouteValidator` rejects a result whose polyline does not start and end within the snap distance + 30 m of the first and last waypoints, misses an intermediate waypoint, has a non-positive distance or duration, disagrees with its own geometry, or implies an average speed above 2.5 × the fastest vehicle for that profile. The last check catches servers that ignore the profile (for example a car-only self-hosted OSRM answering a walking request).
- **Public servers.** Requests to `routing.openstreetmap.de` are spaced at least 1 s apart (`RequestThrottle.publicOsrm`) and carry a `User-Agent` that identifies the app. Results are cached. The map and the README credit OpenStreetMap and OSRM/FOSSGIS.
- **Caching.** Keys combine a format version, the chain id (every engine id, including a custom URL), the profile, the options and the rounded ordered coordinates. Changing any routing setting clears the cache. Errors are never cached.
- **Logging.** Engines log each request URL (Google keys redacted) and a truncated raw response with `dart:developer` under `routing.osrm`, `routing.google` and `routing`. They show in `flutter logs` and DevTools.

### Adding a new routing engine

1. Create `lib/data/routing/my_engine.dart` that implements `RoutingEngine` (and `DurationTableSource` if it has a matrix service). Throw `RoutingException` with the right `RoutingFailureKind`: `transportFailure` and `httpStatusFailure` in `http_failures.dart` cover network, timeout, 429 and 5xx. Report snapping in `RoutedPath.snaps` if the provider returns it. Map `RoutingProfile.foot/bike/car` to the provider's modes in one function.
2. Add a value to `RoutingEngineType` in `lib/domain/entities/app_settings.dart` if users can select it.
3. Insert it into `buildRoutingChain`. It is wrapped in the fallback chain and the cache automatically.
4. Add a `RadioListTile` (and any key field) in `SettingsScreen`.
5. Add tests that use `MockClient` from `package:http/testing.dart`, as in `test/data/routing_engines_test.dart`.

## Testing seams

Every external dependency is a provider holding an interface. `test/helpers/fakes.dart#testOverrides` swaps in in-memory storage, a straight-line router with no debounce, a recording `FakeMockLocationProvider` and a `FakeBackgroundRunner`. Widget and controller tests therefore run without platform channels, network access or disk.
