import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/simulation_state.dart';
import '../../domain/entities/vehicle.dart';
import '../controllers/simulation_controller.dart';
import '../format.dart';
import '../widgets/map_widgets.dart';
import 'setup_guide_screen.dart';

/// Map with the simulated position, playback controls and a progress panel.
///
/// Leaving this screen does not stop the simulation; only the Stop button
/// (here or in the notification) does.
class SimulationScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const SimulationScreen({super.key});

  /// Route for [Navigator.push].
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const SimulationScreen());

  @override
  ConsumerState<SimulationScreen> createState() => _SimulationScreenState();
}

class _SimulationScreenState extends ConsumerState<SimulationScreen> {
  final _map = MapController();
  bool _follow = true;
  bool _mapReady = false;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(simulationControllerProvider);
    final controller = ref.read(simulationControllerProvider.notifier);
    final sim = view.sim;
    final position = GeoPoint(sim.currentLat, sim.currentLng);
    final hasPosition = view.path.isNotEmpty;

    // Keep the camera on the marker while following.
    ref.listen(simulationControllerProvider.select((v) => v.sim), (_, s) {
      if (_follow && _mapReady && view.path.isNotEmpty) {
        _map.move(LatLng(s.currentLat, s.currentLng), _map.camera.zoom);
      }
    });

    // Split the path into traveled (grey) and remaining (colored) parts.
    final traveledIndex = _indexAtDistance(view.path, sim.distanceTraveledM);
    final traveled = [
      ...view.path.take(traveledIndex + 1).map(toLatLng),
      if (hasPosition) toLatLng(position),
    ];
    final remaining = [
      if (hasPosition) toLatLng(position),
      ...view.path.skip(traveledIndex + 1).map(toLatLng),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(view.route?.name ?? 'Simulation'),
        actions: [
          IconButton(
            tooltip: _follow ? 'Stop following' : 'Follow position',
            icon: Icon(_follow ? Icons.gps_fixed : Icons.gps_not_fixed),
            onPressed: () => setState(() => _follow = !_follow),
          ),
        ],
      ),
      body: !hasPosition
          ? const Center(
              child: Text('No simulation. Build a route and press Start.'),
            )
          : Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: _map,
                        options: MapOptions(
                          initialCenter: toLatLng(position),
                          initialZoom: 16,
                          onMapReady: () => _mapReady = true,
                          onPositionChanged: (_, hasGesture) {
                            // A manual pan means the user wants to look around.
                            if (hasGesture && _follow) {
                              setState(() => _follow = false);
                            }
                          },
                        ),
                        children: [
                          osmTileLayer(),
                          PolylineLayer(
                            polylines: [
                              Polyline(
                                points: traveled,
                                strokeWidth: 6,
                                color: Colors.grey,
                              ),
                              Polyline(
                                points: remaining,
                                strokeWidth: 6,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ],
                          ),
                          if (view.route != null)
                            waypointMarkers(context, view.route!.waypoints),
                          MarkerLayer(
                            markers: [
                              simulatedPositionMarker(position, sim.heading),
                            ],
                          ),
                          osmAttribution(),
                        ],
                      ),
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: _StatusBanner(view: view),
                      ),
                    ],
                  ),
                ),
                _ProgressPanel(
                  sim: sim,
                  vehicleId: view.route?.vehicleId ?? 'car',
                ),
                _Controls(sim: sim, controller: controller),
              ],
            ),
    );
  }

  /// Index of the last path point at or before [distanceM].
  static int _indexAtDistance(List<GeoPoint> path, double distanceM) {
    // Linear scan is fine: it runs once per second on a few thousand points.
    var acc = 0.0;
    for (var i = 1; i < path.length; i++) {
      acc += _segment(path[i - 1], path[i]);
      if (acc > distanceM) return i - 1;
    }
    return path.length - 1;
  }

  static double _segment(GeoPoint a, GeoPoint b) =>
      const Distance().as(LengthUnit.Meter, toLatLng(a), toLatLng(b));
}

class _StatusBanner extends ConsumerWidget {
  const _StatusBanner({required this.view});

