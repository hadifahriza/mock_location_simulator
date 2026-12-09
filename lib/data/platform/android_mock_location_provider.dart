import 'package:flutter/services.dart';

import '../../domain/services/mock_location_provider.dart';
import 'platform_channels.dart';

/// [MockLocationProvider] that forwards to Kotlin's `MockLocationController`
/// over a method channel.
class AndroidMockLocationProvider implements MockLocationProvider {
  /// Creates the provider. [channel] can be replaced in tests.
  AndroidMockLocationProvider({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(PlatformChannels.mockLocation);

  final MethodChannel _channel;

  @override
  Future<MockLocationReadiness> checkReadiness() async {
    final map = await _channel.invokeMapMethod<String, Object?>('getStatus');
    return MockLocationReadiness(
      supported: true,
      developerOptionsEnabled: map?['developerOptionsEnabled'] == true,
      selectedAsMockApp: map?['isMockApp'] == true,
    );
  }

  @override
  Future<void> start() => _guard(() => _channel.invokeMethod<void>('start'));

  @override
  Future<void> push(MockFix fix) =>
      _guard(() => _channel.invokeMethod<void>('setLocation', fix.toMap()));

  @override
  Future<void> stop() => _guard(() => _channel.invokeMethod<void>('stop'));

  @override
  Future<void> openDeveloperSettings() =>
      _channel.invokeMethod<void>('openDeveloperOptions');

  /// Maps Kotlin error codes to [MockLocationException] with clear text.
  Future<void> _guard(Future<void> Function() call) async {
    try {
      await call();
    } on PlatformException catch (e) {
      if (e.code == 'NOT_MOCK_APP') {
        throw const MockLocationException(
          MockLocationErrorCode.notMockApp,
          'Android blocked the mock location. Open Developer Options, tap '
          '"Select mock location app" and choose Mock Location Simulator.',
        );
      }
      throw MockLocationException(
        MockLocationErrorCode.providerError,
        e.message ?? 'The system rejected the mock location provider.',
      );
    }
  }
}

/// [MockLocationProvider] for platforms that cannot spoof location (iOS,
/// desktop). The simulation still runs inside the app, and routes can be
/// exported as GPX for Xcode.
class UnsupportedMockLocationProvider implements MockLocationProvider {
  /// Creates the provider.
  const UnsupportedMockLocationProvider();

  @override
  Future<MockLocationReadiness> checkReadiness() async =>
      const MockLocationReadiness(
        supported: false,
        developerOptionsEnabled: false,
        selectedAsMockApp: false,
      );

  @override
  Future<void> start() async {}

  @override
  Future<void> push(MockFix fix) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> openDeveloperSettings() async {}
}
