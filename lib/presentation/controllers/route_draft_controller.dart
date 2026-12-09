import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/entities/waypoint.dart';
import '../../domain/services/routing_engine.dart';
import '../providers.dart';

/// The route currently being built on the map and in the route builder.
class RouteDraft {
  /// Creates a draft.
  const RouteDraft({
    this.routeId,
    this.name = '',
    required this.vehicleId,
    this.waypoints = const [],
    this.fixedGeometry,
    this.path,
    this.isRouting = false,
    this.routingError,
    this.routingErrorDetails,
    this.routingErrorKind,
    this.routingErrorWaypoint,
    this.routingAttempts = const [],
    this.optimizeOrder = false,
    this.createdAt,
  });

  /// Id of the saved route being edited, or `null` for a new route.
  final String? routeId;

  /// Name entered by the user.
  final String name;

  /// Selected vehicle id.
  final String vehicleId;

  /// Ordered waypoints.
  final List<Waypoint> waypoints;

  /// Geometry imported from a GPX track; skips routing while set.
  final List<GeoPoint>? fixedGeometry;

  /// Latest routed path, or `null` when fewer than two waypoints exist or
  /// routing failed.
  final RoutedPath? path;

  /// Whether a routing request is in flight.
  final bool isRouting;

  /// User-facing routing error, if the last request failed: one short
  /// sentence for the map card and the route builder.
  final String? routingError;

  /// Which engines were tried and why each failed, for the route builder.
  final String? routingErrorDetails;

  /// Why the last request failed, so the UI can offer the right action.
  final RoutingFailureKind? routingErrorKind;

  /// Zero-based index of the waypoint that made routing fail, if known.
  final int? routingErrorWaypoint;

  /// Every engine attempt of the last failed request, for the debug view.
  final List<EngineAttempt> routingAttempts;

  /// Whether intermediate waypoints are reordered to minimise travel time.
  /// The first and last waypoints never move.
  final bool optimizeOrder;

  /// Creation time of the saved route being edited.
  final DateTime? createdAt;

  /// The selected [Vehicle].
  Vehicle get vehicle => Vehicles.byId(vehicleId);

  /// Sum of all waypoint pauses in seconds.
  int get totalPauseSeconds =>
      waypoints.fold(0, (sum, w) => sum + w.pauseSeconds);

  /// Snapping info for waypoint [index] of the current path, or `null`.
  WaypointSnap? snapFor(int index) => path?.snapFor(index);

  /// Number of waypoints the engine moved noticeably to reach a road.
  int get movedWaypointCount =>
      path?.snaps.where((s) => s.isNoticeable).length ?? 0;

  /// Estimated travel time for [vehicle], or `null` without a path.
  Duration? estimateFor(Vehicle vehicle) => path == null
      ? null
      : vehicle.estimateTravelTime(
          path!.distanceM,
          pauseSeconds: totalPauseSeconds,
        );

  /// Whether a simulation can start from this draft.
  bool get canSimulate => path != null && path!.points.length >= 2;

  /// Converts the draft into a [SimRoute] for saving or simulating.
  SimRoute toRoute({String? fallbackName}) => SimRoute(
    id: routeId ?? const Uuid().v4(),
    name: name.trim().isNotEmpty
        ? name.trim()
        : (fallbackName ?? 'Untitled route'),
    vehicleId: vehicleId,
    waypoints: waypoints,
    createdAt: createdAt ?? DateTime.now(),
    geometry: fixedGeometry,
  );

