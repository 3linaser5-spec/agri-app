import 'package:agri_app/utils/irrigation_calc.dart';
import 'package:agri_app/utils/dxf_export.dart';
import 'package:agri_app/utils/irrigation_field_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

int _entityCount(String dxf, String type, String layer) => RegExp(
  '0\\n${RegExp.escape(type)}\\n8\\n${RegExp.escape(layer)}\\n',
).allMatches(dxf).length;

List<double> _textHeights(String dxf) {
  final lines = dxf.split('\n');
  final heights = <double>[];
  for (var i = 0; i + 1 < lines.length; i++) {
    if (lines[i] != '0' || lines[i + 1] != 'TEXT') continue;
    for (var j = i + 2; j + 1 < lines.length; j += 2) {
      final code = int.tryParse(lines[j].trim());
      if (code == 0) break;
      if (code == 40) {
        final height = double.tryParse(lines[j + 1].trim());
        if (height != null) heights.add(height);
      }
    }
  }
  return heights;
}

void main() {
  group('IrrigationCalc', () {
    test('areaToM2', () {
      expect(IrrigationCalc.areaToM2(1, AreaUnit.feddan), 4200);
      expect(IrrigationCalc.areaToM2(1, AreaUnit.hectare), 10000);
      expect(IrrigationCalc.areaToM2(500, AreaUnit.squareMeter), 500);
    });

    test('etc', () {
      expect(IrrigationCalc.etc(5, 0.8), 4);
      expect(IrrigationCalc.etc(0, 0.8), isNull);
    });

    test('velocity', () {
      expect(IrrigationCalc.velocity(36, 100), closeTo(1.273, 0.01));
    });

    test('drip', () {
      final r = IrrigationCalc.drip(
        areaM2: 4200,
        rowSpacingM: 1,
        plantSpacingM: 0.5,
        emittersPerPlant: 1,
        emitterLph: 4,
        etcMmDay: 5,
        efficiency: 0.9,
        intervalDays: 1,
        availableHours: 12,
        sectors: 1,
        lateralLengthM: 50,
        lateralDiameterMm: 16,
        operatingHeadM: 10,
      );
      expect(r, isNotNull);
      expect(r!.plants, 8400);
      // الفاقد بالقطر الداخلي 13.6 مم لفافة 16 مم.
      expect(r.lateralInternalDiameterMm, 13.6);
      expect(r.lateralLossM, closeTo(1.034, 0.01));
      expect(r.endEmitterFlowPct, closeTo(94.7, 0.1));
    });

    test('commercial diameters use internal diameter', () {
      expect(IrrigationCalc.internalDiameterMm(16), 13.6);
      expect(IrrigationCalc.internalDiameterMm(50), 46.4);
      final pick = IrrigationCalc.pickDiameter(flowM3h: 0.4, lengthM: 50);
      expect(pick.diameterMm, 16);
      expect(pick.internalDiameterMm, 13.6);
      expect(pick.lossM, closeTo(3.303, 0.01));
    });

    test('sprinkler count uses field dimensions', () {
      final r = IrrigationCalc.sprinkler(
        areaM2: 4200,
        sprinklerM3h: 1.2,
        spacingAlongM: 12,
        spacingAcrossM: 12,
        etcMmDay: 5,
        efficiency: 0.75,
        intervalDays: 3,
        availableHours: 12,
        sectors: 2,
        fieldWidthM: 42,
        fieldLengthM: 100,
        operatingHeadM: 30,
      );
      expect(r, isNotNull);
      expect(r!.columns, 4);
      expect(r.rows, 9);
      expect(r.sprinklers, 36);
      expect(r.lateralLossM, isNotNull);
      expect(r.lateralLossM!, greaterThan(0));
      expect(r.lateralOk, isTrue);
    });

    test('pump total head includes friction losses and minor losses', () {
      final p = IrrigationCalc.pump(
        flowM3h: 10,
        staticLiftM: 10,
        operatingHeadM: 10,
        frictionLossM: 5,
        minorLossPct: 10,
        equipmentLossM: 2,
        pumpEfficiency: 0.7,
        motorEfficiency: 0.9,
      );
      expect(p, isNotNull);
      expect(p!.totalHeadM, closeTo(27.5, 1e-9));
      expect(p.shaftKw, greaterThan(p.hydraulicKw));
    });

    test('drip batches sectors according to the concurrent-sector setting', () {
      DripResult? calculate(int concurrentSectors) => IrrigationCalc.drip(
        areaM2: 4200,
        rowSpacingM: 1,
        plantSpacingM: 0.5,
        emittersPerPlant: 1,
        emitterLph: 4,
        etcMmDay: 5,
        efficiency: 0.9,
        intervalDays: 1,
        availableHours: 3,
        sectors: 5,
        concurrentSectors: concurrentSectors,
        lateralLengthM: 50,
        lateralDiameterMm: 16,
        operatingHeadM: 10,
      );

      final sequential = calculate(1);
      final parallel = calculate(2);
      expect(sequential, isNotNull);
      expect(parallel, isNotNull);
      expect(sequential!.sectorsOk, isFalse);
      expect(parallel!.sectorsOk, isTrue);
      expect(parallel.concurrentSectors, 2);
      expect(
        parallel.totalRuntimeHours,
        closeTo(3 * parallel.runtimeHoursPerBatch, 1e-9),
      );
      expect(parallel.sectorFlowM3h, closeTo(sequential.sectorFlowM3h, 1e-9));
      expect(calculate(6), isNull);
    });

    test(
      'pipe sizing respects the pressure-loss budget at simultaneous flow',
      () {
        final oneSector = IrrigationCalc.pickDiameter(
          flowM3h: 50.4,
          lengthM: 200,
          maxLossM: 0.9,
        );
        final fiveConcurrent = IrrigationCalc.pickDiameter(
          flowM3h: 252,
          lengthM: 200,
          maxLossM: 0.9,
        );

        expect(oneSector.ok, isTrue);
        expect(oneSector.diameterMm, 160);
        expect(oneSector.lossM, lessThanOrEqualTo(0.9));
        expect(fiveConcurrent.diameterMm, 315);
        expect(fiveConcurrent.ok, isTrue);
        expect(fiveConcurrent.velocityMs, lessThan(1.5));
        expect(fiveConcurrent.lossM, lessThanOrEqualTo(0.9));
      },
    );

    test(
      'pump TDH includes the aggregated main, submain and lateral losses',
      () {
        const mainLossM = 1.2;
        const subMainLossM = 0.8;
        const lateralLossM = 1.5;
        final pump = IrrigationCalc.pump(
          flowM3h: 12,
          staticLiftM: 8,
          operatingHeadM: 10,
          frictionLossM: mainLossM + subMainLossM + lateralLossM,
          minorLossPct: 10,
          equipmentLossM: 2,
          pumpEfficiency: 0.65,
          motorEfficiency: 0.9,
        );

        expect(pump, isNotNull);
        expect(pump!.totalHeadM, closeTo(8 + 10 + 3.5 * 1.1 + 2, 1e-9));
      },
    );

    test('DXF export', () {
      final dxf = IrrigationDxf.drip(
        widthM: 20,
        lengthM: 30,
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
      );
      expect(dxf, contains('ENTITIES'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('DXF uses metric units and preserves Arabic Unicode text', () {
      final builder = DxfBuilder()..text('NOTES', 7, 0, 0, 0.5, 'مخطط ري');
      final dxf = builder.build();

      expect(dxf, contains('AC1021'));
      expect(dxf, contains('9\n\$INSUNITS\n70\n6\n'));
      expect(dxf, contains('9\n\$MEASUREMENT\n70\n1\n'));
      expect(dxf, contains('مخطط ري'));
    });

    test('9000 x 56 m regression caps text and samples emitter symbols', () {
      final dxf = IrrigationDxf.drip(
        widthM: 9000,
        lengthM: 56,
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        dimensionsEstimated: true,
      );

      expect(dxf, contains('FIELD WIDTH ESTIMATED'));
      expect(dxf, contains('Emitter markers: 5000/280000'));
      expect(_entityCount(dxf, 'CIRCLE', 'EMITTER'), 5000);
      expect(_textHeights(dxf), isNotEmpty);
      expect(_textHeights(dxf).every((height) => height <= 0.75), isTrue);
      expect(dxf, isNot(contains('40\n225')));
    });

    test('DXF drip details: blocks, diameters, schedule', () {
      final dxf = IrrigationDxf.drip(
        widthM: 42,
        lengthM: 50,
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        sectors: 2,
        concurrentSectors: 2,
        mainPipeMm: 110,
        subMainPipeMm: 90,
        lateralPipeMm: 16,
        mainLengthM: 200,
        sectorFlowM3h: 25.2,
        pumpKw: 15,
        requiredPumpHeadM: 35,
      );
      expect(dxf, contains('SUBMAIN'));
      expect(dxf, contains('VALVE'));
      expect(dxf, contains('SCHEDULE'));
      expect(dxf, contains('DIA 110 mm'));
      expect(dxf, contains('Block: D-V01'));
      expect(dxf, contains('Block: D-V02'));
      expect(dxf, contains('Size: 4 INCH'));
      expect(dxf, contains('BLOCK SCHEDULE'));
      expect(dxf, contains('PUMP'));
      expect(dxf, contains('Concurrent sectors: 2'));
      expect(dxf, contains('Main design flow: 50.4 m3/h'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('parsePlots reads plot dimensions and rejects bad text', () {
      final plots = IrrigationDxf.parsePlots('50x200, 30×150; 20*100');
      expect(plots, isNotNull);
      expect(plots!.length, 3);
      expect(plots[0].widthM, 50);
      expect(plots[0].lengthM, 200);
      expect(plots[1].lengthM, 150);
      expect(IrrigationDxf.parsePlots('   '), isNull);
      expect(
        () => IrrigationDxf.parsePlots('50x200 abc'),
        throwsFormatException,
      );
      expect(() => IrrigationDxf.parsePlots('0x200'), throwsFormatException);
    });

    test('DXF drip with custom plots draws each plot and block areas', () {
      final dxf = IrrigationDxf.drip(
        widthM: 80,
        lengthM: 200,
        plots: const [FieldPlot(50, 200), FieldPlot(30, 150)],
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        sectors: 2,
        subMainPipeMm: 90,
      );
      expect(dxf, contains('PLOT 1 (50 x 200 m)'));
      expect(dxf, contains('PLOT 2 (30 x 150 m)'));
      expect(dxf, contains('Plots: 2; total area:'));
      expect(dxf, contains('Block: D-V01'));
      expect(dxf, contains('Block: D-V02'));
      // 50*200 + 30*150 = 14500 m2 = 3.4524 Fed
      expect(dxf, contains('3.4524 Fed'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });

    test('triangular field geometry drives hydraulics and 2D DXF', () {
      final layout = DripFieldLayout.fromZones(
        zones: [
          IrrigationZone([PointM(0, 0), PointM(0, 10), PointM(10, 0)]),
        ],
        rowSpacingM: 2,
        plantSpacingM: 1,
      );
      final result = IrrigationCalc.drip(
        areaM2: layout.areaM2,
        rowSpacingM: 2,
        plantSpacingM: 1,
        emittersPerPlant: 2,
        emitterLph: 4,
        etcMmDay: 4,
        efficiency: 0.9,
        intervalDays: 1,
        availableHours: 12,
        sectors: 2,
        concurrentSectors: 2,
        lateralLengthM: layout.maxLateralLengthM,
        lateralDiameterMm: 16,
        operatingHeadM: 10,
        fieldLayout: layout,
      );

      expect(result, isNotNull);
      expect(layout.areaM2, 50);
      expect(layout.laterals.length, 5);
      expect(result!.plants, layout.totalPlants);
      expect(result.lateralTotalLengthM, layout.totalLateralLengthM);
      expect(result.designFlowM3h, closeTo(result.totalFlowM3h, 1e-9));

      final dxf = IrrigationDxf.drip(
        widthM: 10,
        lengthM: 9,
        rowSpacingM: 2,
        plantSpacingM: 1,
        emittersPerPlant: 2,
        sectors: 2,
        concurrentSectors: 2,
        fieldLayout: layout,
        sectorFlowsM3h: result.sectorFlowsM3h,
        sectorFlowM3h: result.sectorFlowM3h,
        designFlowM3h: result.designFlowM3h,
      );

      expect(_entityCount(dxf, 'LINE', 'FIELD'), 3);
      expect(_entityCount(dxf, 'LINE', 'LATERAL'), 5);
      expect(dxf, contains('Field coordinates: meters'));
      expect(dxf, contains('Sector 1 flow:'));
      expect(dxf, contains('Main design flow:'));
      expect(dxf.trimRight().endsWith('EOF'), isTrue);
    });
  });
}
