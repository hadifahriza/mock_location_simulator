import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/simulation_state.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';
import 'package:mock_location_simulator/domain/entities/waypoint.dart';
import 'package:mock_location_simulator/domain/simulation/polyline_track.dart';
import 'package:mock_location_simulator/domain/simulation/simulation_engine.dart';
import 'package:mock_location_simulator/domain/simulation/speed_model.dart';

/// Runs [engine] in one-second ticks until it stops or [maxTicks] pass.
int runToEnd(SimulationEngine engine, {int maxTicks = 100000}) {
  var ticks = 0;
  while (engine.state.status == SimulationStatus.running && ticks < maxTicks) {
    engine.tick(1);
    ticks++;
  }
  return ticks;
}

void main() {
  const start = GeoPoint(-6.2, 106.8);
  final straightEnd = GeoMath.destination(start, 0, 1000);
  final straight = PolylineTrack([start, straightEnd]);

  SimulationEngine engineFor(
    PolylineTrack track, {
    Vehicle vehicle = Vehicles.car,
    List<StopPoint> stops = const [],
    bool loop = false,
    double playback = 1,
    NoiseOptions noise = const NoiseOptions(),
  }) => SimulationEngine(
    track: track,
    vehicle: vehicle,
    stops: stops,
    loop: loop,
    playbackSpeed: playback,
    noise: noise,
    random: math.Random(42),
  );

  group('lifecycle', () {
    test('starts idle at the start of the track', () {
      final e = engineFor(straight);
      expect(e.state.status, SimulationStatus.idle);
      expect(e.state.distanceTraveledM, 0);
      expect(e.state.totalDistanceM, closeTo(1000, 0.5));
    });

    test('ticks do nothing before start', () {
      final e = engineFor(straight)..tick(10);
      expect(e.state.distanceTraveledM, 0);
    });

    test('runs to the end and reports completion', () {
      final e = engineFor(straight)..start();
      runToEnd(e);
      expect(e.state.status, SimulationStatus.stopped);
      expect(e.state.completed, isTrue);
      expect(e.state.progressPercent, closeTo(100, 1e-6));
      expect(e.state.speedKmh, 0);
      expect(GeoMath.distanceM(e.truePosition, straightEnd), lessThan(0.01));
    });

    test('pause freezes the position and resume continues', () {
      final e = engineFor(straight)..start();
      for (var i = 0; i < 10; i++) {
        e.tick(1);
      }
      e.pause();
      final frozen = e.state.distanceTraveledM;
      for (var i = 0; i < 10; i++) {
        e.tick(1);
      }
      expect(e.state.status, SimulationStatus.paused);
      expect(e.state.distanceTraveledM, frozen);
      e.resume();
      e.tick(1);
      expect(e.state.distanceTraveledM, greaterThan(frozen));
    });

    test('stop ends the simulation without completing it', () {
      final e = engineFor(straight)..start();
      e.tick(1);
      e.stop();
      expect(e.state.status, SimulationStatus.stopped);
      expect(e.state.completed, isFalse);
    });
  });

  group('interpolation and speed', () {
    test('position always lies on the track (no jitter)', () {
      final e = engineFor(straight)..start();
      for (var i = 0; i < 30; i++) {
        e.tick(1);
        final p = GeoPoint(e.state.currentLat, e.state.currentLng);
        final expected = straight.positionAt(e.state.distanceTraveledM);
        expect(GeoMath.distanceM(p, expected), lessThan(0.01));
      }
    });

    test(
      'cruising speed stays within the vehicle range on a straight road',
      () {
        final long = PolylineTrack([
          start,
          GeoMath.destination(start, 0, 20000),
        ]);
        final e = engineFor(long, vehicle: Vehicles.walk)..start();
        // Let it accelerate, then sample well before the end-of-route braking.
        for (var i = 0; i < 30; i++) {
          e.tick(1);
        }
        for (var i = 0; i < 300; i++) {
          e.tick(1);
          expect(
            e.state.speedKmh,
            inInclusiveRange(0, Vehicles.walk.maxSpeedKmh + 1e-9),
          );
          expect(
            e.state.speedKmh,
            greaterThanOrEqualTo(Vehicles.walk.minSpeedKmh - 1e-9),
          );
        }
      },
    );

    test('heading matches the direction of travel', () {
      final east = PolylineTrack([start, GeoMath.destination(start, 90, 1000)]);
      final e = engineFor(east)..start();
      for (var i = 0; i < 5; i++) {
        e.tick(1);
      }
      expect(GeoMath.bearingDelta(e.state.heading, 90), lessThan(0.5));
    });

    test('2x playback covers twice the distance of 1x in the same time', () {
      final long = PolylineTrack([start, GeoMath.destination(start, 0, 50000)]);
      final slow = engineFor(long, vehicle: Vehicles.walk)..start();
      final fast = engineFor(long, vehicle: Vehicles.walk, playback: 2)
        ..start();
      for (var i = 0; i < 20; i++) {
        slow.tick(1);
        slow.tick(1);
        fast.tick(1);
      }
      // Same random seed and integration steps: identical simulated motion.
      expect(
        fast.state.distanceTraveledM,
        closeTo(slow.state.distanceTraveledM, 1e-6),
      );
    });

    test('slows down for a sharp turn', () {
      final corner = GeoMath.destination(start, 0, 2000);
      final l = PolylineTrack([
        start,
        corner,
        GeoMath.destination(corner, 90, 2000),
      ]);
      final e = engineFor(l)..start();
      var minSpeedNearCorner = double.infinity;
      var maxSpeedOnStraight = 0.0;
      while (e.state.distanceTraveledM < 2100) {
        e.tick(1);
        final d = e.state.distanceTraveledM;
        if (d > 500 && d < 1700) {
          maxSpeedOnStraight = math.max(maxSpeedOnStraight, e.state.speedKmh);
        }
        if (d > 1950 && d < 2050) {
          minSpeedNearCorner = math.min(minSpeedNearCorner, e.state.speedKmh);
        }
      }
      expect(minSpeedNearCorner, lessThan(maxSpeedOnStraight * 0.6));
    });
  });

  group('waypoint pauses', () {
    test('dwells at a stop for its pause duration', () {
      final e = engineFor(
        straight,
        stops: const [
          StopPoint(distanceM: 500, pauseSeconds: 30, name: 'Cafe'),
        ],
      )..start();
      while (e.state.dwellRemainingS == 0) {
        e.tick(1);
      }
      expect(e.state.distanceTraveledM, closeTo(500, 1e-6));
      expect(e.state.dwellWaypointName, 'Cafe');
      expect(e.state.speedKmh, 0);
      var waited = 0;
      while (e.state.dwellRemainingS > 0) {
        e.tick(1);
        waited++;
        if (e.state.dwellRemainingS > 0) {
          expect(e.state.distanceTraveledM, closeTo(500, 1e-6));
        }
      }
      expect(waited, 30);
      e.tick(1);
      e.tick(1);
      expect(e.state.distanceTraveledM, greaterThan(500));
    });

    test('stopsForWaypoints projects only waypoints with a pause', () {
      final mid = GeoMath.destination(start, 0, 400);
      final stops = SimulationEngine.stopsForWaypoints(straight, [
        Waypoint(id: '1', name: 'A', lat: start.lat, lng: start.lng),
        Waypoint(
          id: '2',
          name: 'B',
          lat: mid.lat,
          lng: mid.lng,
          pauseSeconds: 10,
        ),
        Waypoint(
          id: '3',
          name: 'C',
          lat: straightEnd.lat,
          lng: straightEnd.lng,
          pauseSeconds: 5,
        ),
      ]);
      expect(stops, hasLength(2));
      expect(stops[0].distanceM, closeTo(400, 1));
      expect(stops[1].distanceM, closeTo(1000, 0.5));
    });

    test('ETA includes remaining pauses', () {
      final withPause = engineFor(
        straight,
        stops: const [StopPoint(distanceM: 500, pauseSeconds: 100, name: 'X')],
      );
      final without = engineFor(straight);
      expect(
        withPause.state.etaSeconds - without.state.etaSeconds,
        closeTo(100, 1e-6),
      );
    });
  });

  group('looping', () {
    test('wraps to the start and counts laps', () {
      final e = engineFor(straight, loop: true)..start();
      var maxLaps = 0;
      for (var i = 0; i < 400; i++) {
        e.tick(1);
        maxLaps = math.max(maxLaps, e.state.loopCount);
      }
      expect(e.state.status, SimulationStatus.running);
      expect(maxLaps, greaterThanOrEqualTo(1));
    });
  });

  group('noise', () {
    test('jitter stays near the true position', () {
      final e = engineFor(
        straight,
        noise: const NoiseOptions(jitterEnabled: true, jitterMeters: 2),
      )..start();
      var maxOffset = 0.0, offsets = 0;
      for (var i = 0; i < 50; i++) {
        e.tick(1);
        final p = GeoPoint(e.state.currentLat, e.state.currentLng);
        final d = GeoMath.distanceM(p, e.truePosition);
        maxOffset = math.max(maxOffset, d);
        if (d > 0.01) offsets++;
      }
      expect(offsets, greaterThan(40));
      // 2 m sigma per axis: 20 m would be a > 7 sigma event.
      expect(maxOffset, lessThan(20));
    });

    test('accuracy noise varies the reported accuracy', () {
      final e = engineFor(
        straight,
        noise: const NoiseOptions(accuracyNoiseEnabled: true),
      )..start();
      final values = <double>{};
      for (var i = 0; i < 10; i++) {
        e.tick(1);
        values.add(e.state.accuracyM);
        expect(e.state.accuracyM, greaterThanOrEqualTo(4));
      }
      expect(values.length, greaterThan(1));
    });
  });

  test('snapshot restores progress in the paused state', () {
    final e = engineFor(straight)..start();
    for (var i = 0; i < 20; i++) {
      e.tick(1);
    }
    final snap = e.toSnapshot();
    final restored = engineFor(straight)..restoreSnapshot(snap);
    expect(restored.state.status, SimulationStatus.paused);
    expect(
      restored.state.distanceTraveledM,
      closeTo(e.state.distanceTraveledM, 1e-9),
    );
  });

  group('SpeedModel', () {
    test('no slowdown for gentle turns', () {
      expect(
        SpeedModel.cornerSpeedLimitMps(Vehicles.car, 5),
        closeTo(80 / 3.6, 1e-9),
      );
    });

    test('sharp turns slow the car a lot, never below the floor', () {
      final v = SpeedModel.cornerSpeedLimitMps(Vehicles.car, 90);
      expect(v * 3.6, closeTo(16, 1e-6));
      final walk = SpeedModel.cornerSpeedLimitMps(Vehicles.walk, 180);
      expect(walk * 3.6, closeTo(2, 1e-6));
    });

    test('braking limit follows sqrt(2ad)', () {
      expect(SpeedModel.brakingLimitMps(50, 1), closeTo(10, 1e-9));
      expect(SpeedModel.brakingLimitMps(0, 1), SpeedModel.creepSpeedMps);
    });

    test('approach respects acceleration and braking rates', () {
      expect(SpeedModel.approach(0, 10, Vehicles.car, 1), 2.0);
      expect(SpeedModel.approach(10, 0, Vehicles.car, 1), 7.0);
      expect(SpeedModel.approach(9.5, 10, Vehicles.car, 1), 10);
    });
  });
}
