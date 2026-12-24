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
    });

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
  });
}
