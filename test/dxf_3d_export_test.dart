import 'package:agri_app/utils/dxf_3d_export.dart';
import 'package:agri_app/utils/dxf_export.dart' show FieldPlot;
import 'package:agri_app/utils/irrigation_field_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

int _entityCount(String dxf, String type, String layer) => RegExp(
  '0\\n${RegExp.escape(type)}\\n8\\n${RegExp.escape(layer)}\\n',
).allMatches(dxf).length;

void main() {
  group('3D DXF export', () {
    test(
      'drip includes 3D pipe faces, emitter points, and elevation notes',
      () {
        final dxf = IrrigationDxf3d.drip(
          widthM: 6,
          lengthM: 10,
          rowSpacingM: 1,
          plantSpacingM: 0.5,
          emittersPerPlant: 1,
          emitterLph: 4,
          sectors: 2,
          concurrentSectors: 2,
          mainLengthM: 10,
          mainPipeMm: 50,
          subMainPipeMm: 50,
          lateralPipeMm: 16,
          fieldZ: 1.5,
          pumpZ: 0.5,
          sectorFlowM3h: 0.5,
          pumpKw: 2,
        );

        expect(dxf, contains('0\n3DFACE\n'));
        expect(dxf, contains('0\nPOINT\n'));
        expect(dxf, contains('Ground Z=1.5 m'));
        expect(
          dxf,
          contains('Concurrent sectors: 2; main design flow: 1 m3/h'),
        );
        expect(dxf, contains('AC1021'));
        expect(dxf, contains('9\n\$INSUNITS\n70\n6\n'));
        expect(dxf, contains('9\n\$MEASUREMENT\n70\n1\n'));
        expect(dxf, contains('PUMP 2 kW'));
        expect(dxf, contains('SUBMAIN'));
        expect(dxf, contains('VALVE'));
        expect(dxf, contains('Block: D-V01'));
        expect(dxf, contains('Block: D-V02'));
        expect(dxf, contains('Size: 2 INCH'));
        expect(dxf.contains('BLOCK SCHEDULE'), true);
        expect(dxf.trimRight().endsWith('EOF'), isTrue);
      },
    );

    test('dense drip 3D samples emitter points instead of omitting them', () {
      final dxf = IrrigationDxf3d.drip(
        widthM: 100,
        lengthM: 100,
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        emitterLph: 4,
        sectors: 4,
        mainLengthM: 10,
        mainPipeMm: 50,
        lateralPipeMm: 16,
        dimensionsEstimated: true,
      );

      expect(_entityCount(dxf, 'POINT', 'EMITTER'), 5000);
      expect(dxf, contains('markers drawn: 5000/10000'));
      expect(dxf, contains('FIELD WIDTH ESTIMATED'));
    });

    test('drip with custom plots draws each plot in 3D', () {
      final dxf = IrrigationDxf3d.drip(
        widthM: 80,
        lengthM: 200,
        plots: const [FieldPlot(50, 200), FieldPlot(30, 150)],
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        emitterLph: 4,
        sectors: 2,
        mainLengthM: 10,
        mainPipeMm: 50,
        subMainPipeMm: 75,
        lateralPipeMm: 16,
      );
      expect(dxf, contains('PLOT 1 (50 x 200 m)'));
      expect(dxf, contains('PLOT 2 (30 x 150 m)'));
      expect(dxf, contains('Plots: 2; total width: 80 m'));
      expect(dxf, contains('Block: D-V01'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('sprinkler includes 3D laterals, risers, and sprinkler points', () {
      final dxf = IrrigationDxf3d.sprinkler(
        widthM: 12,
        lengthM: 18,
        spacingAlongM: 6,
        spacingAcrossM: 6,
        sprinklerFlowM3h: 1.2,
        sectors: 2,
        mainLengthM: 20,
        mainPipeMm: 75,
        lateralPipeMm: 50,
      );

      expect(dxf, contains('RISER'));
      expect(dxf, contains('SPRINKLER'));
      expect(dxf, contains('0\n3DFACE\n'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test(
      'dense sprinkler 3D keeps a distributed sample and reports full count',
      () {
        final dxf = IrrigationDxf3d.sprinkler(
          widthM: 100,
          lengthM: 100,
          spacingAlongM: 1,
          spacingAcrossM: 1,
          sprinklerFlowM3h: 1,
          sectors: 1,
          mainLengthM: 10,
          mainPipeMm: 75,
          lateralPipeMm: 50,
        );

        expect(_entityCount(dxf, 'POINT', 'SPRINKLER'), 5000);
        expect(dxf, contains('Sprinkler markers: 5000/10000'));
        expect(dxf, isNot(contains('markers omitted')));
      },
    );

    test('surface irrigation contains 3D head channel and furrows', () {
      final dxf = IrrigationDxf3d.surface(
        widthM: 20,
        lengthM: 30,
        furrowSpacingM: 1,
        streamLps: 20,
        mainLengthM: 15,
      );

      expect(dxf, contains('HEAD_CHANNEL'));
      expect(dxf, contains('FURROW'));
      expect(dxf, contains('0\n3DFACE\n'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('pivot includes a 3D span, towers, and nozzle markers', () {
      final dxf = IrrigationDxf3d.pivot(
        radiusM: 100,
        mainLengthM: 20,
        mainPipeMm: 90,
        flowM3h: 30,
        hoursPerRotation: 40,
      );

      expect(dxf, contains('SPAN'));
      expect(dxf, contains('TOWER'));
      expect(dxf, contains('NOZZLE'));
      expect(dxf, contains('Nozzle spacing assumed 20 m'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('irregular triangular drip field is clipped in the 3D export', () {
      final layout = DripFieldLayout.fromZones(
        zones: [
          IrrigationZone([PointM(0, 0), PointM(0, 10), PointM(10, 0)]),
        ],
        rowSpacingM: 2,
        plantSpacingM: 1,
      );
      final dxf = IrrigationDxf3d.drip(
        widthM: 10,
        lengthM: 9,
        rowSpacingM: 2,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        emitterLph: 4,
        sectors: 2,
        concurrentSectors: 2,
        mainLengthM: 20,
        mainPipeMm: 90,
        subMainPipeMm: 63,
        lateralPipeMm: 16,
        sectorFlowM3h: 0.12,
        designFlowM3h: 0.2,
        sectorFlowsM3h: const [0.12, 0.08],
        fieldLayout: layout,
      );

      expect(_entityCount(dxf, 'LINE', 'FIELD'), 3);
      expect(_entityCount(dxf, '3DFACE', 'LATERAL'), greaterThan(0));
      expect(dxf, contains('Sector: D-V01'));
      expect(dxf, contains('Flow: 0.12 m3/h'));
      expect(
        dxf,
        contains('Main design flow for concurrent sectors: 0.2 m3/h'),
      );
      expect(dxf, contains('3D schematic only'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });
  });
}
