# Changelog

All notable changes to this project are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- Routing now returns the fastest road route for the selected vehicle more reliably. See [docs/ROUTING_ROOT_CAUSES.md](docs/ROUTING_ROOT_CAUSES.md) for each symptom and its cause.
  - Engines form a fallback chain: the engine selected in Settings, then a custom OSRM server, the public OSRM servers and Google Directions, as configured. Temporary failures (network, timeout, HTTP 429, HTTP 5xx) are retried with exponential backoff, with a 12 s limit per attempt and 30 s in total.
  - Every result is validated: the polyline must reach the first and last waypoints and pass near every stop, its geometry must match its distance, and its average speed must be plausible for the vehicle. This catches custom OSRM servers that ignore the profile and return car routes for walking.
  - OSRM routes may now turn around at a stop (`continue_straight=false`) instead of circling the block: 10% faster on the bundled Sudirman sample.
  - Off-road waypoints are snapped within 50 m, then 200 m, then 500 m. The route builder shows how far each waypoint moved, and an unreachable waypoint is named and highlighted.
  - Coordinates are validated before any request, and consecutive waypoints closer than 5 m are merged with a notice.
  - Google Directions uses stopovers (with per-stop snapping), checks the HTTP status, handles non-JSON responses, and splits routes longer than 27 points into joined segments instead of failing.
  - Errors name the cause (no network, timeout, rate limit, service unavailable, no route for this vehicle, unreachable waypoint, invalid coordinates) and list every engine tried. A **Retry** button is shown in the map card and the route builder, and "no route" offers the other vehicles instead of switching silently.
  - Exporting a GPX or Xcode file no longer falls back to straight lines silently when routing fails.
  - The cache key now includes the options and a format version, so routes cached before this fix are not reused. Changing a routing setting clears the cache, and errors are never cached.

### Added

- **Optimize stop order** switch in the route builder. Intermediate stops are reordered for the shortest travel time (start and end fixed), using the OSRM travel-time table. Up to 10 stops are solved exactly; more use nearest neighbour plus 2-opt, with a notice that the order is approximate.
- **Routing details** section in the route builder: engine used, engine distance and time, per-waypoint snap distances, and every failed attempt.
- Request and raw response logging for routing (`dart:developer`, Google keys redacted).
- One-request-per-second throttle for the public OSRM servers, and OSRM/FOSSGIS routing credit in the map attribution.
- Unit tests for coordinate validation, profile mapping, fallback, retries, timeouts, result validation, snapping, Google segmenting, caching and order optimisation; widget tests for routing feedback; opt-in live routing tests (`ROUTING_INTEGRATION=1 flutter test --tags integration`).

## [0.1.0] - 2026-12-09

### Added

- Map home screen built on OpenStreetMap (`flutter_map`): tap to add waypoints, Nominatim place search, zoom/compass/recenter controls, and the user's current location.
- Route builder: drag-and-drop reordering, swipe or tap to delete, per-waypoint pauses in seconds or minutes, adding waypoints by coordinates, and a distance and time summary.
- Routing engines: OSRM (FOSSGIS servers with per-profile routing, or a custom server), Google Directions, and straight lines, behind the `RoutingEngine` interface with a 30-day Hive cache.
- Vehicle selector for walking, bicycle, motorcycle and car, with randomized speed and per-vehicle estimated times.
- Simulation engine with great-circle interpolation, cornering and braking speed model, waypoint dwell, loop mode, 0.5x/1x/2x playback, optional Gaussian jitter and accuracy noise, and smoothed heading.
- Android mock location delivery through the GPS and network test providers, with clean removal on stop and a readable `SecurityException` message.
- Android foreground service (type `location`) with a Pause/Resume/Stop notification, a partial wake lock and a cached Flutter engine, so simulations survive screen-off and the activity being destroyed.
- Snapshot persistence, so a simulation can be restored after the OS kills the process.
- Saved routes: open, edit, delete, import (GPX and JSON) and export (JSON, GPX, and timed GPX for Xcode).
- Setup guide and Settings screens.
- Sample routes in `examples/routes/`, bundled as assets.
- Unit tests for geometry, polyline track, speed model and engine; widget tests for `RouteBuilderScreen`; controller tests.
- Documentation: README, architecture, platform setup, simulation algorithm, contributing guide, code of conduct and security policy.

[Unreleased]: ../../compare/v0.1.0...HEAD
[0.1.0]: ../../releases/tag/v0.1.0
