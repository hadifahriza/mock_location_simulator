import 'dart:math' as math;

import '../entities/vehicle.dart';

/// Pure functions that decide how fast the simulated device may move.
///
/// Kept separate from the engine so each rule can be unit tested on its own.
abstract final class SpeedModel {
  /// Turns sharper than this (degrees) do not slow the vehicle down.
  static const double gentleTurnDeg = 10;

  /// At this turn angle the speed factor reaches its minimum.
  static const double sharpTurnDeg = 90;

  /// Lowest speed factor applied in sharp turns.
  static const double minTurnFactor = 0.2;

  /// Speed below which a vehicle creeps toward a stop instead of halting
  /// early, in m/s. Without a floor the braking curve `sqrt(2·a·d)` would
  /// approach zero and the vehicle would never quite arrive.
  static const double creepSpeedMps = 0.5;

  /// Maximum speed in m/s for a turn of [turnDeg] degrees ahead.
  ///
  /// The factor falls linearly from 1 at [gentleTurnDeg] to [minTurnFactor]
  /// at [sharpTurnDeg]. The result never drops below half the vehicle's
  /// minimum cruising speed, so a pedestrian does not crawl around corners.
  static double cornerSpeedLimitMps(Vehicle vehicle, double turnDeg) {
    final maxMps = vehicle.maxSpeedKmh / 3.6;
    final floorMps = vehicle.minSpeedKmh / 3.6 * 0.5;
    if (turnDeg <= gentleTurnDeg) return maxMps;
    final t = ((turnDeg - gentleTurnDeg) / (sharpTurnDeg - gentleTurnDeg))
        .clamp(0.0, 1.0);
    final factor = 1 - t * (1 - minTurnFactor);
    return math.max(floorMps, maxMps * factor);
  }

  /// Highest speed from which the vehicle can still stop within
  /// [distanceToStopM] at [decelerationMps2]: `v = sqrt(2·a·d)`.
  static double brakingLimitMps(
    double distanceToStopM,
    double decelerationMps2,
  ) {
    if (distanceToStopM <= 0) return creepSpeedMps;
    return math.max(
      creepSpeedMps,
      math.sqrt(2 * decelerationMps2 * distanceToStopM),
    );
  }

  /// Moves [currentMps] toward [limitMps] over [dtS] seconds, respecting the
  /// vehicle's acceleration and braking rates.
  static double approach(
    double currentMps,
    double limitMps,
    Vehicle vehicle,
    double dtS,
  ) {
    if (currentMps < limitMps) {
      return math.min(limitMps, currentMps + vehicle.accelerationMps2 * dtS);
    }
    return math.max(limitMps, currentMps - vehicle.decelerationMps2 * dtS);
  }

  /// A random cruising speed in m/s within the vehicle's range.
  static double randomCruiseMps(Vehicle vehicle, math.Random random) {
    final kmh =
        vehicle.minSpeedKmh +
        random.nextDouble() * (vehicle.maxSpeedKmh - vehicle.minSpeedKmh);
    return kmh / 3.6;
  }
}
