import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/geo_point.dart';
import '../controllers/route_draft_controller.dart';
import '../controllers/simulation_controller.dart';
import '../format.dart';
import '../providers.dart';
import '../widgets/map_widgets.dart';
import '../widgets/place_search_field.dart';
import 'route_builder_screen.dart';
import 'saved_routes_screen.dart';
import 'settings_screen.dart';
import 'setup_guide_screen.dart';
import 'simulation_screen.dart';
import 'vehicle_selector_sheet.dart';

/// Main screen: a full-screen map where routes are built by tapping or
/// searching, with a summary card and entry points to every other screen.
class MapHomeScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const MapHomeScreen({super.key});

  @override
  ConsumerState<MapHomeScreen> createState() => _MapHomeScreenState();
}

class _MapHomeScreenState extends ConsumerState<MapHomeScreen> {
  final _map = MapController();
  GeoPoint? _userLocation;

  /// Used until the device location is known: central Jakarta, matching the
  /// sample routes in `examples/`.
  static const _fallbackCenter = LatLng(-6.1754, 106.8272);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _locateMe(animate: false);
      _offerRestore();
    });
  }

  Future<void> _locateMe({bool animate = true}) async {
    final p = await ref.read(deviceLocationProvider).current();
    if (!mounted) return;
    if (p == null) {
      if (animate) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location unavailable. Check permission in the Setup guide.',
            ),
          ),
        );
      }
      return;
    }
    setState(() => _userLocation = p);
    _map.move(toLatLng(p), animate ? _map.camera.zoom.clamp(14, 18) : 15);
  }

  Future<void> _offerRestore() async {
    final sim = ref.read(simulationControllerProvider.notifier);
    if (!sim.hasPendingRestore) return;
    final restore = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Resume simulation?'),
        content: Text(
          'The app was closed by the system while simulating '
          '"${sim.pendingRestoreName ?? 'a route'}". Resume where it stopped?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (restore == true && await sim.restorePending()) {
      if (!mounted) return;
      Navigator.of(context).push(SimulationScreen.route());
    } else {
      await sim.discardPending();
    }
  }

  Future<void> _startSimulation() async {
    final draft = ref.read(routeDraftProvider);
    if (!draft.canSimulate) return;
    await ref
        .read(simulationControllerProvider.notifier)
        .start(draft.toRoute(fallbackName: 'Quick route'), draft.path!);
    if (!mounted) return;
    Navigator.of(context).push(SimulationScreen.route());
  }

  void _fitDraft() {
    final draft = ref.read(routeDraftProvider);
    final pts =
        draft.path?.points ?? draft.waypoints.map((w) => w.point).toList();
    if (pts.length < 2) return;
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: pts.map(toLatLng).toList(),
        padding: const EdgeInsets.fromLTRB(48, 140, 48, 260),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(routeDraftProvider);
    final sim = ref.watch(simulationControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    // Fit the map when a saved route is loaded into the draft.
    ref.listen(routeDraftProvider.select((d) => d.routeId), (prev, next) {
      if (next != null && next != prev) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _fitDraft());
      }
    });

    return Scaffold(
      drawer: _HomeDrawer(),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _fallbackCenter,
              initialZoom: 13,
              onTap: (_, latLng) => ref
                  .read(routeDraftProvider.notifier)
                  .addWaypoint(toGeoPoint(latLng)),
            ),
            children: [
              osmTileLayer(),
              if (draft.path != null)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: draft.path!.points.map(toLatLng).toList(),
                      strokeWidth: 6,
                      color: scheme.primary,
                      borderStrokeWidth: 2,
                      borderColor: Colors.white,
                    ),
                  ],
                )
              else if (draft.waypoints.length >= 2)
                // Dashed preview while routing or after a routing error.
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: draft.waypoints
                          .map((w) => toLatLng(w.point))
                          .toList(),
                      strokeWidth: 3,
                      color: scheme.outline,
                      pattern: StrokePattern.dashed(segments: const [10, 8]),
                    ),
                  ],
                ),
              if (_userLocation != null)
                MarkerLayer(markers: [userLocationMarker(_userLocation!)]),
              waypointMarkers(
                context,
                draft.waypoints,
                onTap: (w) => _showWaypointActions(w.id, w.name),
              ),
              osmAttribution(),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PlaceSearchField(
                    leading: Builder(
                      builder: (c) => IconButton(
                        tooltip: 'Menu',
                        icon: const Icon(Icons.menu),
                        onPressed: () => Scaffold.of(c).openDrawer(),
                      ),
                    ),
                    near: () {
                      try {
                        return toGeoPoint(_map.camera.center);
                      } catch (_) {
                        return null;
                      }
                    },
                    onSelected: (place) {
                      ref
                          .read(routeDraftProvider.notifier)
                          .addWaypoint(place.point, name: place.name);
                      _map.move(toLatLng(place.point), 16);
                    },
                  ),
                  if (sim.sim.isActive)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ActionChip(
                        avatar: const Icon(Icons.navigation),
                        label: Text(
                          'Simulation ${sim.sim.status.name} · '
                          '${sim.sim.progressPercent.toStringAsFixed(0)}% — open',
                        ),
                        onPressed: () =>
                            Navigator.of(context)
                                .push(SimulationScreen.route()),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 210,
            child: MapControls(
              controller: _map,
              onRecenter: _locateMe,
              extra: [
                if (draft.waypoints.length >= 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FloatingActionButton.small(
                      heroTag: null,
                      tooltip: 'Fit route',
                      onPressed: _fitDraft,
                      child: const Icon(Icons.fit_screen),
                    ),
                  ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _RouteSummaryCard(onStart: _startSimulation),
          ),
        ],
      ),
    );
  }

  Future<void> _showWaypointActions(String id, String name) async {
    final remove = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(name)),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Remove waypoint'),
              onTap: () => Navigator.pop(c, true),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit in route builder'),
              onTap: () => Navigator.pop(c, false),
            ),
          ],
        ),
      ),
    );
    if (!mounted || remove == null) return;
    if (remove) {
      ref.read(routeDraftProvider.notifier).removeWaypoint(id);
    } else {
      Navigator.of(context).push(RouteBuilderScreen.route());
    }
  }
}

