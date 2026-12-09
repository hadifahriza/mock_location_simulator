import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/io/route_codecs.dart';
import '../../domain/entities/geo_point.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';
import '../controllers/route_draft_controller.dart';
import '../providers.dart';
import '../widgets/map_widgets.dart';
import 'route_builder_screen.dart';

enum _Export { json, gpx, xcode }

/// Lists saved routes with open, edit, delete, import and export actions.
class SavedRoutesScreen extends ConsumerWidget {
  /// Creates the screen.
  const SavedRoutesScreen({super.key});

  /// Route for [Navigator.push].
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const SavedRoutesScreen());

  /// Folder of bundled sample routes (declared as an asset in pubspec.yaml).
  static const samplesPrefix = 'examples/routes/';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routes = ref.watch(savedRoutesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Saved routes'),
        actions: [
          IconButton(
            tooltip: 'Import GPX or JSON',
            icon: const Icon(Icons.file_open_outlined),
            onPressed: () => _import(context, ref),
          ),
          IconButton(
            tooltip: 'Load sample routes',
            icon: const Icon(Icons.auto_awesome_outlined),
            onPressed: () => _loadSamples(context, ref),
          ),
        ],
      ),
      body: routes.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'No saved routes yet. Build one on the map and save it in '
                      'the route builder, or import a GPX/JSON file.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: () => _loadSamples(context, ref),
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Load sample routes'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              itemCount: routes.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final r = routes[i];
                return ListTile(
                  leading: CircleAvatar(child: Icon(vehicleIcon(r.vehicleId))),
                  title: Text(r.name),
                  subtitle: Text(
                    '${r.waypoints.length} waypoints · ${Vehicles.byId(r.vehicleId).label}'
                    '${r.geometry != null ? ' · recorded track' : ''}',
                  ),
                  onTap: () => _open(context, ref, r),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Route actions',
                    onSelected: (action) => switch (action) {
                      'open' => _open(context, ref, r),
                      'edit' => _edit(context, ref, r),
                      'json' => _export(context, ref, r, _Export.json),
                      'gpx' => _export(context, ref, r, _Export.gpx),
                      'xcode' => _export(context, ref, r, _Export.xcode),
                      'delete' => _delete(context, ref, r),
                      _ => null,
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'open', child: Text('Open on map')),
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'json', child: Text('Export JSON')),
                      PopupMenuItem(value: 'gpx', child: Text('Export GPX')),
                      PopupMenuItem(
                        value: 'xcode',
                        child: Text('Export GPX for Xcode'),
                      ),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                );
              },
            ),
    );
  }

  void _open(BuildContext context, WidgetRef ref, SimRoute r) {
    ref.read(routeDraftProvider.notifier).load(r);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _edit(BuildContext context, WidgetRef ref, SimRoute r) {
    ref.read(routeDraftProvider.notifier).load(r);
    Navigator.of(context).push(RouteBuilderScreen.route());
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, SimRoute r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete route?'),
        content: Text('"${r.name}" will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await ref.read(savedRoutesProvider.notifier).delete(r.id);
  }

  /// Returns the route geometry: the fixed track if present, otherwise a
  /// (usually cached) routing result. `null` when routing fails, after
  /// telling the user why, so a fallback export is never silent.
  Future<List<GeoPoint>?> _geometry(
    WidgetRef ref,
    SimRoute r,
    ScaffoldMessengerState messenger, {
    required String fallbackNote,
  }) async {
    if (r.geometry != null) return r.geometry;
    try {
      final path = await ref
          .read(routingEngineProvider)
          .route(
            r.waypoints.map((w) => w.point).toList(),
            Vehicles.byId(r.vehicleId).routingProfile,
          );
      return path.points;
    } catch (e) {
      final reason = e is RoutingException ? e.message.split('\n').first : '$e';
      messenger.showSnackBar(
        SnackBar(content: Text('Routing failed: $reason $fallbackNote')),
      );
      return null;
    }
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    SimRoute r,
    _Export format,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final String content;
      final String ext;
      switch (format) {
        case _Export.json:
          content = RouteJsonCodec.encode(r);
          ext = 'json';
        case _Export.gpx:
          content = GpxCodec.encode(
            r,
            geometry: await _geometry(
              ref,
              r,
              messenger,
              fallbackNote: 'The GPX file has waypoints but no road track.',
            ),
          );
          ext = 'gpx';
        case _Export.xcode:
          final geometry =
              await _geometry(
                ref,
                r,
                messenger,
                fallbackNote:
                    'The Xcode file joins the waypoints with straight lines.',
              ) ??
              r.waypoints.map((w) => w.point).toList();
          content = GpxCodec.encodeForXcode(r, geometry);
          ext = 'xcode.gpx';
      }
      final dir = await getTemporaryDirectory();
      final safe = r.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      final file = File('${dir.path}/$safe.$ext');
      await file.writeAsString(content);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: r.name),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      // FileType.any: many Android file managers do not map .gpx to a MIME
      // type, so filtering by extension would hide valid files.
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return;
      final f = files.first;
      final text = String.fromCharCodes(await f.readAsBytes());
      final route = _decode(f.name, text);
      await ref.read(savedRoutesProvider.notifier).save(route);
      messenger.showSnackBar(
        SnackBar(content: Text('Imported "${route.name}"')),
      );
    } on RouteFormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }

  static SimRoute _decode(String fileName, String text) {
    final lower = fileName.toLowerCase();
    final trimmed = text.trimLeft();
    if (lower.endsWith('.json') || trimmed.startsWith('{')) {
      return RouteJsonCodec.decode(text);
    }
    return GpxCodec.decode(
      text,
      fallbackName: fileName.replaceAll(
        RegExp(r'\.(gpx|xml)$', caseSensitive: false),
        '',
      ),
    );
  }

  Future<void> _loadSamples(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets =
        manifest.listAssets().where((a) => a.startsWith(samplesPrefix)).toList()
          ..sort();
    var count = 0;
    for (final a in assets) {
      try {
        final route = _decode(a, await rootBundle.loadString(a));
        await ref.read(savedRoutesProvider.notifier).save(route);
        count++;
      } catch (_) {
        // Skip a broken sample rather than aborting the rest.
      }
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text('Loaded $count sample route${count == 1 ? '' : 's'}'),
      ),
    );
  }
}