  /// Returns a copy with the given fields replaced.
  RouteDraft copyWith({
    String? routeId,
    String? name,
    String? vehicleId,
    List<Waypoint>? waypoints,
    List<GeoPoint>? fixedGeometry,
    bool clearFixedGeometry = false,
    RoutedPath? path,
    bool clearPath = false,
    bool? isRouting,
    String? routingError,
    String? routingErrorDetails,
    RoutingFailureKind? routingErrorKind,
    int? routingErrorWaypoint,
    List<EngineAttempt>? routingAttempts,
    bool clearRoutingError = false,
    bool? optimizeOrder,
    DateTime? createdAt,
  }) => RouteDraft(
    routeId: routeId ?? this.routeId,
    name: name ?? this.name,
    vehicleId: vehicleId ?? this.vehicleId,
    waypoints: waypoints ?? this.waypoints,
    fixedGeometry: clearFixedGeometry
        ? null
        : (fixedGeometry ?? this.fixedGeometry),
    path: clearPath ? null : (path ?? this.path),
    isRouting: isRouting ?? this.isRouting,
    routingError: clearRoutingError
        ? null
        : (routingError ?? this.routingError),
    routingErrorDetails: clearRoutingError
        ? null
        : (routingErrorDetails ?? this.routingErrorDetails),
    routingErrorKind: clearRoutingError
        ? null
        : (routingErrorKind ?? this.routingErrorKind),
    routingErrorWaypoint: clearRoutingError
        ? null
        : (routingErrorWaypoint ?? this.routingErrorWaypoint),
    routingAttempts: clearRoutingError
        ? const []
        : (routingAttempts ?? this.routingAttempts),
    optimizeOrder: optimizeOrder ?? this.optimizeOrder,
    createdAt: createdAt ?? this.createdAt,
  );
}

/// The route being edited, shared by the map and the route builder.
final routeDraftProvider = NotifierProvider<RouteDraftController, RouteDraft>(
  RouteDraftController.new,
);

/// Edits the [RouteDraft] and keeps its routed path up to date.
class RouteDraftController extends Notifier<RouteDraft> {
  final _uuid = const Uuid();
  Timer? _debounce;

  /// Increments on every routing request so late responses for an older
  /// waypoint list are ignored instead of overwriting newer results.
  int _requestId = 0;

  @override
  RouteDraft build() {
    // Re-route when the user switches routing engine in Settings.
    ref.listen(routingEngineProvider, (_, _) => _scheduleRouting());
    ref.onDispose(() => _debounce?.cancel());
    return RouteDraft(vehicleId: ref.read(settingsProvider).defaultVehicleId);
  }

  /// Appends a waypoint at [point]. [name] defaults to "Waypoint N".
  void addWaypoint(GeoPoint point, {String? name}) {
    final w = Waypoint(
      id: _uuid.v4(),
      name: name ?? 'Waypoint ${state.waypoints.length + 1}',
      lat: point.lat,
      lng: point.lng,
    );
    _setWaypoints([...state.waypoints, w], geometryChanged: true);
  }

  /// Removes the waypoint with [id].
  void removeWaypoint(String id) => _setWaypoints(
    state.waypoints.where((w) => w.id != id).toList(),
    geometryChanged: true,
  );

  /// Moves the waypoint at [oldIndex] so it ends up at [newIndex] (the
  /// final position, as passed by `ReorderableListView.onReorderItem`).
  void reorder(int oldIndex, int newIndex) {
    final list = [...state.waypoints];
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _setWaypoints(list, geometryChanged: true);
  }

  /// Renames a waypoint and/or changes its pause. Does not re-route.
  void updateWaypoint(String id, {String? name, int? pauseSeconds}) {
    _setWaypoints([
      for (final w in state.waypoints)
        if (w.id == id)
          w.copyWith(
            name: name,
            pauseSeconds: pauseSeconds == null
                ? null
                : (pauseSeconds < 0 ? 0 : pauseSeconds),
          )
        else
          w,
    ], geometryChanged: false);
  }

  /// Sets the route name.
  void setName(String name) => state = state.copyWith(name: name);

  /// Selects a vehicle. Re-routes when the routing profile changes.
  void setVehicle(String vehicleId) {
    final before = state.vehicle.routingProfile;
    state = state.copyWith(vehicleId: vehicleId);
    if (Vehicles.byId(vehicleId).routingProfile != before) _scheduleRouting();
  }

  /// Turns waypoint order optimisation on or off and re-routes. When on,
  /// the waypoint list is reordered to the order the route takes.
  void setOptimizeOrder(bool value) {
    if (value == state.optimizeOrder) return;
    state = state.copyWith(optimizeOrder: value);
    _scheduleRouting(immediate: true);
  }

