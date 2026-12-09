import 'package:geolocator/geolocator.dart';

import '../../domain/entities/geo_point.dart';

/// Reads the device's current position for the "my location" button.
abstract interface class DeviceLocationService {
  /// The current position, or `null` when permission is denied or location
  /// services are off. Never throws.
  Future<GeoPoint?> current();
}

/// [DeviceLocationService] backed by the `geolocator` plugin.
///
/// While a simulation runs this returns the simulated position, because the
/// test providers replace the real GPS for every app, including this one.
class GeolocatorLocationService implements DeviceLocationService {
  /// Creates the service.
  const GeolocatorLocationService();

  @override
  Future<GeoPoint?> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final last = await Geolocator.getLastKnownPosition();
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      ).catchError((Object _) => last!);
      return GeoPoint(pos.latitude, pos.longitude);
    } catch (_) {
      return null;
    }
  }
}
