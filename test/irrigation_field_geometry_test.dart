import 'package:agri_app/utils/irrigation_field_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

PointM p(double x, double y) => PointM(x, y);

IrrigationZone zone(List<PointM> points) => IrrigationZone(points);

void main() {
  group('IrrigationZone area and validation', () {
    test('computes square and triangle area in either vertex direction', () {
      final square = zone(<PointM>[p(0, 0), p(4, 0), p(4, 3), p(0, 3)]);
      final clockwiseSquare = zone(<PointM>[
        p(0, 3),
        p(4, 3),
        p(4, 0),
        p(0, 0),
      ]);
      final triangle = zone(<PointM>[p(0, 0), p(4, 0), p(0, 3)]);

      expect(square.areaM2, 12);
      expect(clockwiseSquare.areaM2, 12);
      expect(clockwiseSquare.signedAreaM2, -12);
      expect(triangle.areaM2, 6);
    });

    test('rejects self-intersection, zero area, and repeated vertices', () {
      expect(
        () => zone(<PointM>[p(0, 0), p(4, 4), p(0, 4), p(3, 0)]),
        throwsArgumentError,
      );
      expect(
        () => zone(<PointM>[p(0, 0), p(2, 0), p(4, 0)]),
        throwsArgumentError,
      );
      expect(
        () => zone(<PointM>[p(0, 0), p(3, 0), p(3, 3), p(0, 0)]),
        throwsArgumentError,
      );
    });

    test('rejects non-finite coordinates and fewer than three vertices', () {
      expect(() => p(double.infinity, 0), throwsArgumentError);
      expect(() => zone(<PointM>[p(0, 0), p(1, 0)]), throwsArgumentError);
    });
  });

  group('vertical clipping and generated rows', () {
    test('returns multiple interior segments through a concave polygon', () {
      final cShape = zone(<PointM>[
        p(0, 0),
        p(5, 0),
        p(5, 1),
        p(1, 1),
        p(1, 4),
        p(5, 4),
        p(5, 5),
        p(0, 5),
      ]);

      final segments = cShape.clipVertical(3);
      expect(segments, hasLength(2));
      expect(segments[0].start.y, 0);
      expect(segments[0].end.y, 1);
      expect(segments[1].start.y, 4);
      expect(segments[1].end.y, 5);
    });

    test('handles a scan line through a vertex and omits boundary lines', () {
      final triangle = zone(<PointM>[p(0, 0), p(4, 0), p(2, 3)]);
      final throughVertex = triangle.clipVertical(2);
      expect(throughVertex, hasLength(1));
      expect(throughVertex.single.start.y, 0);
      expect(throughVertex.single.end.y, 3);
      expect(triangle.clipVertical(0), isEmpty);
      expect(triangle.clipVertical(2.0000000001), hasLength(1));
    });

    test('generates centered, evenly spaced rows with clipped segments', () {
      final rectangle = zone(<PointM>[p(0, 0), p(8, 0), p(8, 4), p(0, 4)]);

      final rows = rectangle.generateRows(2);
      expect(rows.map((row) => row.x), <double>[1, 3, 5, 7]);
      expect(rows.every((row) => row.segments.length == 1), isTrue);
      expect(rows.every((row) => row.segments.single.length == 4), isTrue);
      expect(() => rectangle.generateRows(0), throwsArgumentError);
    });
  });

  group('zone separation', () {
    final base = zone(<PointM>[p(0, 0), p(2, 0), p(2, 2), p(0, 2)]);

    test('detects area overlap and boundary contact', () {
      final overlapping = zone(<PointM>[p(1, 1), p(3, 1), p(3, 3), p(1, 3)]);
      final edgeTouching = zone(<PointM>[p(2, 0), p(4, 0), p(4, 2), p(2, 2)]);
      final vertexTouching = zone(<PointM>[p(2, 2), p(4, 2), p(4, 4), p(2, 4)]);

      expect(base.intersectsOrOverlaps(overlapping), isTrue);
      expect(base.intersectsOrOverlaps(edgeTouching), isTrue);
      expect(base.intersectsOrOverlaps(vertexTouching), isTrue);
      expect(
        () => validateZonesDisjoint(<IrrigationZone>[base, edgeTouching]),
        throwsArgumentError,
      );
    });

    test('allows separated zones and validates the whole collection', () {
      final separated = zone(<PointM>[p(3, 0), p(5, 0), p(5, 2), p(3, 2)]);

      expect(base.intersectsOrOverlaps(separated), isFalse);
      expect(
        () => validateZonesDisjoint(<IrrigationZone>[base, separated]),
        returnsNormally,
      );
    });
  });

  group('parseIrrigationZones', () {
    test('parses decimal and negative coordinates into immutable zones', () {
      final parsed = parseIrrigationZones('-1.5,0; 2.5,0; 2.5,3; -1.5,3');

      expect(parsed, hasLength(1));
      expect(parsed!.single.vertices.first.x, -1.5);
      expect(parsed.single.vertices[1].x, 2.5);
      expect(parsed.single.areaM2, 12);
      expect(() => parsed.add(parsed.single), throwsUnsupportedError);
      expect(parseIrrigationZones('  \n '), isNull);
    });

    test(
      'parses multiple disjoint polygons and rejects malformed geometry',
      () {
        final parsed = parseIrrigationZones(
          '0,0; 2,0; 2,2; 0,2 | 4,0; 6,0; 6,2; 4,2',
        );
        expect(parsed, hasLength(2));

        for (final invalid in <String>[
          '0,0; 1,0; 2,0',
          '0,0; 2,0; 2,2; 0,2 | 2,0; 4,0; 4,2; 2,2',
          '0٫5,0; 2,0; 2,2; 0,2',
          '0,0; 2,0; 2,2; 0,2 |',
        ]) {
          expect(
            () => parseIrrigationZones(invalid),
            throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'Arabic error message',
                contains('خطأ'),
              ),
            ),
            reason: invalid,
          );
        }
      },
    );
  });

  group('DripFieldLayout', () {
    test('aggregates two separated zones with exact lengths and counts', () {
      final zones = <IrrigationZone>[
        zone(<PointM>[p(0, 0), p(4, 0), p(4, 3), p(0, 3)]),
        zone(<PointM>[p(6, 0), p(10, 0), p(10, 3), p(6, 3)]),
      ];
      final layout = DripFieldLayout.fromZones(
        zones: zones,
        rowSpacingM: 2,
        plantSpacingM: 1,
      );

      expect(layout.areaM2, 24);
      expect(layout.rowCount, 4);
      expect(layout.laterals, hasLength(4));
      expect(layout.laterals.map((lateral) => lateral.zoneIndex), <int>[
        0,
        0,
        1,
        1,
      ]);
      expect(layout.laterals.map((lateral) => lateral.lengthM), <double>[
        3,
        3,
        3,
        3,
      ]);
      expect(layout.totalLateralLengthM, 12);
      expect(layout.maxLateralLengthM, 3);
      expect(layout.totalPlants, 16);
      expect(layout.maxPlantCountPerLateral, 4);
      expect(layout.totalEmitters(2), 32);
      expect(() => layout.totalEmitters(0), throwsArgumentError);
      expect(() => layout.laterals.clear(), throwsUnsupportedError);
    });

    test('creates separate laterals for every segment of a concave C zone', () {
      final cShape = zone(<PointM>[
        p(0, 0),
        p(5, 0),
        p(5, 1),
        p(1, 1),
        p(1, 4),
        p(5, 4),
        p(5, 5),
        p(0, 5),
      ]);
      final layout = DripFieldLayout.fromZones(
        zones: <IrrigationZone>[cShape],
        rowSpacingM: 2,
        plantSpacingM: 1,
      );

      expect(layout.rowCount, 3);
      expect(layout.laterals, hasLength(5));
      expect(layout.laterals.map((lateral) => lateral.rowX), <double>[
        5 / 6,
        2.5,
        2.5,
        25 / 6,
        25 / 6,
      ]);
      expect(layout.laterals.map((lateral) => lateral.lengthM), <double>[
        5,
        1,
        1,
        1,
        1,
      ]);
      expect(layout.totalLateralLengthM, 9);
      expect(layout.maxLateralLengthM, 5);
      expect(layout.totalPlants, 14);
      expect(layout.maxPlantCountPerLateral, 6);
      expect(layout.totalEmitters(3), 42);
      expect(layout.laterals.first.plantsCount(2), 3);
      expect(() => layout.laterals.first.plantsCount(0), throwsArgumentError);
    });

    test('groups consecutive laterals into immutable balanced sectors', () {
      final cShape = zone(<PointM>[
        p(0, 0),
        p(5, 0),
        p(5, 1),
        p(1, 1),
        p(1, 4),
        p(5, 4),
        p(5, 5),
        p(0, 5),
      ]);
      final layout = DripFieldLayout.fromZones(
        zones: <IrrigationZone>[cShape],
        rowSpacingM: 2,
        plantSpacingM: 1,
      );

      final groups = layout.sectorGroups(3);
      expect(groups, hasLength(3));
      expect(groups.every((group) => group.isNotEmpty), isTrue);
      expect(groups.expand((group) => group), layout.laterals);
      expect(layout.sectorPlantCounts(3), <int>[6, 4, 4]);
      expect(
        layout.sectorPlantCounts(3).reduce((a, b) => a > b ? a : b) -
            layout.sectorPlantCounts(3).reduce((a, b) => a < b ? a : b),
        lessThanOrEqualTo(2),
      );
      expect(() => groups.clear(), throwsUnsupportedError);
      expect(() => groups.first.clear(), throwsUnsupportedError);
      expect(() => layout.sectorPlantCounts(3).clear(), throwsUnsupportedError);
      expect(() => layout.sectorGroups(0), throwsArgumentError);
      expect(
        () => layout.sectorGroups(layout.laterals.length + 1),
        throwsArgumentError,
      );
      expect(
        () => layout.sectorPlantCounts(layout.laterals.length + 1),
        throwsArgumentError,
      );
    });

    test('rejects empty, touching, and overlapping zone collections', () {
      final first = zone(<PointM>[p(0, 0), p(2, 0), p(2, 2), p(0, 2)]);
      final touching = zone(<PointM>[p(2, 0), p(4, 0), p(4, 2), p(2, 2)]);
      final overlapping = zone(<PointM>[p(1, 1), p(3, 1), p(3, 3), p(1, 3)]);

      expect(
        () => DripFieldLayout.fromZones(
          zones: <IrrigationZone>[],
          rowSpacingM: 1,
          plantSpacingM: 1,
        ),
        throwsArgumentError,
      );
      for (final invalidZones in <List<IrrigationZone>>[
        <IrrigationZone>[first, touching],
        <IrrigationZone>[first, overlapping],
      ]) {
        expect(
          () => DripFieldLayout.fromZones(
            zones: invalidZones,
            rowSpacingM: 1,
            plantSpacingM: 1,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => DripFieldLayout.fromZones(
          zones: <IrrigationZone>[first],
          rowSpacingM: 1,
          plantSpacingM: double.infinity,
        ),
        throwsArgumentError,
      );
    });
  });
}
