/// Formatting helpers for user-facing numbers.
abstract final class Fmt {
  /// `850 m`, `5.2 km`, `120 km`.
  static String distance(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    final km = meters / 1000;
    return km < 100 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
  }

  /// `45 s`, `12 min`, `1 h 5 min`.
  static String duration(Duration d) {
    if (d.inSeconds < 60) return '${d.inSeconds} s';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }

  /// [seconds] as a [duration] string.
  static String seconds(double seconds) =>
      duration(Duration(seconds: seconds.round()));

  /// `42 km/h`.
  static String speed(double kmh) => '${kmh.round()} km/h';

  /// Eight-point compass label for a [heading] in degrees, e.g. `NE`.
  static String compass(double heading) {
    const points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return points[((heading % 360) / 45).round() % 8];
  }

  /// `-6.175400, 106.827200`.
  static String coords(double lat, double lng) =>
      '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';
}
