import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:agri_app/models/satellite_monitoring_model.dart';
import 'package:agri_app/services/satellite_scouting_planner.dart';

void main() {
  final field = HlsField(
    id: 'field-1',
    name: 'الحقل الشمالي',
    crop: 'قمح',
    plantingDate: DateTime(2026, 11, 1),
    polygon: const [
      HlsCoordinate(latitude: 30, longitude: 31),
      HlsCoordinate(latitude: 30, longitude: 31.01),
      HlsCoordinate(latitude: 30.01, longitude: 31.01),
      HlsCoordinate(latitude: 30.01, longitude: 31),
    ],
  );

  HlsObservation observation(List<HlsSamplePoint> samples) => HlsObservation(
        id: 'obs-1',
        date: DateTime(2026, 12, 1),
        metrics: const {'NDVI': 0.72},
        bands: const {},
        samples: samples,
        validSampleCount: samples.length,
        totalSampleCount: samples.length,
        sources: const ['HLS'],
        quality: const {},
        alerts: const [],
      );

  HlsSamplePoint sample(String id, double latitude, double longitude, double ndvi) =>
      HlsSamplePoint(
        id: id,
        latitude: latitude,
        longitude: longitude,
        indices: {'NDVI': ndvi},
      );

  group('SatelliteScoutingPlanner', () {
    test('selects low relative NDVI samples inside the field and orders them', () {
      final samples = [
        sample('a', 30.002, 31.002, 0.80),
        sample('b', 30.003, 31.003, 0.82),
        sample('c', 30.004, 31.004, 0.81),
        sample('d', 30.005, 31.005, 0.80),
        sample('e', 30.006, 31.006, 0.32),
        sample('f', 30.007, 31.007, 0.41),
        sample('g', 30.008, 31.008, 0.78),
        sample('outside', 30.5, 31.5, -0.5),
      ];

      final route = SatelliteScoutingPlanner.build(
        field: field,
        observation: observation(samples),
      );

      expect(route, isNotNull);
      expect(route!.metric, 'NDVI');
      expect(route.fieldMedian, closeTo(0.79, 0.02));
      expect(route.checkpoints.map((point) => point.sampleId), ['e', 'f']);
      expect(route.checkpoints.every((point) => point.sampleId != 'outside'), isTrue);
    });

    test('falls back to 10m NDVI when standard NDVI is unavailable', () {
      final samples = [
        for (var index = 0; index < 5; index++)
          HlsSamplePoint(
            id: 's$index',
            latitude: 30.002 + index * 0.001,
            longitude: 31.002 + index * 0.001,
            indices: {'NDVI_10M': index == 4 ? 0.2 : 0.8},
          ),
      ];

      final route = SatelliteScoutingPlanner.build(
        field: field,
        observation: observation(samples),
      );

      expect(route, isNotNull);
      expect(route!.metric, 'NDVI_10M');
      expect(route.checkpoints.single.sampleId, 's4');
    });

    test('returns no route when there are not enough valid in-field samples', () {
      final route = SatelliteScoutingPlanner.build(
        field: field,
        observation: observation([
          sample('a', 30.002, 31.002, 0.2),
          sample('b', 30.003, 31.003, 0.3),
          sample('c', 30.004, 31.004, 0.4),
          sample('d', 30.5, 31.5, 0.1),
          sample('e', 30.6, 31.6, 0.2),
        ]),
      );
      expect(route, isNull);
    });

    test('returns no route for a uniform field with no relative drop', () {
      final route = SatelliteScoutingPlanner.build(
        field: field,
        observation: observation([
          sample('a', 30.002, 31.002, 0.72),
          sample('b', 30.003, 31.003, 0.73),
          sample('c', 30.004, 31.004, 0.74),
          sample('d', 30.005, 31.005, 0.72),
          sample('e', 30.006, 31.006, 0.73),
        ]),
      );
      expect(route, isNull);
    });

    test('saved scouting routes round-trip through JSON', () {
      final route = SatelliteScoutingPlanner.build(
        field: field,
        observation: observation([
          sample('a', 30.002, 31.002, 0.80),
          sample('b', 30.003, 31.003, 0.82),
          sample('c', 30.004, 31.004, 0.81),
          sample('d', 30.005, 31.005, 0.80),
          sample('e', 30.006, 31.006, 0.32),
          sample('f', 30.007, 31.007, 0.41),
          sample('g', 30.008, 31.008, 0.78),
        ]),
      )!;

      final decoded = jsonDecode(jsonEncode(route.toMap())) as Map<String, dynamic>;
      final restored = SatelliteScoutingRoute.fromMap(decoded);

      expect(restored.fieldId, field.id);
      expect(restored.observationDate, route.observationDate);
      expect(restored.checkpoints.map((point) => point.sampleId),
          route.checkpoints.map((point) => point.sampleId));
    });

    test('field inspection result round-trips with its route, status and photo', () {
      final recordedAt = DateTime.utc(2026, 12, 4, 8, 30);
      const routeKey = 'sat-scout:field-1:2026-12-01T00:00:00.000Z';
      final inspection = SatelliteScoutingInspection(
        routeKey: routeKey,
        sampleId: 'sample-5',
        outcome: SatelliteScoutingOutcome.issueFound,
        note: 'اصفرار في الأوراق السفلية',
        photoStoragePath:
            'users/user-1/satellite_fields/field-1/scouting_routes/route-1/'
            'checkpoints/sample-5/photo.jpg',
        recordedAt: recordedAt,
      );

      final decoded = jsonDecode(jsonEncode(inspection.toMap(
        latitude: 30.006,
        longitude: 31.006,
        ndvi: 0.32,
      ))) as Map<String, dynamic>;
      final restored = SatelliteScoutingInspection.fromMap(decoded);

      expect(restored.routeKey, routeKey);
      expect(restored.sampleId, 'sample-5');
      expect(restored.outcome, SatelliteScoutingOutcome.issueFound);
      expect(restored.note, 'اصفرار في الأوراق السفلية');
      expect(restored.photoStoragePath, inspection.photoStoragePath);
      expect(restored.recordedAt, recordedAt);
      expect(decoded['latitude'], 30.006);
      expect(decoded['longitude'], 31.006);
      expect(decoded['ndvi'], 0.32);
    });

    test('unknown inspection status safely defaults to needs follow-up', () {
      final restored = SatelliteScoutingInspection.fromMap({
        'schema': 1,
        'route_key': 'sat-scout:field-1:date',
        'sample_id': 'sample-1',
        'outcome': 'unrecognized-status',
        'recorded_at': '2026-12-04T08:30:00.000Z',
      });

      expect(restored.outcome, SatelliteScoutingOutcome.needsFollowUp);
    });
  });
}