  final SimulationViewState view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final (IconData icon, String text, Color color) = switch (view.delivery) {
      DeliveryStatus.delivering => (
        Icons.check_circle,
        'Mock location active on this device',
        Colors.green.shade700,
      ),
      DeliveryStatus.unsupported => (
        Icons.info_outline,
        'In-app only: this platform cannot mock the device location. '
            'Export the route as GPX for Xcode.',
        scheme.secondary,
      ),
      DeliveryStatus.failed => (
        Icons.error_outline,
        view.error ?? 'Mock location failed.',
        scheme.error,
      ),
      DeliveryStatus.inactive => (
        Icons.pause_circle_outline,
        view.sim.completed
            ? 'Arrived at destination'
            : 'Not delivering locations',
        scheme.outline,
      ),
    };
    return Card(
      child: ListTile(
        dense: true,
        leading: Icon(icon, color: color),
        title: Text(text),
        trailing: view.delivery == DeliveryStatus.failed
            ? TextButton(
                onPressed: () =>
                    Navigator.of(context).push(SetupGuideScreen.route()),
                child: const Text('Fix'),
              )
            : null,
      ),
    );
  }
}

class _ProgressPanel extends StatelessWidget {
  const _ProgressPanel({required this.sim, required this.vehicleId});

  final SimulationState sim;
  final String vehicleId;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget stat(String label, String value) => Expanded(
      child: Column(
        children: [
          Text(value, style: text.titleMedium, maxLines: 1),
          Text(label, style: text.bodySmall),
        ],
      ),
    );
    return Material(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          children: [
            Row(
              children: [
                Icon(vehicleIcon(vehicleId)),
                const SizedBox(width: 8),
                Text(Vehicles.byId(vehicleId).label, style: text.titleSmall),
                const Spacer(),
                if (sim.dwellRemainingS > 0)
                  Chip(
                    avatar: const Icon(Icons.hourglass_bottom, size: 16),
                    label: Text(
                      'At ${sim.dwellWaypointName ?? 'waypoint'} · ${Fmt.seconds(sim.dwellRemainingS)}',
                    ),
                  )
                else if (sim.loop)
                  Chip(label: Text('Lap ${sim.loopCount + 1}')),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (sim.progressPercent / 100).clamp(0, 1),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                stat('Traveled', Fmt.distance(sim.distanceTraveledM)),
                stat('Remaining', Fmt.distance(sim.remainingDistanceM)),
                stat('ETA', sim.completed ? '—' : Fmt.seconds(sim.etaSeconds)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                stat('Speed', Fmt.speed(sim.speedKmh)),
                stat(
                  'Heading',
                  '${sim.heading.round()}° ${Fmt.compass(sim.heading)}',
                ),
                stat('Accuracy', '±${sim.accuracyM.toStringAsFixed(1)} m'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.sim, required this.controller});

  final SimulationState sim;
  final SimulationController controller;

  @override
  Widget build(BuildContext context) {
    final running = sim.status == SimulationStatus.running;
    final active = sim.isActive;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<double>(
                    segments: const [
                      ButtonSegment(value: 0.5, label: Text('0.5x')),
                      ButtonSegment(value: 1, label: Text('1x')),
                      ButtonSegment(value: 2, label: Text('2x')),
                    ],
                    selected: {sim.playbackSpeed},
                    emptySelectionAllowed: true,
                    onSelectionChanged: active
                        ? (s) => controller.setPlaybackSpeed(s.first)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Loop'),
                  avatar: const Icon(Icons.repeat, size: 18),
                  selected: sim.loop,
                  onSelected: controller.setLoop,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: active ? controller.stop : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: switch (sim.status) {
                      SimulationStatus.running => controller.pause,
                      SimulationStatus.paused => controller.resume,
                      _ => controller.restart,
                    },
                    icon: Icon(
                      running
                          ? Icons.pause
                          : (sim.status == SimulationStatus.paused
                                ? Icons.play_arrow
                                : Icons.replay),
                    ),
                    label: Text(
                      running
                          ? 'Pause'
                          : (sim.status == SimulationStatus.paused
                                ? 'Resume'
                                : 'Restart'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