  /// Replaces the draft with a saved or imported [route].
  void load(SimRoute route) {
    state = RouteDraft(
      routeId: route.id,
      name: route.name,
      vehicleId: route.vehicleId,
      waypoints: route.waypoints,
      fixedGeometry: route.geometry,
      createdAt: route.createdAt,
    );
    _scheduleRouting(immediate: true);
  }

  /// Starts a new, empty draft.
  void clear() {
    _debounce?.cancel();
    _requestId++;
    state = RouteDraft(
      vehicleId: state.vehicleId,
      optimizeOrder: state.optimizeOrder,
    );
  }

  /// Retries routing after an error.
  void retry() => _scheduleRouting(immediate: true);

  void _setWaypoints(
    List<Waypoint> waypoints, {
    required bool geometryChanged,
  }) {
    state = state.copyWith(
      waypoints: waypoints,
      // A hand-edited waypoint list no longer matches an imported track.
      clearFixedGeometry: geometryChanged,
    );
    if (geometryChanged) _scheduleRouting();
  }

  void _scheduleRouting({bool immediate = false}) {
    _debounce?.cancel();
    final id = ++_requestId;
    if (state.fixedGeometry != null && state.fixedGeometry!.length >= 2) {
      state = state.copyWith(
        path: RoutedPath.fromPoints(state.fixedGeometry!, source: 'track'),
        isRouting: false,
        clearRoutingError: true,
      );
      return;
    }
    if (state.waypoints.length < 2) {
      state = state.copyWith(
        clearPath: true,
        isRouting: false,
        clearRoutingError: true,
      );
      return;
    }
    state = state.copyWith(isRouting: true, clearRoutingError: true);
    final delay = immediate ? Duration.zero : ref.read(routingDebounceProvider);
    _debounce = Timer(delay, () => _route(id));
  }

  Future<void> _route(int id) async {
    final engine = ref.read(routingEngineProvider);
    final waypoints = state.waypoints;
    final points = waypoints.map((w) => w.point).toList();
    final profile = state.vehicle.routingProfile;
    try {
      final path = await engine.route(
        points,
        profile,
        options: RouteOptions(optimizeOrder: state.optimizeOrder),
      );
      if (!ref.mounted || id != _requestId) return;
      final order = path.waypointOrder;
      if (order == null || order.length != waypoints.length) {
        state = state.copyWith(path: path, isRouting: false);
        return;
      }
      // Apply the optimised order to the list, so the list, the markers and
      // the simulation's stops all follow the route. Snap indices are
      // renumbered to match; the path itself is already in this order.
      final newIndexOf = {for (var k = 0; k < order.length; k++) order[k]: k};
      state = state.copyWith(
        waypoints: [for (final i in order) waypoints[i]],
        path: RoutedPath(
          points: path.points,
          distanceM: path.distanceM,
          engineDurationS: path.engineDurationS,
          source: path.source,
          notices: path.notices,
          snaps: [
            for (final s in path.snaps)
              WaypointSnap(
                waypointIndex: newIndexOf[s.waypointIndex]!,
                snapped: s.snapped,
                distanceM: s.distanceM,
              ),
          ]..sort((a, b) => a.waypointIndex.compareTo(b.waypointIndex)),
        ),
        isRouting: false,
      );
    } on RoutingException catch (e) {
      if (!ref.mounted || id != _requestId) return;
      final lines = e.message.split('\n');
      state = state.copyWith(
        clearPath: true,
        isRouting: false,
        routingError: lines.first,
        routingErrorDetails: lines.length > 1 ? lines.skip(1).join('\n') : null,
        routingErrorKind: e.kind,
        routingErrorWaypoint: e.waypointIndex,
        routingAttempts: e.attempts,
      );
    } catch (e) {
      if (!ref.mounted || id != _requestId) return;
      state = state.copyWith(
        clearPath: true,
        isRouting: false,
        routingError: 'Routing failed: $e',
      );
    }
  }
}