class _RouteSummaryCard extends ConsumerWidget {
  const _RouteSummaryCard({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(routeDraftProvider);
    final text = Theme.of(context).textTheme;
    final eta = draft.estimateFor(draft.vehicle);

    return SafeArea(
      child: Card(
        margin: const EdgeInsets.all(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      draft.waypoints.isEmpty
                          ? 'Tap the map or search to add waypoints'
                          : draft.name.isNotEmpty
                          ? draft.name
                          : '${draft.waypoints.length} waypoint${draft.waypoints.length == 1 ? '' : 's'}',
                      style: text.titleMedium,
                    ),
                  ),
                  ActionChip(
                    avatar: Icon(vehicleIcon(draft.vehicleId), size: 18),
                    label: Text(draft.vehicle.label),
                    onPressed: () => VehicleSelectorSheet.show(context),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (draft.isRouting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: LinearProgressIndicator(),
                )
              else if (draft.routingError != null)
                Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: Theme.of(context).colorScheme.error,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        draft.routingError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(routeDraftProvider.notifier).retry(),
                      child: const Text('Retry'),
                    ),
                  ],
                )
              else if (draft.path != null)
                Text(
                  '${Fmt.distance(draft.path!.distanceM)} · ~${Fmt.duration(eta!)}'
                  '${draft.totalPauseSeconds > 0 ? ' incl. ${Fmt.seconds(draft.totalPauseSeconds.toDouble())} pauses' : ''}',
                  style: text.bodyMedium,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        Navigator.of(context).push(RouteBuilderScreen.route()),
                    icon: const Icon(Icons.list),
                    label: const Text('Edit route'),
                  ),
                  const SizedBox(width: 8),
                  if (draft.waypoints.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear route',
                      onPressed: () =>
                          ref.read(routeDraftProvider.notifier).clear(),
                      icon: const Icon(Icons.delete_sweep_outlined),
                    ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: draft.canSimulate ? onStart : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeDrawer extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    void go(Route<void> route) {
      Navigator.of(context)
        ..pop()
        ..push(route);
    }

    return NavigationDrawer(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 16, 16),
          child: Text(
            'Mock Location Simulator',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        ListTile(
          leading: const Icon(Icons.bookmarks_outlined),
          title: const Text('Saved routes'),
          onTap: () => go(SavedRoutesScreen.route()),
        ),
        ListTile(
          leading: const Icon(Icons.checklist),
          title: const Text('Setup guide'),
          onTap: () => go(SetupGuideScreen.route()),
        ),
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: const Text('Settings'),
          onTap: () => go(SettingsScreen.route()),
        ),
        const Divider(),
        const Padding(
          padding: EdgeInsets.fromLTRB(28, 8, 16, 16),
          child: Text(
            'For testing and development only. Do not use mock locations to '
            'deceive other services.',
          ),
        ),
      ],
    );
  }
}
