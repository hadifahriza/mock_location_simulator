import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../../core/geo/geo_math.dart';
import '../../domain/entities/geo_point.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/entities/waypoint.dart';

/// Thrown when an imported file cannot be read as a route.
class RouteFormatException implements Exception {
  /// Creates an exception with a user-facing [message].
  const RouteFormatException(this.message);

  /// Explanation safe to show to the user.
  final String message;

  @override
  String toString() => 'RouteFormatException: $message';
}

/// Reads and writes the app's own JSON route format.
///
/// ```json
/// { "format": "mock-location-simulator/route", "version": 1, "route": { ... } }
/// ```
abstract final class RouteJsonCodec {
  /// Identifies files written by this app.
  static const format = 'mock-location-simulator/route';

  /// Current format version.
  static const version = 1;

  /// Encodes [route] as pretty-printed JSON.
  static String encode(SimRoute route) => const JsonEncoder.withIndent('  ')
      .convert({'format': format, 'version': version, 'route': route.toJson()});

  /// Decodes a file written by [encode]. Also accepts a bare route object.
  ///
  /// The imported route gets a fresh id so importing the same file twice
  /// creates two routes instead of silently overwriting one.
  static SimRoute decode(String source, {Uuid uuid = const Uuid()}) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      throw const RouteFormatException('The file is not valid JSON.');
    }
    if (json is! Map<String, dynamic>) {
      throw const RouteFormatException('Unexpected JSON structure.');
    }
    final body = json['format'] == format
        ? json['route'] as Map<String, dynamic>?
        : json;
    if (body == null || body['waypoints'] is! List) {
      throw const RouteFormatException('No route with waypoints was found.');
    }
    final withId = {...body, 'id': uuid.v4()};
    final route = SimRoute.fromJson(withId);
    if (!route.isRunnable) {
      throw const RouteFormatException('A route needs at least two waypoints.');
    }
    return route;
  }
}

/// Reads and writes GPX 1.1 files.
abstract final class GpxCodec {
  static const _gpxNs = 'http://www.topografix.com/GPX/1/1';

  /// Namespace for app-specific extensions such as waypoint pauses.
  static const extNs = 'urn:mock-location-simulator:gpx:1';

