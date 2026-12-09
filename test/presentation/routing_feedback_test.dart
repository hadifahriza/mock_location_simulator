import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/data/routing/fallback_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/straight_line_routing_engine.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/routed_path.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';
import 'package:mock_location_simulator/domain/services/routing_engine.dart';
import 'package:mock_location_simulator/presentation/controllers/route_draft_controller.dart';
import 'package:mock_location_simulator/presentation/screens/route_builder_screen.dart';

import '../helpers/fakes.dart';

/// Fails with [failure] for bike routes and snaps the last waypoint 80 m
/// for everything else.
class _BikeHatingEngine implements RoutingEngine {
  _BikeHatingEngine(this.failure);

  final RoutingException failure;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    calls++;
    if (profile == RoutingProfile.bike) throw failure;
    final last = waypoints.length - 1;
    return RoutedPath(
      points: waypoints,
      distanceM: GeoMath.pathLengthM(waypoints),
      source: 'fake',
      snaps: [
        WaypointSnap(
          waypointIndex: last,
          snapped: waypoints[last],
          distanceM: 80,
        ),
      ],
    );
  }
}

void main() {
  const start = GeoPoint(-6.2, 106.8);
  final near = GeoMath.destination(start, 90, 1000);
  final far = GeoMath.destination(start, 90, 3000);
  final end = GeoMath.destination(start, 90, 4000);

  ProviderContainer containerWith(RoutingEngine engine) {
    final c = ProviderContainer(
      overrides: testOverrides(routingEngine: engine),
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test(
    'optimize order reorders the waypoint list to the route order',
    () async {
      final container = containerWith(
        FallbackRoutingEngine(engines: const [StraightLineRoutingEngine()]),
      );
      final draft = container.read(routeDraftProvider.notifier);
      draft.addWaypoint(start, name: 'Start');
      draft.addWaypoint(far, name: 'Far');
      draft.addWaypoint(near, name: 'Near');
      draft.addWaypoint(end, name: 'End');
      await settle();
      final before = container.read(routeDraftProvider).path!.distanceM;

      draft.setOptimizeOrder(true);
      await settle();

      final state = container.read(routeDraftProvider);
      expect(state.waypoints.map((w) => w.name), [
        'Start',
        'Near',
        'Far',
        'End',
      ]);
      expect(state.path!.distanceM, lessThan(before));
      expect(state.path!.waypointOrder, isNull, reason: 'already applied');
    },
  );

  test('a routing failure keeps its kind and waypoint for the UI', () async {
    final container = containerWith(
      _BikeHatingEngine(
        const RoutingException(
          'Waypoint 2 is too far.\nTried: x',
          kind: RoutingFailureKind.waypointUnreachable,
          waypointIndex: 1,
        ),
      ),
    );
    final draft = container.read(routeDraftProvider.notifier);
    draft.setVehicle(Vehicles.bicycle.id);
    draft.addWaypoint(start);
    draft.addWaypoint(end);
    await settle();

    final state = container.read(routeDraftProvider);
    expect(state.path, isNull);
    expect(state.routingError, 'Waypoint 2 is too far.');
    expect(state.routingErrorDetails, 'Tried: x');
    expect(state.routingErrorKind, RoutingFailureKind.waypointUnreachable);
    expect(state.routingErrorWaypoint, 1);
  });

  testWidgets('no route for a vehicle shows Retry and other vehicles, and '
      'never switches vehicle by itself', (tester) async {
    final engine = _BikeHatingEngine(
      const RoutingException(
        'No route found for cycling between these waypoints.',
        kind: RoutingFailureKind.noRoute,
      ),
    );
    final container = containerWith(engine);
    final draft = container.read(routeDraftProvider.notifier);
    draft.setVehicle(Vehicles.bicycle.id);
    draft.addWaypoint(start, name: 'A');
    draft.addWaypoint(end, name: 'B');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: RouteBuilderScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('No route found for cycling'), findsOneWidget);
    expect(container.read(routeDraftProvider).vehicleId, 'bicycle');
    expect(find.text('Try walking'), findsOneWidget);
    expect(find.text('Try car'), findsOneWidget);
    expect(find.text('Try bicycle'), findsNothing);

    await tester.tap(find.byKey(const Key('routingRetry')));
    await tester.pumpAndSettle();
    expect(engine.calls, 2);

    await tester.tap(find.text('Try car'));
    await tester.pumpAndSettle();
    expect(container.read(routeDraftProvider).vehicleId, 'car');
    expect(find.byKey(const Key('routingError')), findsNothing);
    // The car route snapped the last waypoint 80 m: tell the user.
    expect(
      find.textContaining('Moved 80 m to the nearest road'),
      findsOneWidget,
    );
    expect(
      find.text('1 waypoint was moved to the nearest road or path.'),
      findsOneWidget,
    );
  });
}
