# Routing root-cause report

This report lists each routing symptom and its cause. It was written before the routing fix, from a code review of `lib/data/routing/`, `lib/presentation/providers.dart` and `lib/presentation/controllers/route_draft_controller.dart`, plus live requests to the public OSRM servers on 2026-12-09.

## Evidence: requests and raw responses

The requests below use the bundled sample routes. Every request was sent with `User-Agent: MockLocationSimulator/0.1`, which is how the app sends them.

| # | Request (shortened) | Result |
|---|---|---|
| 1 | `routed-car/route/v1/driving/106.8227,-6.1754;106.823,-6.1874;106.823,-6.195?overview=false` | `Ok`, 5392 m / 339 s. Snap distances 0.9 m, 8.4 m, **52.5 m** |
| 2 | `routed-car/route/v1/driving/<Sudirman bike sample, 4 points>` | `Ok`, 9884 m / 757 s. Snap distances 52.5, 14.1, 21.6, **108.5 m** |
| 3 | Same as 2 with `continue_straight=false` | `Ok`, **9714 m / 680 s**: 10% faster |
| 4 | `routed-foot/...` and `routed-bike/...` for sample 1 | `Ok`, 2365 m / 1898 s (foot), 2432 m / 880 s (bike) |
| 5 | `router.project-osrm.org/route/v1/foot/<sample 1>` | `Ok`, **5392 m / 339 s**: the car route. The demo server ignores the profile |
| 6 | `routed-car/route/v1/driving/-6.1754,106.8227;-6.195,106.823` (lat,lng swapped) | HTTP 400 `InvalidValue`: "Invalid coordinate value." |
| 7 | `routed-car/route/v1/driving/466.8227,-6.1754;...` (lng out of range) | HTTP 400 `InvalidValue` |
| 8 | Sample 1 endpoints with `radiuses=50;50` | HTTP 400 `NoSegment`: "Could not find a matching segment for coordinate 1" |
| 9 | `routed-car/route/...&exclude=motorway` | HTTP 400 `InvalidValue`: "Exclude flag combination is not supported." |
| 10 | `routed-car/table/v1/driving/<sample 1>` and `.../trip/v1/...` | `Ok`: the table and trip services are available |

## Symptoms and causes

### 1. No polyline for some valid waypoint sets

| Cause | Where |
|---|---|
| **No retry and no fallback.** One timeout, HTTP 429, or HTTP 5xx from the single selected engine ends the request with an error. The public FOSSGIS servers are rate-limited and sometimes slow. | `OsrmRoutingEngine.route`, `routingEngineProvider` |
| **HTTP 5xx pages are not JSON.** A 502/503 HTML page is reported as "invalid response", is not treated as a temporary failure, and is never retried. | `OsrmRoutingEngine.route` |
| **Google: HTTP status and non-JSON bodies are not checked.** `jsonDecode` throws a `FormatException`, which surfaces as "Routing failed: FormatException…". | `GoogleDirectionsRoutingEngine.route` |
| **20-second timeout with no overall budget.** A slow server holds the spinner for 20 s, then fails. | Both engines |
| **Unrecognised OSRM codes** (`NoSegment`, `InvalidValue`, `TooBig`) are shown as raw server text instead of an explanation. | `OsrmRoutingEngine.route` |

### 2. A route that is a straight line or ignores roads

| Cause | Where |
|---|---|
| **Silent straight-line export.** When routing fails during an Xcode GPX export, the waypoints are joined with straight lines without telling the user. | `SavedRoutesScreen._geometry` / `_export` |
| **Unlimited snapping.** OSRM snaps each coordinate to the nearest road with no distance limit, and the response's snap distance is ignored. A waypoint 100 m or more off-road (request 2: 108.5 m) produces a route that starts or ends away from the marker. Drawn next to the markers, the gap looks like a straight segment. | `OsrmRoutingEngine` |
| **The straight-line engine can be selected in Settings** and is used without any warning on the map. This is expected behaviour, but nothing in the UI shows which engine produced the line. | `routingEngineProvider` |

### 3. The route differs from a reference map app

| Cause | Where |
|---|---|
| **U-turns forbidden at waypoints.** The OSRM car profile defaults to `continue_straight=true`, so the route cannot turn around at a stop and drives around the block instead. Request 3 shows a 10% faster route (757 s to 680 s) once U-turns are allowed. Reference apps allow a turnaround at a stop. | `OsrmRoutingEngine.buildUri` |
| **Snapping to the wrong carriageway.** Without a snap radius or snap report, a point on a divided road can snap to the opposite carriageway, and nothing tells the user. | `OsrmRoutingEngine` |
| **The time estimate uses the vehicle's average speed**, not the engine's travel time. This is by design for the simulation, but it means the displayed ETA is not the engine's ETA. It is not changed here. | `Vehicle.estimateTravelTime` |
| **Stale cache.** Cached routes live for 30 days and are keyed only by engine id, profile and coordinates. Routes cached before this fix (for example walking routes from a car-only custom server) would keep being served. | `CachingRoutingEngine` |

### 4. Fails or is wrong for some vehicles but not others

| Cause | Where |
|---|---|
| **Custom OSRM servers ignore the profile.** An `osrm-routed` instance serves one dataset, so the `foot`/`bike` path segment is ignored. Request 5 shows the demo server returning the car route (5392 m in 339 s, 57 km/h) for walking. Nothing checks plausibility, so walking and cycling silently follow car roads. | `OsrmRoutingEngine` (custom `baseUrl`) |
| **Google `bicycling` is unavailable in many countries** (for example Indonesia), so Google returns `ZERO_RESULTS`. The app then says "No route found between these waypoints", which hides that the problem is the vehicle. | `GoogleDirectionsRoutingEngine` |
| **No engine offers a motorcycle profile.** Motorcycles are routed on the car network. OSRM's `exclude` classes are not supported on the public server (request 9), so this cannot be refined there. This is documented and not changed. | `Vehicles.motorcycle` |

### 5. Multi-stop routes give an empty or broken result

| Cause | Where |
|---|---|
| **Google rejects more than 27 points** instead of splitting the request into segments. | `GoogleDirectionsRoutingEngine` |
| **Identical or near-identical consecutive waypoints** (a double tap) are sent as-is. They add zero-length legs, and with a snap radius they can fail. | `RouteDraftController._route` |
| **Coordinates are not validated.** Out-of-range or swapped coordinates (requests 6 and 7) reach the server and come back as an opaque `InvalidValue` error. Nothing says which waypoint is wrong. | `RouteDraftController._route`, route import |
| **Google `via:` waypoints** return a single leg with no per-waypoint positions, so the app cannot tell where each stop was snapped. | `GoogleDirectionsRoutingEngine` |
| **No result validation.** A response whose polyline does not reach the first or last waypoint, or whose distance or duration is implausible, is accepted. | All engines |

## Not root causes (checked)

- **Coordinate order.** OSRM requests are built as `lng,lat`, which is correct. Google requests use `lat,lng`, which is also correct.
- **Polyline decoding.** Precision 6 for OSRM and 5 for Google are both correct.
- **Pauses.** Waypoint pauses are added to the estimate and projected onto the track by `SimulationEngine.stopsForWaypoints`. They survive snapping, because projection does not need the polyline to pass exactly through the waypoint.
