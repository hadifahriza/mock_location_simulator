import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_location_simulator/data/storage/memory_storage.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/presentation/controllers/route_draft_controller.dart';
import 'package:mock_location_simulator/presentation/providers.dart';
import 'package:mock_location_simulator/presentation/screens/route_builder_screen.dart';

import '../helpers/fakes.dart';

void main() {
  late ProviderContainer container;
  late MemoryRouteRepository routes;

  /// Pumps the screen with three waypoints ~1 km apart, already routed.
  Future<void> pumpScreen(WidgetTester tester) async {
    routes = MemoryRouteRepository();
    container = ProviderContainer(overrides: testOverrides(routes: routes));
    addTearDown(container.dispose);
    final draft = container.read(routeDraftProvider.notifier);
    draft.addWaypoint(const GeoPoint(-6.1754, 106.8272), name: 'Monas');
    draft.addWaypoint(const GeoPoint(-6.1844, 106.8272), name: 'Sarinah');
    draft.addWaypoint(const GeoPoint(-6.1934, 106.8272), name: 'Bundaran HI');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: RouteBuilderScreen()),
      ),
    );
    // Let the zero-length routing debounce fire.
    await tester.pumpAndSettle();
  }

  List<String> waypointNames() =>
      container.read(routeDraftProvider).waypoints.map((w) => w.name).toList();

  testWidgets('lists waypoints in order with a distance summary', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.text('Monas'), findsOneWidget);
    expect(find.text('Sarinah'), findsOneWidget);
    expect(find.text('Bundaran HI'), findsOneWidget);
    // 2 × ~1 km straight-line legs.
    expect(
      tester.widget<Text>(find.byKey(const Key('summaryDistance'))).data,
      '2.0 km',
    );
  });

  testWidgets('delete button removes a waypoint and re-routes', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Delete Sarinah'));
    await tester.pumpAndSettle();

    expect(find.text('Sarinah'), findsNothing);
    expect(waypointNames(), ['Monas', 'Bundaran HI']);
    expect(
      tester.widget<Text>(find.byKey(const Key('summaryDistance'))).data,
      '2.0 km',
    );
  });

  testWidgets('swipe to dismiss removes a waypoint', (tester) async {
    await pumpScreen(tester);

    await tester.drag(find.text('Monas'), const Offset(-600, 0));
    await tester.pumpAndSettle();

    expect(waypointNames(), ['Sarinah', 'Bundaran HI']);
  });

  testWidgets('drag handle reorders waypoints', (tester) async {
    await pumpScreen(tester);

    final firstHandle = find.byIcon(Icons.drag_handle).first;
    final gesture = await tester.startGesture(tester.getCenter(firstHandle));
    await tester.pump(const Duration(milliseconds: 600));
    // Drag the first row below the second one.
    await gesture.moveBy(const Offset(0, 120));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(waypointNames().first, 'Sarinah');
    expect(waypointNames(), containsAll(['Monas', 'Sarinah', 'Bundaran HI']));
  });

  testWidgets('editing a waypoint sets its name and pause in minutes', (
    tester,
  ) async {
    await pumpScreen(tester);

    await tester.tap(find.text('Sarinah'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('waypointNameField')),
      'Coffee stop',
    );
    await tester.enterText(find.byKey(const Key('pauseField')), '2');
    await tester.tap(find.text('min'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final w = container.read(routeDraftProvider).waypoints[1];
    expect(w.name, 'Coffee stop');
    expect(w.pauseSeconds, 120);
    expect(find.textContaining('Pause 2 min'), findsOneWidget);
  });

  testWidgets('saving requires a name, then stores the route', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Save route'));
    await tester.pump();
    expect(find.text('Give the route a name first.'), findsOneWidget);
    expect(routes.getAll(), isEmpty);

    await tester.enterText(find.byKey(const Key('routeNameField')), 'Commute');
    await tester.tap(find.byTooltip('Save route'));
    await tester.pumpAndSettle();

    expect(routes.getAll().single.name, 'Commute');
    expect(container.read(savedRoutesProvider).single.waypoints, hasLength(3));
  });
}
