import 'package:agri_app/utils/site_irrigation_layout.dart';
import 'package:agri_app/utils/site_layout_dxf.dart';
import 'package:agri_app/utils/site_plan_dxf.dart';
import 'package:flutter_test/flutter_test.dart';

const _rect = <SitePoint>[
  SitePoint(0, 0),
  SitePoint(120, 0),
  SitePoint(120, 80),
  SitePoint(0, 80),
];

bool _inside(List<SitePoint> poly, SitePoint p) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i];
    final b = poly[j];
    final crosses = ((a.y > p.y) != (b.y > p.y)) &&
        (p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x);
    if (crosses) inside = !inside;
  }
  return inside;
}

void main() {
  group('SiteIrrigationLayout', () {
    test('lays out laterals across the short axis of a rectangle', () {
      final layout = SiteIrrigationLayout.plan(
        boundary: _rect,
        rowSpacingM: 1,
        plantSpacingM: 0.5,
        emittersPerPlant: 1,
        sectors: 2,
        waterSource: const SitePoint(-20, 40),
      );
      expect(layout.areaM2, closeTo(9600, 1e-6));
      // الخراطيم على المحور الأقصر (80 م) والخطوط موزعة على 120 م.
      expect(layout.rotationDegrees, closeTo(90, 1e-6));
      expect(layout.rowSpacingM, closeTo(1, 1e-9));
      expect(layout.lateralCount, 120);
      expect(layout.maxLateralLengthM, closeTo(80, 1e-6));
      expect(layout.totalLateralLengthM, closeTo(9600, 1e-3));
      expect(layout.blockCount, 2);
      expect(layout.subMains.length, 2);
      expect(layout.maxSubMainLengthM, closeTo(59.5, 1e-6));
      expect(layout.plants.length, 120 * 160);
      expect(layout.plants.first.id, 1);
      expect(layout.plants.last.id, layout.plants.length);
      expect(layout.waterSource.x, -20);
      expect(layout.waterSource.y, 40);
      // كل النباتات جوه حدود الأرض.
      for (final plant in layout.plants) {
        expect(_inside(_rect, plant.position), isTrue,
            reason: 'plant ${plant.id} at ${plant.position.x},${plant.position.y}');
      }
      // أجزاء الخط الرئيسي: من المصدر للهيدر ثم امتداد الهيدر.
      expect(layout.mainSegments.length, greaterThanOrEqualTo(2));
      expect(layout.totalMainLengthM, greaterThan(150));
    });

    test('clips laterals and plants to an L-shaped boundary', () {
      const lShape = <SitePoint>[
        SitePoint(0, 0),
        SitePoint(120, 0),
        SitePoint(120, 80),
        SitePoint(60, 80),
        SitePoint(60, 50),
        SitePoint(0, 50),
      ];
      final area = SitePlanDxf.polygonAreaM2(lShape);
      expect(area, closeTo(7800, 1e-6));
      final layout = SiteIrrigationLayout.plan(
        boundary: lShape,
        rowSpacingM: 1,
        plantSpacingM: 0.5,
        emittersPerPlant: 2,
        sectors: 3,
        waterSource: const SitePoint(-30, 10),
      );
      expect(layout.blockCount, 3);
      expect(layout.totalLateralLengthM, closeTo(area / layout.rowSpacingM, 1));
      expect(layout.plants, isNotEmpty);
      for (final plant in layout.plants) {
        expect(_inside(lShape, plant.position), isTrue,
            reason: 'plant ${plant.id} at ${plant.position.x},${plant.position.y}');
      }
      expect(layout.emittersPerPlant, 2);
      // أطوال الخراطيم لا تتجاوز أبعاد الأرض.
      expect(layout.maxLateralLengthM, lessThanOrEqualTo(120 + 1e-6));
    });

    test('uses a default water source outside the head side', () {
      final layout = SiteIrrigationLayout.plan(
        boundary: _rect,
        rowSpacingM: 1,
        plantSpacingM: 0.5,
        waterSource: null,
        pumpDistanceM: 50,
      );
      // رأس الخراطيم جهة y = -1.2، والمصدر الافتراضي على بعد 50 م تحته.
      expect(layout.waterSource.y, closeTo(-51.2, 1e-6));
      expect(layout.waterSource.x, closeTo(60, 1e-6));
      expect(layout.mainSegments.length, 3);
    });

    test('rejects invalid input', () {
      expect(
        () => SiteIrrigationLayout.plan(
          boundary: _rect,
          rowSpacingM: 0,
          plantSpacingM: 0.5,
        ),
        throwsArgumentError,
      );
      expect(
        () => SiteIrrigationLayout.plan(
          boundary: const [SitePoint(0, 0), SitePoint(1, 0)],
          rowSpacingM: 1,
          plantSpacingM: 0.5,
        ),
        throwsArgumentError,
      );
      expect(
        () => SiteIrrigationLayout.plan(
          boundary: _rect,
          rowSpacingM: 200,
          plantSpacingM: 0.5,
        ),
        throwsArgumentError,
      );
    });

    test('exports CSV with every plant coordinate', () {
      final layout = SiteIrrigationLayout.plan(
        boundary: const [SitePoint(0, 0), SitePoint(10, 0), SitePoint(10, 5), SitePoint(0, 5)],
        rowSpacingM: 1,
        plantSpacingM: 1,
        sectors: 1,
        waterSource: const SitePoint(-5, 2.5),
      );
      final csv = layout.toCsv();
      final lines = csv.trim().split('\r\n');
      expect(lines.first, 'plant_id,x_m,y_m,sector,lateral');
      expect(lines.length, layout.plantCount + 1);
      expect(lines[1], startsWith('1,'));
      expect(lines[1], contains('D-V01,L0001'));
      expect(csv, contains('D-V01'));
    });
  });

  group('SiteLayoutDxf', () {
    test('writes site layers, network, plants and coordinate table', () {
      final boundary = SitePlanDxf.parseBoundary('0,0; 120,0; 120,80; 0,80')!;
      final grid =
          SitePlanDxf.parseElevationGrid('12,11.5,11; 11,10.5,10; 10,9.5,9');
      final layout = SiteIrrigationLayout.plan(
        boundary: boundary,
        rowSpacingM: 2,
        plantSpacingM: 2,
        emittersPerPlant: 2,
        sectors: 2,
        waterSource: const SitePoint(-20, 40),
      );
      final dxf = SiteLayoutDxf.build(
        layout: layout,
        elevationGrid: grid,
        groundZ: 0,
        powerPoint: const SitePoint(-20, 45),
        powerType: 'solar',
        mainPipeMm: 90,
        subMainPipeMm: 63,
        lateralPipeMm: 16,
        sectorFlowM3h: 3.5,
        pumpKw: 7.5,
        requiredPumpHeadM: 22,
        totalNetworkLossM: 6,
      );
      expect(dxf, contains('SITE_BOUNDARY'));
      expect(dxf, contains('BOUNDARY COORDINATES (m)'));
      expect(dxf, contains('CONTOUR'));
      expect(dxf, contains('WATER SOURCE (-20, 40)'));
      expect(dxf, contains('SOLAR POWER (-20, 45)'));
      expect(dxf, contains('MAIN'));
      expect(dxf, contains('MAIN PIPE DIA 90 mm'));
      expect(dxf, contains('SUBMAIN'));
      expect(dxf, contains('VALVE'));
      expect(dxf, contains('LATERAL'));
      expect(dxf, contains('PLANT'));
      expect(dxf, contains('EMITTER'));
      expect(dxf, contains('PLANT_COORDS'));
      expect(dxf, contains('PLANT COORDINATES (m)'));
      expect(dxf, contains('ID'));
      expect(dxf, contains('SECTOR'));
      expect(dxf, contains('Plants: ${layout.plantCount}'));
      expect(dxf, contains('Laterals (hoses): ${layout.lateralCount}'));
      expect(dxf, contains('P1'));
      expect(dxf, contains('D-V01'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('omits plant symbols when the drawing limit is exceeded', () {
      final layout = SiteIrrigationLayout.plan(
        boundary: const [
          SitePoint(0, 0),
          SitePoint(400, 0),
          SitePoint(400, 400),
          SitePoint(0, 400),
        ],
        rowSpacingM: 1,
        plantSpacingM: 1,
        sectors: 1,
        waterSource: const SitePoint(-10, 200),
      );
      expect(layout.plantCount, greaterThan(SiteLayoutDxf.maxPlantMarkers));
      final dxf = SiteLayoutDxf.build(layout: layout);
      expect(dxf, contains('Plant symbols omitted'));
      expect(dxf, contains('full list in CSV export'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });
  });
}
