/// An action the user triggered outside the app UI, for example from the
/// persistent notification.
enum BackgroundAction {
  /// Pause the simulation.
  pause,

  /// Resume a paused simulation.
  resume,

  /// Stop the simulation and clean up.
  stop,
}

/// Keeps the app process alive while a simulation runs in the background.
///
/// On Android this is a foreground service with a persistent notification and
/// a partial wake lock. On other platforms it is a no-op.
abstract interface class BackgroundRunner {
  /// Starts the background service and shows the notification.
  Future<void> start({required String title, required String text});

  /// Updates the notification text and which action button is offered.
  Future<void> update({
    required String title,
    required String text,
    required bool paused,
  });

  /// Stops the service, releases the wake lock and removes the notification.
  Future<void> stop();

  /// Actions coming from the notification buttons.
  Stream<BackgroundAction> get actions;
}
