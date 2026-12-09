/// Routing profile requested from the routing engine.
enum RoutingProfile {
  /// Pedestrian paths and sidewalks.
  foot,

  /// Cycle lanes and bike-friendly roads.
  bike,

  /// Roads open to motor vehicles.
  car,
}

/// A vehicle type: determines the speed profile and the routing mode.
class Vehicle {
  /// Creates a vehicle definition.
  const Vehicle({
    required this.id,
    required this.label,
    required this.minSpeedKmh,
    required this.maxSpeedKmh,
    required this.routingProfile,
    required this.accelerationMps2,
    required this.decelerationMps2,
  });

  /// Stable identifier stored in routes, for example `car`.
  final String id;

  /// User-facing name.
  final String label;

  /// Lowest cruising speed, in km/h.
  final double minSpeedKmh;

  /// Highest cruising speed, in km/h.
  final double maxSpeedKmh;

  /// Which road network the routing engine should use.
  final RoutingProfile routingProfile;

  /// Comfortable acceleration in m/s², used when speeding up.
  final double accelerationMps2;

  /// Comfortable braking in m/s², used before turns and stops.
  final double decelerationMps2;

  /// Midpoint of the speed range, used for time estimates.
  double get averageSpeedKmh => (minSpeedKmh + maxSpeedKmh) / 2;

  /// [averageSpeedKmh] in meters per second.
  double get averageSpeedMps => averageSpeedKmh / 3.6;

  /// Estimated travel time over [distanceM] meters plus [pauseSeconds] of
  /// waypoint dwell time.
  Duration estimateTravelTime(double distanceM, {int pauseSeconds = 0}) {
    final moving = distanceM / averageSpeedMps;
    return Duration(seconds: (moving + pauseSeconds).round());
  }
}

/// The built-in vehicle catalogue.
abstract final class Vehicles {
  /// Walking: 4–6 km/h.
  static const walk = Vehicle(
    id: 'walk',
    label: 'Walking',
    minSpeedKmh: 4,
    maxSpeedKmh: 6,
    routingProfile: RoutingProfile.foot,
    accelerationMps2: 0.5,
    decelerationMps2: 0.8,
  );

  /// Bicycle: 12–20 km/h.
  static const bicycle = Vehicle(
    id: 'bicycle',
    label: 'Bicycle',
    minSpeedKmh: 12,
    maxSpeedKmh: 20,
    routingProfile: RoutingProfile.bike,
    accelerationMps2: 0.8,
    decelerationMps2: 1.5,
  );

  /// Motorcycle: 25–50 km/h, routed on the car network.
  static const motorcycle = Vehicle(
    id: 'motorcycle',
    label: 'Motorcycle',
    minSpeedKmh: 25,
    maxSpeedKmh: 50,
    routingProfile: RoutingProfile.car,
    accelerationMps2: 2.5,
    decelerationMps2: 3.0,
  );

  /// Car: 30–80 km/h.
  static const car = Vehicle(
    id: 'car',
    label: 'Car',
    minSpeedKmh: 30,
    maxSpeedKmh: 80,
    routingProfile: RoutingProfile.car,
    accelerationMps2: 2.0,
    decelerationMps2: 3.0,
  );

  /// All vehicles in display order.
  static const all = [walk, bicycle, motorcycle, car];

  /// Looks up a vehicle by [id], falling back to [car] for unknown ids so old
  /// or hand-edited route files still load.
  static Vehicle byId(String id) =>
      all.firstWhere((v) => v.id == id, orElse: () => car);
}
