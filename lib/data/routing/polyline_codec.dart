import '../../domain/entities/geo_point.dart';

/// Decoder for the Encoded Polyline Algorithm Format used by Google (precision
/// 5) and OSRM (`geometries=polyline6`, precision 6).
abstract final class PolylineCodec {
  /// Decodes [encoded] into points. [precision] is the number of decimal
  /// places: 5 for Google, 6 for OSRM `polyline6`.
  static List<GeoPoint> decode(String encoded, {int precision = 5}) {
    final factor = _pow10(precision);
    final points = <GeoPoint>[];
    var index = 0, lat = 0, lng = 0;
    while (index < encoded.length) {
      final dLat = _next(encoded, index);
      index = dLat.$2;
      final dLng = _next(encoded, index);
      index = dLng.$2;
      lat += dLat.$1;
      lng += dLng.$1;
      points.add(GeoPoint(lat / factor, lng / factor));
    }
    return points;
  }

  /// Encodes [points]; the inverse of [decode]. Used by tests and caches.
  static String encode(List<GeoPoint> points, {int precision = 5}) {
    final factor = _pow10(precision);
    final out = StringBuffer();
    var prevLat = 0, prevLng = 0;
    for (final p in points) {
      final lat = (p.lat * factor).round();
      final lng = (p.lng * factor).round();
      _write(out, lat - prevLat);
      _write(out, lng - prevLng);
      prevLat = lat;
      prevLng = lng;
    }
    return out.toString();
  }

  /// Reads one zig-zag varint starting at [index]; returns the value and the
  /// index after it.
  static (int, int) _next(String s, int index) {
    var result = 0, shift = 0, b = 0;
    do {
      b = s.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20 && index < s.length);
    final value = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    return (value, index);
  }

  static void _write(StringBuffer out, int value) {
    var v = value < 0 ? ~(value << 1) : (value << 1);
    while (v >= 0x20) {
      out.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out.writeCharCode(v + 63);
  }

  static double _pow10(int n) {
    var f = 1.0;
    for (var i = 0; i < n; i++) {
      f *= 10;
    }
    return f;
  }
}
