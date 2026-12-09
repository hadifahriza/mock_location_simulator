/// One fake location fix delivered to the operating system.
class MockFix {
  /// Creates a fix.
  const MockFix({
    required this.lat,
    required this.lng,
    required this.bearingDeg,
    required this.speedMps,
    required this.accuracyM,
    this.altitudeM = 0,
  });

  /// Latitude in degrees.
  final double lat;

  /// Longitude in degrees.
  final double lng;

  /// Direction of travel in degrees from north.
  final double bearingDeg;

  /// Ground speed in meters per second.
  final double speedMps;

  /// Horizontal accuracy radius in meters.
  final double accuracyM;

  /// Altitude in meters above the WGS84 ellipsoid.
  final double altitudeM;

  /// Encodes the fix for the platform channel.
  Map<String, Object> toMap() => {
    'lat': lat,
    'lng': lng,
    'bearing': bearingDeg,
    'speed': speedMps,
    'accuracy': accuracyM,
    'altitude': altitudeM,
  };
}

/// Whether the device is ready to accept mock locations from this app.
class MockLocationReadiness {
  /// Creates a readiness report.
  const MockLocationReadiness({
    required this.supported,
    required this.developerOptionsEnabled,
    required this.selectedAsMockApp,
  });

  /// Whether the platform supports system-wide mock locations at all.
  /// Always `false` on iOS.
  final bool supported;

  /// Whether Android Developer Options are switched on.
  final bool developerOptionsEnabled;

  /// Whether this app is chosen in "Select mock location app".
  final bool selectedAsMockApp;

  /// True when fixes will actually reach other apps.
  bool get ready => supported && developerOptionsEnabled && selectedAsMockApp;
}

/// Delivers fake locations to the operating system.
///
/// The Android implementation talks to Kotlin over a platform channel; tests
/// use a fake. See `lib/data/platform/`.
abstract interface class MockLocationProvider {
  /// Reports whether mock locations can be delivered right now.
  Future<MockLocationReadiness> checkReadiness();

  /// Registers the test providers. Must be called before [push].
  ///
  /// Throws [MockLocationException] if the app is not the selected mock
  /// location app or the OS rejects the provider.
  Future<void> start();

  /// Publishes one [fix] on every registered test provider.
  Future<void> push(MockFix fix);

  /// Disables and removes every test provider so no fake state is left
  /// behind. Safe to call when nothing was started.
  Future<void> stop();

  /// Opens the system Developer Options screen, if the platform has one.
  Future<void> openDeveloperSettings();
}

/// Why a mock-location call failed.
enum MockLocationErrorCode {
  /// This app is not selected as the mock location app (SecurityException).
  notMockApp,

  /// The OS rejected the test provider for another reason.
  providerError,

  /// The platform does not support system-wide mock locations (iOS).
  unsupported,
}

/// A mock-location failure with a user-facing [message].
class MockLocationException implements Exception {
  /// Creates an exception.
  const MockLocationException(this.code, this.message);

  /// Machine-readable reason.
  final MockLocationErrorCode code;

  /// Explanation safe to show to the user.
  final String message;

  @override
  String toString() => 'MockLocationException(${code.name}): $message';
}
