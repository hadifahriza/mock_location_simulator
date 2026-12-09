import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/vehicle.dart';
import '../controllers/route_draft_controller.dart';
import '../format.dart';
import '../widgets/map_widgets.dart';

/// Bottom sheet for choosing a vehicle, with an estimated travel time per
/// option for the current draft route.
class VehicleSelectorSheet extends ConsumerWidget {
  /// Creates the sheet.
  const VehicleSelectorSheet({super.key});

  /// Shows the sheet as a modal bottom sheet.
  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => const VehicleSelectorSheet(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(routeDraftProvider);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Choose a vehicle',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          for (final v in Vehicles.all)
            ListTile(
              leading: Icon(iconFor(v)),
              title: Text(v.label),
              subtitle: Text(
                '${v.minSpeedKmh.round()}–${v.maxSpeedKmh.round()} km/h'
                '${v.routingProfile == RoutingProfile.car && v.id != 'car' ? ' · car roads' : ''}',
              ),
              selected: v.id == draft.vehicleId,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (draft.estimateFor(v) case final eta?)
                    Text('~${Fmt.duration(eta)}'),
                  const SizedBox(width: 8),
                  Icon(
                    v.id == draft.vehicleId
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                ],
              ),
              onTap: () {
                ref.read(routeDraftProvider.notifier).setVehicle(v.id);
                Navigator.of(context).pop();
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
