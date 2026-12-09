import 'dart:async';

/// Spaces out requests to a shared public server.
///
/// The public OSRM servers ask clients to keep their request rate low.
/// Snap-radius retries and order optimisation can send several requests for
/// one route, so they all go through one throttle.
class RequestThrottle {
  /// Allows at most one request per [minInterval].
  RequestThrottle(
    this.minInterval, {
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
  }) : _clock = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed;

  /// No throttling, for self-hosted servers and tests.
  static final none = RequestThrottle(Duration.zero);

  /// Shared throttle for the public FOSSGIS OSRM servers: one request per
  /// second.
  static final publicOsrm = RequestThrottle(const Duration(seconds: 1));

  /// Minimum time between two requests.
  final Duration minInterval;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;
  DateTime? _next;

  /// Completes when the next request may be sent.
  Future<void> acquire() async {
    if (minInterval == Duration.zero) return;
    final now = _clock();
    final slot = (_next == null || _next!.isBefore(now)) ? now : _next!;
    _next = slot.add(minInterval);
    final wait = slot.difference(now);
    if (wait > Duration.zero) await _sleep(wait);
  }
}
