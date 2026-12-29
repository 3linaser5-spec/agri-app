import 'package:agri_app/utils/irrigation_calc.dart';
import 'package:agri_app/utils/dxf_export.dart';
import 'package:flutter_test/flutter_test.dart';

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

    test('DXF drip details: blocks, diameters, schedule', () {
      final dxf = IrrigationDxf.drip(
        widthM: 42,
        lengthM: 50,
        rowSpacingM: 1,
        plantSpacingM: 1,
        emittersPerPlant: 1,
        sectors: 2,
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
      expect(() => IrrigationDxf.parsePlots('50x200 abc'), throwsFormatException);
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
  });
}
