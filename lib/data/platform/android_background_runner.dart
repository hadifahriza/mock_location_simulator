import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/services/background_runner.dart';
import 'platform_channels.dart';

/// [BackgroundRunner] backed by Kotlin's `SimulationForegroundService`.
///
/// Notification button presses arrive on an event channel and are exposed as
/// [actions], so the UI and the notification drive the same controller.
class AndroidBackgroundRunner implements BackgroundRunner {
  /// Creates the runner. Channels can be replaced in tests.
  AndroidBackgroundRunner({MethodChannel? method, EventChannel? events})
    : _method = method ?? const MethodChannel(PlatformChannels.background),
      _events = events ?? const EventChannel(PlatformChannels.backgroundEvents);

  final MethodChannel _method;
  final EventChannel _events;

  @override
  Future<void> start({required String title, required String text}) => _method
      .invokeMethod<void>('startService', {'title': title, 'text': text});

  @override
  Future<void> update({
    required String title,
    required String text,
    required bool paused,
  }) => _method.invokeMethod<void>('updateNotification', {
    'title': title,
    'text': text,
    'paused': paused,
  });

  @override
  Future<void> stop() => _method.invokeMethod<void>('stopService');

  @override
  late final Stream<BackgroundAction> actions = _events
      .receiveBroadcastStream()
      .map(
        (e) => BackgroundAction.values.firstWhere(
          (a) => a.name == e,
          orElse: () => BackgroundAction.stop,
        ),
      )
      .asBroadcastStream();
}

/// No-op [BackgroundRunner] for platforms without a foreground service.
class NoopBackgroundRunner implements BackgroundRunner {
  /// Creates the runner.
  const NoopBackgroundRunner();

  @override
  Future<void> start({required String title, required String text}) async {}

  @override
  Future<void> update({
    required String title,
    required String text,
    required bool paused,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Stream<BackgroundAction> get actions => const Stream.empty();
}
