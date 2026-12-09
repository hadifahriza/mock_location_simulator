import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/waypoint.dart';
import '../controllers/route_draft_controller.dart';
import '../format.dart';
import '../providers.dart';
import '../widgets/map_widgets.dart';
import 'vehicle_selector_sheet.dart';

/// Waypoint list with drag-and-drop reordering, per-waypoint pauses, and a
/// distance and time summary.
class RouteBuilderScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const RouteBuilderScreen({super.key});

  /// Route for [Navigator.push].
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const RouteBuilderScreen());

  @override
  ConsumerState<RouteBuilderScreen> createState() => _RouteBuilderScreenState();
}

class _RouteBuilderScreenState extends ConsumerState<RouteBuilderScreen> {
  late final TextEditingController _name;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: ref.read(routeDraftProvider).name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final draft = ref.read(routeDraftProvider);
    if (draft.waypoints.length < 2) {
      _snack('Add at least two waypoints before saving.');
      return;
    }
    if (_name.text.trim().isEmpty) {
      _snack('Give the route a name first.');
      return;
    }
    final route = draft.toRoute();
    await ref.read(savedRoutesProvider.notifier).save(route);
    // Keep editing the saved copy rather than creating duplicates.
    ref.read(routeDraftProvider.notifier).load(route);
    _snack('Saved "${route.name}"');
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(routeDraftProvider);
    final controller = ref.read(routeDraftProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Route builder'),
        actions: [
          IconButton(
            tooltip: 'Save route',
            icon: const Icon(Icons.save_outlined),
            onPressed: _save,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final p = await showDialog<(String, GeoPoint)>(
            context: context,
            builder: (_) => const _CoordinateDialog(),
          );
          if (p != null) {
            controller.addWaypoint(p.$2, name: p.$1.isEmpty ? null : p.$1);
          }
        },
        icon: const Icon(Icons.add_location_alt_outlined),
        label: const Text('Add by coordinates'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              key: const Key('routeNameField'),
              controller: _name,
              onChanged: controller.setName,
              decoration: const InputDecoration(
                labelText: 'Route name',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          ListTile(
            leading: Icon(vehicleIcon(draft.vehicleId)),
            title: Text(draft.vehicle.label),
            subtitle: Text(
              '${draft.vehicle.minSpeedKmh.round()}–${draft.vehicle.maxSpeedKmh.round()} km/h',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => VehicleSelectorSheet.show(context),
          ),
          _SummaryCard(draft: draft),
          const Divider(height: 1),
          Expanded(
            child: draft.waypoints.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'No waypoints yet. Tap the map or search a place on '
                        'the home screen, or add one by coordinates.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    key: const Key('waypointList'),
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: draft.waypoints.length,
                    onReorderItem: controller.reorder,
                    itemBuilder: (context, i) => _WaypointTile(
                      key: ValueKey(draft.waypoints[i].id),
                      index: i,
                      waypoint: draft.waypoints[i],
                      isLast: i == draft.waypoints.length - 1,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.draft});

  final RouteDraft draft;

  @override
  Widget build(BuildContext context) {
    final eta = draft.estimateFor(draft.vehicle);
    Widget stat(String label, String value, {Key? key}) => Expanded(
      child: Column(
        children: [
          Text(value, key: key, style: Theme.of(context).textTheme.titleMedium),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Row(
              children: [
                stat('Waypoints', '${draft.waypoints.length}'),
                stat(
                  'Distance',
                  draft.path == null
                      ? '—'
                      : Fmt.distance(draft.path!.distanceM),
                  key: const Key('summaryDistance'),
                ),
                stat('Est. time', eta == null ? '—' : Fmt.duration(eta)),
                stat('Pauses', Fmt.seconds(draft.totalPauseSeconds.toDouble())),
              ],
            ),
            if (draft.isRouting)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: LinearProgressIndicator(),
              ),
            if (draft.routingError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  draft.routingError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WaypointTile extends ConsumerWidget {
  const _WaypointTile({
    super.key,
    required this.index,
    required this.waypoint,
    required this.isLast,
  });

  final int index;
  final Waypoint waypoint;
  final bool isLast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(routeDraftProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('dismiss-${waypoint.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: scheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
      ),
      onDismissed: (_) => controller.removeWaypoint(waypoint.id),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: index == 0
              ? Colors.green.shade600
              : (isLast ? Colors.red.shade600 : scheme.primary),
          foregroundColor: Colors.white,
          child: Text('${index + 1}'),
        ),
        title: Text(waypoint.name),
        subtitle: Text(
          '${Fmt.coords(waypoint.lat, waypoint.lng)}'
          '${waypoint.pauseSeconds > 0 ? '\nPause ${Fmt.seconds(waypoint.pauseSeconds.toDouble())}' : ''}',
        ),
        isThreeLine: waypoint.pauseSeconds > 0,
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _WaypointEditDialog(waypoint: waypoint),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Delete ${waypoint.name}',
              icon: const Icon(Icons.close),
              onPressed: () => controller.removeWaypoint(waypoint.id),
            ),
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.drag_handle),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Edits a waypoint's name and pause.
class _WaypointEditDialog extends ConsumerStatefulWidget {
  const _WaypointEditDialog({required this.waypoint});

  final Waypoint waypoint;

  @override
  ConsumerState<_WaypointEditDialog> createState() =>
      _WaypointEditDialogState();
}

enum _PauseUnit { seconds, minutes }

class _WaypointEditDialogState extends ConsumerState<_WaypointEditDialog> {
  late final TextEditingController _name;
  late final TextEditingController _pause;
  late _PauseUnit _unit;

  @override
  void initState() {
    super.initState();
    final s = widget.waypoint.pauseSeconds;
    _unit = s >= 60 && s % 60 == 0 ? _PauseUnit.minutes : _PauseUnit.seconds;
    _name = TextEditingController(text: widget.waypoint.name);
    _pause = TextEditingController(
      text: '${_unit == _PauseUnit.minutes ? s ~/ 60 : s}',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _pause.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit waypoint'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('waypointNameField'),
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('pauseField'),
                  controller: _pause,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Pause'),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<_PauseUnit>(
                segments: const [
                  ButtonSegment(value: _PauseUnit.seconds, label: Text('sec')),
                  ButtonSegment(value: _PauseUnit.minutes, label: Text('min')),
                ],
                selected: {_unit},
                onSelectionChanged: (s) => setState(() => _unit = s.first),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final value = int.tryParse(_pause.text) ?? 0;
            ref
                .read(routeDraftProvider.notifier)
                .updateWaypoint(
                  widget.waypoint.id,
                  name: _name.text.trim().isEmpty ? null : _name.text.trim(),
                  pauseSeconds: _unit == _PauseUnit.minutes
                      ? value * 60
                      : value,
                );
            Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Asks for a name and a "lat, lng" pair.
class _CoordinateDialog extends StatefulWidget {
  const _CoordinateDialog();

  @override
  State<_CoordinateDialog> createState() => _CoordinateDialogState();
}

class _CoordinateDialogState extends State<_CoordinateDialog> {
  final _name = TextEditingController();
  final _coords = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _coords.dispose();
    super.dispose();
  }

  void _submit() {
    final parts = _coords.text
        .split(RegExp(r'[,\s]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final lat = parts.isNotEmpty ? double.tryParse(parts[0]) : null;
    final lng = parts.length > 1 ? double.tryParse(parts[1]) : null;
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      setState(
        () => _error = 'Enter "latitude, longitude", e.g. -6.1754, 106.8272',
      );
      return;
    }
    Navigator.pop(context, (_name.text.trim(), GeoPoint(lat, lng)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add waypoint'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name (optional)'),
        ),
        TextField(
          controller: _coords,
          decoration: InputDecoration(
            labelText: 'Latitude, longitude',
            errorText: _error,
          ),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
