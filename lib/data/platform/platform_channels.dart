/// Channel names shared with the Kotlin side. Keep in sync with
/// `android/app/src/main/kotlin/.../Channels.kt`.
abstract final class PlatformChannels {
  /// Method channel for test-provider operations.
  static const mockLocation = 'mock_location_simulator/mock_location';

  /// Method channel that controls the foreground service.
  static const background = 'mock_location_simulator/background';

  /// Event channel streaming notification button presses.
  static const backgroundEvents = 'mock_location_simulator/background_events';
}
