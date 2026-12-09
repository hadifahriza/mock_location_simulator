# Changelog

All notable changes to this project are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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
