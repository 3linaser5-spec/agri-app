import 'package:agri_app/utils/site_plan_dxf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SitePlanDxf', () {
    test('parses boundary coordinates and computes net area', () {
      final boundary = SitePlanDxf.parseBoundary('0,0; 120,0; 120,80; 0,80');
      expect(boundary, isNotNull);
      expect(boundary!.length, 4);
      expect(SitePlanDxf.polygonAreaM2(boundary), closeTo(9600, 1e-9));
      expect(SitePlanDxf.parseBoundary('   '), isNull);
      expect(() => SitePlanDxf.parseBoundary('0,0; 10,0'),
          throwsFormatException);
      expect(() => SitePlanDxf.parseBoundary('abc'), throwsFormatException);
    });

    test('parses elevation grid and computes slope direction', () {
      final grid = SitePlanDxf.parseElevationGrid(
          '12,11.5,11; 11,10.5,10; 10,9.5,9');
      expect(grid, isNotNull);
      expect(grid!.rowCount, 3);
      expect(grid.colCount, 3);
      final slope = SitePlanDxf.slopeStats(grid, widthM: 120, heightM: 80);
      expect(slope.highM, 12);
      expect(slope.lowM, 9);
      expect(slope.averagePercent, greaterThan(0));
      expect(slope.maxPercent, closeTo(slope.averagePercent, 1e-6));
      // المناسيب تقل ناحية الشرق والجنوب.
      expect(slope.downhillDegrees, closeTo(-71.57, 0.1));
      expect(SitePlanDxf.parseElevationGrid(''), isNull);
      expect(() => SitePlanDxf.parseElevationGrid('1,2,3'),
          throwsFormatException);
      expect(() => SitePlanDxf.parseElevationGrid('1,2; 3'),
          throwsFormatException);
    });

    test('parses a single point and rejects bad input', () {
      final p = SitePlanDxf.parsePoint('-50, 4');
      expect(p!.x, -50);
      expect(p.y, 4);
      expect(SitePlanDxf.parsePoint('  '), isNull);
      expect(() => SitePlanDxf.parsePoint('10'), throwsFormatException);
    });

    test('builds a DXF with boundary, coordinates, net area, contours, water and power',
        () {
      final boundary = SitePlanDxf.parseBoundary('0,0; 120,0; 120,80; 0,80')!;
      final grid = SitePlanDxf.parseElevationGrid(
          '12,11.5,11; 11,10.5,10; 10,9.5,9')!;
      final dxf = SitePlanDxf.build(
        boundary: boundary,
        netAreaM2: SitePlanDxf.polygonAreaM2(boundary),
        elevationGrid: grid,
        waterSource: const SitePoint(-50, 0),
        powerPoint: const SitePoint(-50, 4),
        powerType: 'solar',
        spacingNote: 'Plant spacing: 1 m rows x 0.5 m plants',
      );

      expect(dxf, contains('SITE_BOUNDARY'));
      expect(dxf, contains('BOUNDARY COORDINATES (m)'));
      expect(dxf, contains('P1 (0, 0)'));
      expect(dxf, contains('P3 (120, 80)'));
      expect(dxf, contains('Net area: 9600 m2 = 2.2857 feddan'));
      expect(dxf, contains('ELEV_GRID'));
      expect(dxf, contains('CONTOUR'));
      expect(dxf, contains('DOWNHILL'));
      expect(dxf, contains('WATER SOURCE (-50, 0)'));
      expect(dxf, contains('SOLAR POWER (-50, 4)'));
      expect(dxf, contains('Plant spacing: 1 m rows x 0.5 m plants'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('assumes flat ground when no elevation grid is given', () {
      final dxf = SitePlanDxf.build(
        boundary: const [
          SitePoint(0, 0),
          SitePoint(100, 0),
          SitePoint(100, 50),
          SitePoint(0, 50),
        ],
        netAreaM2: 5000,
        groundZ: 3.5,
        waterSource: const SitePoint(-20, 0),
        powerPoint: const SitePoint(-20, 3),
      );
      expect(dxf, contains('flat level 3.5 m assumed'));
      expect(dxf, contains('ELECTRICITY POINT (-20, 3)'));
      expect(dxf, contains('Slope avg: 0%; max: 0%'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });
  });
}
