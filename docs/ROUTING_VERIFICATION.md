# Routing verification against a reference map app

This is the manual check for the routing fix: compare five sample routes with a reference map app, and explain every difference over 10%.

**Status: app values measured, reference values still to fill in.** The app column was measured on 2026-12-09 through the public OSRM servers, with the same parameters the app now sends (`continue_straight=false`, snap radii 50/200/500 m). The reference columns need a person with a reference map app such as Google Maps or OsmAnd. Use the same waypoints in the same order, the same travel mode, and no traffic (or a quiet time).

| # | Route (waypoints from `examples/routes/`) | Vehicle | App distance | App engine time | Reference distance | Reference time | Difference | Notes |
|---|---|---|---|---|---|---|---|---|
| 1 | Monas → Sarinah → Bundaran HI | Car | 5.39 km | 5 min 39 s | | | | |
| 2 | Monas → Sarinah → Bundaran HI | Walking | 2.37 km | 31 min 38 s | | | | |
| 3 | Monas → Sarinah → Bundaran HI | Bicycle | 2.43 km | 14 min 40 s | | | | |
| 4 | Bundaran HI → Dukuh Atas → Karet → Senayan | Car | 9.71 km | 11 min 20 s | | | | |
| 5 | Bundaran HI → Dukuh Atas → Karet → Senayan | Bicycle | 5.69 km | 33 min 4 s | | | | |

"App engine time" is OSRM's travel time, shown in the route builder under **Routing details**. The app's own ETA uses the vehicle's average speed plus pauses, and is expected to differ.

## Known reasons for differences

- **Snapped endpoints.** Bundaran HI and the Senayan roundabout are waypoints in the middle of roundabouts, 52 m and 108 m from the nearest road. The app shows "Moved … to the nearest road". A reference app may snap to a different side of the roundabout.
- **Car route 1 is longer than the straight-line distance suggests.** Jalan M.H. Thamrin is a divided road, and the Sarinah stop is on one side of it, so the route has to reach that carriageway. Allowing U-turns at stops (this fix) helps, but the result can still differ from a reference app that ignores the side of the road.
- **Data and speed models.** OSRM uses OpenStreetMap data and fixed speed profiles. Google uses its own data and typical traffic. Differences of 10–20% in time are normal even when the geometry matches.
- **Cycling.** Google Directions has no cycling mode in Indonesia, so routes 3 and 5 can only be compared with an OpenStreetMap-based app such as OsmAnd.

## How to record a difference

For each row where distance or time differs by more than 10%, note in the Notes column which part of the route differs (screenshot or street names), and whether a snapped waypoint, a one-way street, or a turn restriction explains it. If a waypoint snapped to the wrong road, move it closer to the intended road and measure again.
