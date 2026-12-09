import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../domain/services/mock_location_provider.dart';
import '../providers.dart';

/// Step-by-step guide for permissions and the Android mock location setup.
///
/// Re-checks every step when the app returns to the foreground, so the
/// status updates right after the user comes back from system Settings.
class SetupGuideScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const SetupGuideScreen({super.key});

  /// Route for [Navigator.push].
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const SetupGuideScreen());

  @override
  ConsumerState<SetupGuideScreen> createState() => _SetupGuideScreenState();
}

class _SetupGuideScreenState extends ConsumerState<SetupGuideScreen>
    with WidgetsBindingObserver {
  PermissionStatus? _location;
  PermissionStatus? _notifications;
  MockLocationReadiness? _readiness;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final isAndroid = ref.read(isAndroidProvider);
    final location = await Permission.locationWhenInUse.status;
    final notifications = isAndroid
        ? await Permission.notification.status
        : null;
    MockLocationReadiness? readiness;
    try {
      readiness = await ref.read(mockLocationProvider).checkReadiness();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _location = location;
      _notifications = notifications;
      _readiness = readiness;
    });
  }

  Future<void> _request(Permission p) async {
    final status = await p.request();
    if (status.isPermanentlyDenied) await openAppSettings();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = ref.watch(isAndroidProvider);
    final r = _readiness;
    Future<void> openDev() =>
        ref.read(mockLocationProvider).openDeveloperSettings();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Setup guide'),
        actions: [
          IconButton(
            tooltip: 'Check again',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!isAndroid) ...[
            const _InfoCard(
              icon: Icons.phone_iphone,
              title: 'iOS: export routes as GPX',
              body:
                  'iOS does not let apps change the device location. Use this '
                  'app to build routes, then open Saved routes > Export GPX for '
                  'Xcode, add the file to an Xcode project, and pick it under '
                  'Debug > Simulate Location while running on a simulator or a '
                  'connected device. See docs/PLATFORM_SETUP.md.',
            ),
            const SizedBox(height: 12),
          ],
          _Step(
            number: 1,
            title: 'Allow location access',
            body:
                'Used to show where you are and required by Android for a '
                'location foreground service.',
            done: _location?.isGranted ?? false,
            action: TextButton(
              onPressed: () => _request(Permission.locationWhenInUse),
              child: const Text('Allow'),
            ),
          ),
          if (isAndroid) ...[
            _Step(
              number: 2,
              title: 'Allow notifications',
              body:
                  'Android 13+ needs this to show the simulation notification '
                  'with Pause and Stop buttons.',
              done: _notifications?.isGranted ?? false,
              action: TextButton(
                onPressed: () => _request(Permission.notification),
                child: const Text('Allow'),
              ),
            ),
            _Step(
              number: 3,
              title: 'Enable Developer Options',
              body:
                  'Open Settings > About phone and tap "Build number" seven '
                  'times. On some phones it is under Software information.',
              done: r?.developerOptionsEnabled ?? false,
              action: TextButton(
                onPressed: openDev,
                child: const Text('Open settings'),
              ),
            ),
            _Step(
              number: 4,
              title: 'Select this app as the mock location app',
              body:
                  'In Settings > System > Developer options, tap "Select mock '
                  'location app" and choose Mock Location Simulator.',
              done: r?.selectedAsMockApp ?? false,
              action: TextButton(
                onPressed: openDev,
                child: const Text('Open Developer Options'),
              ),
            ),
            _Step(
              number: 5,
              title: 'Optional: disable battery optimization',
              body:
                  'Some manufacturers stop background apps aggressively. If '
                  'the simulation stops with the screen off, set battery usage '
                  'for this app to "Unrestricted".',
              done: null,
              action: const TextButton(
                onPressed: openAppSettings,
                child: Text('App settings'),
              ),
            ),
            const SizedBox(height: 8),
            if (r != null)
              _InfoCard(
                icon: r.ready ? Icons.check_circle : Icons.warning_amber,
                title: r.ready ? 'Ready to simulate' : 'Not ready yet',
                body: r.ready
                    ? 'Fake locations will reach every app on this device while '
                          'a simulation runs.'
                    : 'Finish the steps above. Simulations still run inside the '
                          'app, but other apps will keep seeing the real location.',
              ),
          ],
          const SizedBox(height: 12),
          const _InfoCard(
            icon: Icons.gavel_outlined,
            title: 'Use responsibly',
            body:
                'Mock locations are for testing and development. Do not use '
                'them to deceive services or bypass location-based security.',
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.body,
    required this.done,
    required this.action,
  });

  final int number;
  final String title;
  final String body;

  /// `null` for optional steps that cannot be checked.
  final bool? done;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: done == true
                  ? Colors.green.shade600
                  : scheme.secondaryContainer,
              foregroundColor: done == true
                  ? Colors.white
                  : scheme.onSecondaryContainer,
              child: done == true
                  ? const Icon(Icons.check, size: 16)
                  : Text('$number', style: const TextStyle(fontSize: 13)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(body),
                  if (done != true)
                    Align(alignment: Alignment.centerRight, child: action),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Card.outlined(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(body),
    ),
  );
}
