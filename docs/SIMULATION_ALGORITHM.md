# Simulation algorithm

All of the logic lives in pure Dart under `lib/core/geo/` and `lib/domain/simulation/`. The engine owns no timers. `SimulationController` calls `tick(dt)` about once per second with the real elapsed time, and tests call it in tight loops with a seeded `Random`.

## 1. Interpolating positions along the polyline

`PolylineTrack` takes the routed polyline `P₀ … Pₙ` and:

1. **Drops consecutive duplicates** (points closer than 1 cm). Zero-length segments would otherwise divide by zero during interpolation and produce undefined bearings. Routing engines often repeat the point where two legs meet.
2. **Precomputes cumulative distances** `C₀ = 0, Cᵢ = Cᵢ₋₁ + d(Pᵢ₋₁, Pᵢ)`, using the Haversine distance described below.

To find the position at distance `s` along the track:

1. Clamp `s` to `[0, Cₙ]`.
2. Binary search for the segment `i` with `Cᵢ ≤ s < Cᵢ₊₁`. This is O(log n), which matters for car routes with thousands of points.
3. Compute the fraction `f = (s − Cᵢ) / (Cᵢ₊₁ − Cᵢ)`.
4. Interpolate between `Pᵢ` and `Pᵢ₊₁` along the **great circle** (spherical linear interpolation):

```
δ  = d(A, B) / R                      angular distance
a  = sin((1−f)·δ) / sin δ
b  = sin(f·δ) / sin δ
x  = a·cosφ₁·cosλ₁ + b·cosφ₂·cosλ₂
y  = a·cosφ₁·sinλ₁ + b·cosφ₂·sinλ₂
z  = a·sinφ₁       + b·sinφ₂
φ  = atan2(z, √(x²+y²)),  λ = atan2(y, x)
```

When `δ` is tiny (under about 6 m), the engine switches to plain linear interpolation of lat/lng. The difference is then negligible, and slerp would lose precision dividing by `sin δ ≈ 0`.

**Edge cases.** A single-point track has length 0, and every query returns that point. Distances outside the track are clamped. In practice, the engine reaching or passing `Cₙ` ends the run or, when looping, wraps to the start.

## 2. Speed

Each one-second step:

1. **Cruise target.** A target speed is drawn uniformly from the vehicle's `[min, max]` range and redrawn every 8–20 s (also random). The speed changes smoothly instead of jumping each second.
2. **Corner limit.** Look ahead `L = clamp(4·v, 15 m, 80 m)` along the track and find the largest heading change `θ` relative to the current heading, sampled every 5 m. Then:

   ```
   t      = clamp((θ − 10°) / (90° − 10°), 0, 1)
   factor = 1 − t·(1 − 0.2)
   v_turn = max(0.5 · v_min, factor · v_max)
   ```

   So a 90° corner caps a car (80 km/h max) at 16 km/h, and a U-turn caps walking at 2 km/h. The look-ahead grows with speed so there is room to brake.
3. **Stop limit.** If a waypoint with a pause, or the end of a non-looping route, lies at distance `D` ahead, the speed is capped by the braking curve `v_stop = max(0.5 m/s, √(2·a_dec·D))`. The 0.5 m/s floor makes the vehicle creep onto the stop instead of approaching it forever.
4. **Acceleration.** The speed moves toward `min(target, v_turn, v_stop)` by at most `a_acc·dt` when speeding up and `a_dec·dt` when slowing down. The rates are per vehicle; for a car, 2.0 and 3.0 m/s².
5. **Advance** by `v·dt`.

**Playback speed.** Simulated time is `dt_real × playback`. It is integrated in steps of at most 1 s, so a 2x tick is exactly two 1x ticks: braking and cornering stay as fine-grained at 2x. The speed reported to the OS is `v × playback`, which matches how fast the marker actually moves.

**Wall-clock drift.** The controller measures `dt` with a `Stopwatch` instead of assuming 1 s, and clamps it to 10 s. A late timer (for example under Doze) then moves the right distance without jumping across the map.

## 3. Pauses

Waypoints with `pauseSeconds > 0` become `StopPoint`s. Each waypoint is projected onto the track with `projectForward`, which searches only **from the previous waypoint's position onward**. On a route that passes the same place twice, each pause therefore triggers on the correct pass. The first waypoint maps to distance 0 and the last to `Cₙ`.

When a step would cross the next stop, the vehicle snaps to the stop, its speed becomes 0, and `dwellRemainingS = pauseSeconds`. Any leftover part of that step (under 1 s) is dropped. While dwelling, the status stays `running`, so a dwell has no special effect on looping, the ETA or the notification.

**ETA** = `(remaining distance / average vehicle speed + remaining dwell + remaining pauses) / playback`. It uses the average speed, not the current speed, so it doesn't swing at every corner.

## 4. Jitter and accuracy noise

Noise is added only to the **published** fix. The true position on the track never drifts.

```
n_north, n_east ~ N(0, σ²)            σ = jitterMeters (default 2 m)
published = offset(true, n_north, n_east)
```

The normal samples come from the Box–Muller transform `z = √(−2 ln u₁) · cos(2π u₂)`. The offset uses a local flat-earth approximation (`Δφ = n/R`, `Δλ = e / (R cos φ)`), which is exact to well under 1 mm for these distances.

Reported accuracy: `4 m + |N(0,1)| × 1.5 m` with accuracy noise on, otherwise a constant 4 m. The network provider reports three times that value, because network fixes are naturally coarser.

## 5. Heading

The heading is the initial bearing from the track position 5 m **behind** to 5 m **ahead** of the current distance (clamped to the track ends). This smooths across dense polylines, where single segments can be under a meter long and point in noisy directions. It also turns gradually through corners instead of snapping. While stationary (dwelling, paused or finished), the last heading is kept.

## 6. Formulas

With `φ` the latitude, `λ` the longitude (in radians) and `R = 6 371 008.8 m` the mean Earth radius:

### Haversine distance

```
h = sin²(Δφ/2) + cos φ₁ · cos φ₂ · sin²(Δλ/2)
d = 2R · asin(√h)
```

The haversine formula is used instead of the spherical law of cosines because it is numerically stable for the meter-scale distances between polyline points. `h` is clamped to `[0, 1]` against rounding error.

### Initial bearing (forward azimuth)

```
y = sin Δλ · cos φ₂
x = cos φ₁ · sin φ₂ − sin φ₁ · cos φ₂ · cos Δλ
θ = atan2(y, x)                    → degrees, normalized to [0°, 360°)
```

The bearing changes along a great circle, so the bearing from B back to A is not θ + 180° in general. It is `0` for identical points.

### Destination point (used by tests and samples)

```
φ₂ = asin(sin φ₁ cos δ + cos φ₁ sin δ cos θ)
λ₂ = λ₁ + atan2(sin θ sin δ cos φ₁, cos δ − sin φ₁ sin φ₂)      δ = d/R
```

### Bearing difference

```
Δ = |θ₁ − θ₂| mod 360;   if Δ > 180: Δ = 360 − Δ
```

## Tests

`test/domain/geo_math_test.dart`, `polyline_track_test.dart` and `simulation_engine_test.dart` cover all of the above. That includes known distances (Paris–London ≈ 343.5 km, 1° of latitude ≈ 111.2 km), cardinal bearings, great-circle midpoints, corner slowdown, dwell timing, 2x equivalence, looping, jitter bounds and snapshot restore.