  /// Encodes [route] as standard GPX: an `<rte>` with one `<rtept>` per
  /// waypoint, plus a `<trk>` with [geometry] when available.
  static String encode(SimRoute route, {List<GeoPoint>? geometry}) {
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'gpx',
      nest: () {
        b.attribute('version', '1.1');
        b.attribute('creator', 'Mock Location Simulator');
        b.attribute('xmlns', _gpxNs);
        b.attribute('xmlns:mls', extNs);
        b.element(
          'metadata',
          nest: () {
            b.element('name', nest: route.name);
            b.element('time', nest: route.createdAt.toUtc().toIso8601String());
            b.element(
              'extensions',
              nest: () {
                b.element('mls:vehicle', nest: route.vehicleId);
              },
            );
          },
        );
        b.element(
          'rte',
          nest: () {
            b.element('name', nest: route.name);
            for (final w in route.waypoints) {
              b.element(
                'rtept',
                nest: () {
                  b.attribute('lat', w.lat.toStringAsFixed(7));
                  b.attribute('lon', w.lng.toStringAsFixed(7));
                  b.element('name', nest: w.name);
                  if (w.pauseSeconds > 0) {
                    b.element(
                      'extensions',
                      nest: () {
                        b.element(
                          'mls:pauseSeconds',
                          nest: w.pauseSeconds.toString(),
                        );
                      },
                    );
                  }
                },
              );
            }
          },
        );
        final track = geometry ?? route.geometry;
        if (track != null && track.length >= 2) {
          b.element(
            'trk',
            nest: () {
              b.element('name', nest: route.name);
              b.element(
                'trkseg',
                nest: () {
                  for (final p in track) {
                    b.element(
                      'trkpt',
                      nest: () {
                        b.attribute('lat', p.lat.toStringAsFixed(7));
                        b.attribute('lon', p.lng.toStringAsFixed(7));
                      },
                    );
                  }
                },
              );
            },
          );
        }
      },
    );
    return b.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  /// Encodes [geometry] for Xcode's Simulated Location.
  ///
  /// Xcode plays back `<wpt>` elements and uses their `<time>` stamps to set
  /// the speed, so this resamples the path every [sampleEveryM] meters and
  /// stamps each point using the vehicle's average speed plus waypoint pauses.
  static String encodeForXcode(
    SimRoute route,
    List<GeoPoint> geometry, {
    double sampleEveryM = 10,
    DateTime? startTime,
  }) {
    final vehicle = Vehicles.byId(route.vehicleId);
    final speed = vehicle.averageSpeedMps;
    var t = (startTime ?? DateTime.utc(2025, 1, 1)).toUtc();
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'gpx',
      nest: () {
        b.attribute('version', '1.1');
        b.attribute('creator', 'Mock Location Simulator');
        b.attribute('xmlns', _gpxNs);

        void wpt(GeoPoint p, DateTime time) => b.element(
          'wpt',
          nest: () {
            b.attribute('lat', p.lat.toStringAsFixed(7));
            b.attribute('lon', p.lng.toStringAsFixed(7));
            b.element('time', nest: time.toIso8601String());
          },
        );

        final samples = _resample(geometry, sampleEveryM);
        // Pauses: emit the same point twice, the second one later in time.
        final pauses = <int, int>{};
        for (final w in route.waypoints.where((w) => w.pauseSeconds > 0)) {
          var best = 0, bestD = double.infinity;
          for (var i = 0; i < samples.length; i++) {
            final d = GeoMath.distanceM(samples[i], w.point);
            if (d < bestD) {
              bestD = d;
              best = i;
            }
          }
          pauses[best] = (pauses[best] ?? 0) + w.pauseSeconds;
        }
        for (var i = 0; i < samples.length; i++) {
          if (i > 0) {
            final d = GeoMath.distanceM(samples[i - 1], samples[i]);
            t = t.add(Duration(milliseconds: (d / speed * 1000).round()));
          }
          wpt(samples[i], t);
          final pause = pauses[i];
          if (pause != null) {
            t = t.add(Duration(seconds: pause));
            wpt(samples[i], t);
          }
        }
      },
    );
    return b.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  /// Parses a GPX file into a route.
  ///
  /// Preference order: `<rte>` points become waypoints (plus a `<trk>` as
  /// fixed geometry if present); otherwise a `<trk>` becomes fixed geometry
  /// with its ends as waypoints; otherwise `<wpt>` elements become waypoints.
  static SimRoute decode(
    String source, {
    String? fallbackName,
    Uuid uuid = const Uuid(),
  }) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(source);
    } on XmlException {
      throw const RouteFormatException('The file is not valid GPX/XML.');
    }
    final root = doc.rootElement;
    if (root.name.local != 'gpx') {
      throw const RouteFormatException('The file is not a GPX document.');
    }

    Iterable<XmlElement> all(String local) => root.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == local);
    String? childText(XmlElement e, String local) => e.childElements
        .where((c) => c.name.local == local)
        .firstOrNull
        ?.innerText
        .trim();
    GeoPoint? point(XmlElement e) {
      final lat = double.tryParse(e.getAttribute('lat') ?? '');
      final lon = double.tryParse(e.getAttribute('lon') ?? '');
      return (lat == null || lon == null) ? null : GeoPoint(lat, lon);
    }

    Waypoint toWaypoint(XmlElement e, int index) {
      final p = point(e)!;
      final pause = e.descendants
          .whereType<XmlElement>()
          .where((c) => c.name.local == 'pauseSeconds')
          .firstOrNull
          ?.innerText;
      return Waypoint(
        id: uuid.v4(),
        name: childText(e, 'name')?.isNotEmpty == true
            ? childText(e, 'name')!
            : 'Waypoint ${index + 1}',
        lat: p.lat,
        lng: p.lng,
        pauseSeconds: int.tryParse(pause?.trim() ?? '') ?? 0,
      );
    }

    final metadata = all('metadata').firstOrNull;
    final vehicleId = all('vehicle').firstOrNull?.innerText.trim();
    final name =
        (metadata == null ? null : childText(metadata, 'name')) ??
        all('rte').map((r) => childText(r, 'name')).nonNulls.firstOrNull ??
        all('trk').map((r) => childText(r, 'name')).nonNulls.firstOrNull ??
        fallbackName ??
        'Imported route';

    final rtepts = all('rtept').where((e) => point(e) != null).toList();
    final trkpts = all('trkpt').map(point).nonNulls.toList();
    final wpts = all('wpt').where((e) => point(e) != null).toList();

    List<Waypoint> waypoints;
    List<GeoPoint>? geometry;
    if (rtepts.length >= 2) {
      waypoints = [
        for (var i = 0; i < rtepts.length; i++) toWaypoint(rtepts[i], i),
      ];
      geometry = trkpts.length >= 2 ? trkpts : null;
    } else if (trkpts.length >= 2) {
      geometry = trkpts;
      waypoints = [
        Waypoint(
          id: uuid.v4(),
          name: 'Start',
          lat: trkpts.first.lat,
          lng: trkpts.first.lng,
        ),
        Waypoint(
          id: uuid.v4(),
          name: 'End',
          lat: trkpts.last.lat,
          lng: trkpts.last.lng,
        ),
      ];
    } else if (wpts.length >= 2) {
      waypoints = [
        for (var i = 0; i < wpts.length; i++) toWaypoint(wpts[i], i),
      ];
      // Long timed wpt lists (Xcode format) are really a track.
      if (wpts.length > 30) {
        geometry = wpts.map(point).nonNulls.toList();
        waypoints = [waypoints.first, waypoints.last];
      }
    } else {
      throw const RouteFormatException(
        'The GPX file needs a route, a track, or at least two waypoints.',
      );
    }

    return SimRoute(
      id: uuid.v4(),
      name: name,
      vehicleId: Vehicles.all.any((v) => v.id == vehicleId)
          ? vehicleId!
          : 'car',
      waypoints: waypoints,
      createdAt: DateTime.now(),
      geometry: geometry,
    );
  }

  /// Points every [stepM] meters along [points], always keeping both ends.
  static List<GeoPoint> _resample(List<GeoPoint> points, double stepM) {
    if (points.length < 2) return List.of(points);
    final out = <GeoPoint>[points.first];
    var carry = 0.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final seg = GeoMath.distanceM(a, b);
      var d = stepM - carry;
      while (d < seg) {
        out.add(GeoMath.interpolate(a, b, d / seg));
        d += stepM;
      }
      carry = seg - (d - stepM);
    }
    if (out.last != points.last) out.add(points.last);
    return out;
  }
}
