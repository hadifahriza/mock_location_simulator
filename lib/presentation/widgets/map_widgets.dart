import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/entities/waypoint.dart';

/// Converts a domain point to a `latlong2` point for flutter_map.
LatLng toLatLng(GeoPoint p) => LatLng(p.lat, p.lng);

/// Converts a `latlong2` point to a domain point.
GeoPoint toGeoPoint(LatLng p) => GeoPoint(p.latitude, p.longitude);

/// OpenStreetMap raster tiles.
///
/// The public tile server is fine for development use but has a usage
/// policy; for heavier use, point [urlTemplate] at your own tile provider.
Widget osmTileLayer() => TileLayer(
  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  userAgentPackageName: 'com.example.mock_location_simulator',
  maxZoom: 19,
);

/// Required OpenStreetMap attribution, plus credit for the default routing
/// service (OSRM on the FOSSGIS servers), as their usage policy asks.
Widget osmAttribution() => SimpleAttributionLayer(
  builder: (_) =>
      const Text('© OpenStreetMap contributors · Routing: OSRM / FOSSGIS'),
);

/// Numbered waypoint markers: green start, red end, primary color between.
MarkerLayer waypointMarkers(
  BuildContext context,
  List<Waypoint> waypoints, {
  void Function(Waypoint)? onTap,
}) {
  final scheme = Theme.of(context).colorScheme;
  return MarkerLayer(
    markers: [
      for (var i = 0; i < waypoints.length; i++)
        Marker(
          point: toLatLng(waypoints[i].point),
          width: 32,
          height: 32,
          child: GestureDetector(
            onTap: onTap == null ? null : () => onTap(waypoints[i]),
            child: Container(
              decoration: BoxDecoration(
                color: i == 0
                    ? Colors.green.shade600
                    : (i == waypoints.length - 1 && waypoints.length > 1
                          ? Colors.red.shade600
                          : scheme.primary),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [
                  BoxShadow(blurRadius: 3, color: Colors.black26),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                '${i + 1}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// The blue "you are here" dot.
Marker userLocationMarker(GeoPoint p) => Marker(
  point: toLatLng(p),
  width: 22,
  height: 22,
  child: Container(
    decoration: BoxDecoration(
      color: Colors.blue,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
    ),
  ),
);

/// Direction arrow for the simulated position, rotated to [heading] degrees.
///
/// [mapRotation] is subtracted so the arrow keeps pointing the right way when
/// the user rotates the map.
Marker simulatedPositionMarker(
  GeoPoint p,
  double heading, {
  double mapRotation = 0,
  Color color = Colors.indigo,
}) => Marker(
  point: toLatLng(p),
  width: 44,
  height: 44,
  child: Transform.rotate(
    angle: (heading + mapRotation) * math.pi / 180,
    child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black38)],
      ),
      child: Icon(Icons.navigation, color: color, size: 30),
    ),
  ),
);

/// Icon for a vehicle id.
IconData vehicleIcon(String vehicleId) => switch (vehicleId) {
  'walk' => Icons.directions_walk,
  'bicycle' => Icons.directions_bike,
  'motorcycle' => Icons.two_wheeler,
  _ => Icons.directions_car,
};

/// Icon for a [Vehicle].
IconData iconFor(Vehicle v) => vehicleIcon(v.id);

/// Zoom, compass and recenter buttons stacked like Google Maps' controls.
class MapControls extends StatelessWidget {
  /// Creates the controls for [controller]. [onRecenter] is called by the
  /// "my location" button.
  const MapControls({
    super.key,
    required this.controller,
    required this.onRecenter,
    this.extra = const [],
  });

  /// Map to control.
  final MapController controller;

  /// Called when the user taps "my location".
  final VoidCallback onRecenter;

  /// Additional buttons placed above the standard ones.
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...extra,
        StreamBuilder<MapEvent>(
          stream: controller.mapEventStream,
          builder: (context, _) {
            double rotation = 0;
            try {
              rotation = controller.camera.rotation;
            } catch (_) {
              // Camera not ready before the first frame.
            }
            return _MapButton(
              tooltip: 'Reset north',
              onPressed: () => controller.rotate(0),
              child: Transform.rotate(
                angle: rotation * math.pi / 180,
                child: const Icon(Icons.explore),
              ),
            );
          },
        ),
        _MapButton(
          tooltip: 'Zoom in',
          onPressed: () => controller.move(
            controller.camera.center,
            controller.camera.zoom + 1,
          ),
          child: const Icon(Icons.add),
        ),
        _MapButton(
          tooltip: 'Zoom out',
          onPressed: () => controller.move(
            controller.camera.center,
            controller.camera.zoom - 1,
          ),
          child: const Icon(Icons.remove),
        ),
        _MapButton(
          tooltip: 'My location',
          onPressed: onRecenter,
          child: const Icon(Icons.my_location),
        ),
      ],
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: FloatingActionButton.small(
      heroTag: null,
      tooltip: tooltip,
      onPressed: onPressed,
      child: child,
    ),
  );
}
