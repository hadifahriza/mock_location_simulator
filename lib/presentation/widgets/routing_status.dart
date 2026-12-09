import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';
import '../controllers/route_draft_controller.dart';
import 'map_widgets.dart';

/// Routing progress, errors with a Retry button, and notes about the
/// current route (moved or merged waypoints). Shows nothing when there is
/// nothing to say.
///
/// When no route exists for the selected vehicle, it offers the other
/// vehicles as one-tap alternatives instead of switching silently.
class RoutingStatus extends ConsumerWidget {
  /// Creates the status block for [draft].
  const RoutingStatus({super.key, required this.draft});

  /// The draft whose routing state is shown.
  final RouteDraft draft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final controller = ref.read(routeDraftProvider.notifier);

    if (draft.isRouting) {
      return const Padding(
        key: Key('routingProgress'),
        padding: EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(),
            SizedBox(height: 4),
            Text('Calculating route…'),
          ],
        ),
      );
    }

    if (draft.routingError != null) {
      final alternatives = draft.routingErrorKind == RoutingFailureKind.noRoute
          ? Vehicles.all
                .where((v) => v.routingProfile != draft.vehicle.routingProfile)
                .toList()
          : const <Vehicle>[];
      return Column(
        key: const Key('routingError'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: scheme.error, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  draft.routingError!,
                  style: TextStyle(color: scheme.error),
                ),
              ),
              TextButton(
                key: const Key('routingRetry'),
                onPressed: controller.retry,
                child: const Text('Retry'),
              ),
            ],
          ),
          if (alternatives.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final v in alternatives)
                  ActionChip(
                    avatar: Icon(vehicleIcon(v.id), size: 18),
                    label: Text('Try ${v.label.toLowerCase()}'),
                    onPressed: () => controller.setVehicle(v.id),
                  ),
              ],
            ),
        ],
      );
    }

    final path = draft.path;
    if (path == null) return const SizedBox.shrink();
    final moved = draft.movedWaypointCount;
    final notes = [
      if (moved > 0)
        moved == 1
            ? '1 waypoint was moved to the nearest road or path.'
            : '$moved waypoints were moved to the nearest road or path.',
      ...path.notices,
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('routingNotices'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 16, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(child: Text(n, style: text.bodySmall)),
              ],
            ),
          ),
      ],
    );
  }
}
