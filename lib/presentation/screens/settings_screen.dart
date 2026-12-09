import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/app_settings.dart';
import '../../domain/entities/vehicle.dart';
import '../providers.dart';

/// Jitter, accuracy noise, default vehicle and speed, and routing engine.
class SettingsScreen extends ConsumerWidget {
  /// Creates the screen.
  const SettingsScreen({super.key});

  /// Route for [Navigator.push].
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const SettingsScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final header = Theme.of(context).textTheme.titleSmall
        ?.copyWith(color: Theme.of(context).colorScheme.primary);
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(title, style: header),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          section('Realism'),
          SwitchListTile(
            title: const Text('Positional jitter'),
            subtitle: const Text(
              'Adds small random GPS-like noise to each fix',
            ),
            value: s.jitterEnabled,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(jitterEnabled: v)),
          ),
          ListTile(
            enabled: s.jitterEnabled,
            title: Text(
              'Jitter amount: ${s.jitterMeters.toStringAsFixed(1)} m',
            ),
            subtitle: Slider(
              value: s.jitterMeters,
              min: 0.5,
              max: 10,
              divisions: 19,
              label: '${s.jitterMeters.toStringAsFixed(1)} m',
              onChanged: s.jitterEnabled
                  ? (v) => notifier.update((s) => s.copyWith(jitterMeters: v))
                  : null,
            ),
          ),
          SwitchListTile(
            title: const Text('Accuracy noise'),
            subtitle: const Text(
              'Varies the reported accuracy radius between fixes',
            ),
            value: s.accuracyNoiseEnabled,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(accuracyNoiseEnabled: v)),
          ),
          section('Defaults'),
          ListTile(
            title: const Text('Default vehicle'),
            trailing: DropdownButton<String>(
              value: s.defaultVehicleId,
              items: [
                for (final v in Vehicles.all)
                  DropdownMenuItem(value: v.id, child: Text(v.label)),
              ],
              onChanged: (v) => v == null
                  ? null
                  : notifier.update((s) => s.copyWith(defaultVehicleId: v)),
            ),
          ),
          ListTile(
            title: const Text('Default playback speed'),
            trailing: SegmentedButton<double>(
              segments: const [
                ButtonSegment(value: 0.5, label: Text('0.5x')),
                ButtonSegment(value: 1, label: Text('1x')),
                ButtonSegment(value: 2, label: Text('2x')),
              ],
              selected: {s.defaultPlaybackSpeed},
              onSelectionChanged: (v) => notifier.update(
                (s) => s.copyWith(defaultPlaybackSpeed: v.first),
              ),
            ),
          ),
          section('Routing'),
          RadioGroup<RoutingEngineType>(
            groupValue: s.routingEngine,
            onChanged: (v) => v == null
                ? null
                : notifier.update((s) => s.copyWith(routingEngine: v)),
            child: const Column(
              children: [
                RadioListTile(
                  value: RoutingEngineType.osrm,
                  title: Text('OSRM (free)'),
                  subtitle: Text('OpenStreetMap routing, no API key needed'),
                ),
                RadioListTile(
                  value: RoutingEngineType.google,
                  title: Text('Google Directions'),
                  subtitle: Text('Needs an API key with billing enabled'),
                ),
                RadioListTile(
                  value: RoutingEngineType.straightLine,
                  title: Text('Straight lines'),
                  subtitle: Text('Offline; ignores roads'),
                ),
              ],
            ),
          ),
          if (s.routingEngine == RoutingEngineType.osrm)
            _TextSetting(
              label: 'Custom OSRM server (optional)',
              hint: 'http://192.168.1.10:5000',
              value: s.osrmBaseUrl,
              onSaved: (v) =>
                  notifier.update((s) => s.copyWith(osrmBaseUrl: v)),
            ),
          if (s.routingEngine == RoutingEngineType.google)
            _TextSetting(
              label: 'Google Directions API key',
              value: s.googleApiKey,
              obscure: true,
              onSaved: (v) =>
                  notifier.update((s) => s.copyWith(googleApiKey: v)),
            ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Clear routing cache'),
            subtitle: const Text(
              'Routes are cached for 30 days to save API quota',
            ),
            onTap: () async {
              await ref.read(routingCacheStoreProvider).clear();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Routing cache cleared')),
                );
              }
            },
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// A text field that saves when editing completes.
class _TextSetting extends StatefulWidget {
  const _TextSetting({
    required this.label,
    required this.value,
    required this.onSaved,
    this.hint,
    this.obscure = false,
  });

  final String label;
  final String value;
  final String? hint;
  final bool obscure;
  final ValueChanged<String> onSaved;

  @override
  State<_TextSetting> createState() => _TextSettingState();
}

class _TextSettingState extends State<_TextSetting> {
  late final _controller = TextEditingController(text: widget.value);
  late bool _hidden = widget.obscure;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: TextField(
      controller: _controller,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        border: const OutlineInputBorder(),
        suffixIcon: widget.obscure
            ? IconButton(
                tooltip: _hidden ? 'Show' : 'Hide',
                icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _hidden = !_hidden),
              )
            : null,
      ),
      onSubmitted: (v) => widget.onSaved(v.trim()),
      onTapOutside: (_) {
        FocusScope.of(context).unfocus();
        if (_controller.text.trim() != widget.value) {
          widget.onSaved(_controller.text.trim());
        }
      },
    ),
  );
}
