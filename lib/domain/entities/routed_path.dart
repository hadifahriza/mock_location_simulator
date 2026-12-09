import '../../core/geo/geo_math.dart';
import 'geo_point.dart';

/// Where a routing engine placed a waypoint on its road network.
class WaypointSnap {
  /// Records that waypoint [waypointIndex] was placed at [snapped],
  /// [distanceM] meters from where the user put it.
  const WaypointSnap({
    required this.waypointIndex,
    required this.snapped,
    required this.distanceM,
  });

  /// Zero-based index into the waypoint list passed to the engine.
  final int waypointIndex;

  /// The point on the road network that the route passes through.
  final GeoPoint snapped;

  /// Distance between the waypoint and [snapped], in meters.
  final double distanceM;

  /// Snap distance above which the UI tells the user the waypoint moved.
  /// Smaller offsets are normal: a tap rarely lands exactly on a road.
  static const noticeThresholdM = 20.0;

  /// Whether the move is large enough to show to the user.
  bool get isNoticeable => distanceM > noticeThresholdM;

  /// Deserializes a snap written by [toJson].
  factory WaypointSnap.fromJson(Map<String, dynamic> json) => WaypointSnap(
    waypointIndex: (json['i'] as num).toInt(),
    snapped: GeoPoint.fromPair(json['p'] as List<dynamic>),
    distanceM: (json['d'] as num).toDouble(),
  );

  /// Serializes this snap to a compact JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'i': waypointIndex,
    'p': snapped.toPair(),
    'd': distanceM,
  };
}

/// The road-following geometry returned by a routing engine. This is the
/// common route result shared by every engine.
class RoutedPath {
  /// Creates a routed path from its [points].
  const RoutedPath({
    required this.points,
    required this.distanceM,
    this.engineDurationS,
    this.source = 'unknown',
    this.snaps = const [],
    this.waypointOrder,
    this.notices = const [],
  });

  /// Builds a path directly from [points], computing its length.
  factory RoutedPath.fromPoints(
    List<GeoPoint> points, {
    String source = 'fixed',
  }) => RoutedPath(
    points: points,
    distanceM: GeoMath.pathLengthM(points),
    source: source,
  );

  /// Ordered polyline points from the first to the last waypoint.
  final List<GeoPoint> points;

  /// Total length in meters.
  final double distanceM;

  /// Travel time reported by the engine, if any. The app uses its own vehicle
  /// speed model for estimates; this is kept for validation and debugging.
  final double? engineDurationS;

  /// Which engine produced the path, for example `osrm` or `cache:osrm`.
  /// Shown only in the debug view.
  final String source;

  /// Where each waypoint was placed on the road network. Indices refer to
  /// the waypoint list the caller passed in. Empty when the engine does not
  /// report snapping (straight lines, fixed tracks).
  final List<WaypointSnap> snaps;

  /// The visiting order chosen by order optimisation, as indices into the
  /// caller's waypoint list. `null` when the caller's order was kept.
  final List<int>? waypointOrder;

  /// User-facing notes about the result, for example merged duplicate
  /// waypoints or an approximate optimisation.
  final List<String> notices;

  /// Snap info for waypoint [index], or `null`.
  WaypointSnap? snapFor(int index) {
    for (final s in snaps) {
      if (s.waypointIndex == index) return s;
    }
    return null;
  }

  /// Deserializes a path written by [toJson].
  factory RoutedPath.fromJson(Map<String, dynamic> json) => RoutedPath(
    points: (json['points'] as List<dynamic>)
        .map((p) => GeoPoint.fromPair(p as List<dynamic>))
        .toList(),
    distanceM: (json['distanceM'] as num).toDouble(),
    engineDurationS: (json['engineDurationS'] as num?)?.toDouble(),
    source: json['source'] as String? ?? 'unknown',
    snaps: (json['snaps'] as List<dynamic>? ?? const [])
        .map((s) => WaypointSnap.fromJson(Map<String, dynamic>.from(s as Map)))
        .toList(),
    waypointOrder: (json['waypointOrder'] as List<dynamic>?)
        ?.map((i) => (i as num).toInt())
        .toList(),
    notices: (json['notices'] as List<dynamic>? ?? const [])
        .map((n) => n as String)
        .toList(),
  );

  /// Serializes this path to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'points': points.map((p) => p.toPair()).toList(),
    'distanceM': distanceM,
    if (engineDurationS != null) 'engineDurationS': engineDurationS,
    'source': source,
    if (snaps.isNotEmpty) 'snaps': snaps.map((s) => s.toJson()).toList(),
    if (waypointOrder != null) 'waypointOrder': waypointOrder,
    if (notices.isNotEmpty) 'notices': notices,
  };

  /// Returns a copy with the given fields replaced.
  RoutedPath copyWith({
    String? source,
    List<WaypointSnap>? snaps,
    List<int>? waypointOrder,
    List<String>? notices,
  }) => RoutedPath(
    points: points,
    distanceM: distanceM,
    engineDurationS: engineDurationS,
    source: source ?? this.source,
    snaps: snaps ?? this.snaps,
    waypointOrder: waypointOrder ?? this.waypointOrder,
    notices: notices ?? this.notices,
  );

  /// Returns a copy tagged with a different [source].
  RoutedPath withSource(String source) => copyWith(source: source);

  /// Joins paths computed segment by segment into one path.
  ///
  /// Each segment must start where the previous one ended. The duplicate
  /// junction point is dropped. Snaps are expected to use indices into the
  /// full waypoint list already.
  static RoutedPath concatenate(List<RoutedPath> segments, {String? source}) {
    if (segments.isEmpty) {
      throw ArgumentError.value(segments, 'segments', 'must not be empty');
    }
    final points = <GeoPoint>[];
    var distance = 0.0;
    double? duration = 0;
    final snaps = <int, WaypointSnap>{};
    for (final s in segments) {
      for (final p in s.points) {
        if (points.isEmpty || GeoMath.distanceM(points.last, p) > 0.01) {
          points.add(p);
        }
      }
      distance += s.distanceM;
      duration = (duration == null || s.engineDurationS == null)
          ? null
          : duration + s.engineDurationS!;
      for (final snap in s.snaps) {
        snaps.putIfAbsent(snap.waypointIndex, () => snap);
      }
    }
    return RoutedPath(
      points: points,
      distanceM: distance,
      engineDurationS: duration,
      source: source ?? segments.first.source,
      snaps: snaps.values.toList()
        ..sort((a, b) => a.waypointIndex.compareTo(b.waypointIndex)),
    );
  }
}
