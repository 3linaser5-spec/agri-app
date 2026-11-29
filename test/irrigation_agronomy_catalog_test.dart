import 'package:agri_app/data/irrigation_agronomy_catalog.dart';
import 'package:agri_app/screens/calculators/irrigation_calculator_screen.dart';
import 'package:agri_app/services/irrigation_planner_service.dart'
    show IrrigationGrowthStage;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('كتالوج المحاصيل', () {
    test('كل المحاصيل لها معرّف فريد واسم عربي', () {
      final ids = CropProfile.all.map((c) => c.id).toSet();
      expect(ids.length, CropProfile.all.length);
      expect(CropProfile.all.length, greaterThan(50));
      for (final crop in CropProfile.all) {
        expect(crop.nameAr.trim(), isNotEmpty, reason: crop.id);
        expect(crop.group, isA<CropGroup>());
      }
    });

    test('قيم Kc والمسافات وأعماق الجذور منطقية', () {
      for (final crop in CropProfile.all) {
        for (final kc in [crop.kcInitial, crop.kcMidSeason, crop.kcLateSeason]) {
          expect(kc, greaterThan(0), reason: crop.id);
          expect(kc, lessThanOrEqualTo(1.5), reason: crop.id);
        }
        expect(crop.rootDepthM, greaterThan(0), reason: crop.id);
        expect(crop.rowSpacingM, greaterThan(0), reason: crop.id);
        expect(crop.plantSpacingM, greaterThan(0), reason: crop.id);
        expect(crop.emittersPerPlant, greaterThanOrEqualTo(1), reason: crop.id);
      }
    });

    test('كل المجموعات ممثلة ولها اسم عربي', () {
      for (final group in CropGroup.values) {
        expect(group.label, isNotEmpty);
        expect(CropProfile.all.where((c) => c.group == group), isNotEmpty,
            reason: group.name);
      }
    });

    test('Kc بيتغيّر بمرحلة النمو', () {
      final wheat = CropProfile.byId('wheat')!;
      expect(wheat.kcFor(IrrigationGrowthStage.initial), wheat.kcInitial);
      expect(wheat.kcFor(IrrigationGrowthStage.midSeason), wheat.kcMidSeason);
      expect(wheat.kcFor(IrrigationGrowthStage.lateSeason), wheat.kcLateSeason);
      expect(wheat.kcMidSeason, greaterThan(wheat.kcInitial));
    });

    test('البحث بالاسم يتجاهل التشكيل والهمزات', () {
      expect(CropProfile.search('طماط').map((c) => c.id), contains('tomato'));
      expect(CropProfile.search('ارز').map((c) => c.id), contains('rice'));
      expect(CropProfile.search('').length, CropProfile.all.length);
      expect(CropProfile.search('محصول غير موجود'), isEmpty);
      expect(CropProfile.byId('غير-موجود'), isNull);
    });

    test('يوجد خيار «محصول آخر» للمحاصيل غير المدرجة', () {
      final manual = CropProfile.byId(CropProfile.manualId);
      expect(manual, isNotNull);
      expect(manual!.isManual, isTrue);
      expect(manual.nameAr, contains('آخر'));
      expect(CropProfile.byId('wheat')!.isManual, isFalse);
      // قيم افتراضية معقولة يستخدمها المستخدم كنقطة بداية.
      expect(manual.kcMidSeason, greaterThan(0));
      expect(manual.rootDepthM, greaterThan(0));
    });
  });

  group('أنواع التربة', () {
    test('لكل تربة تسرب ومخزون مياه موجبين', () {
      expect(SoilProfile.all.length, greaterThanOrEqualTo(6));
      for (final soil in SoilProfile.all) {
        expect(soil.nameAr, isNotEmpty);
        expect(soil.infiltrationMmH, greaterThan(0));
        expect(soil.availableWaterMmPerM, greaterThan(0));
      }
    });

    test('التربة الرملية تسرب أسرع وتحتفظ بمياه أقل من الطينية', () {
      final sand = SoilProfile.byId('sand')!;
      final clay = SoilProfile.byId('clay')!;
      expect(sand.infiltrationMmH, greaterThan(clay.infiltrationMmH));
      expect(sand.availableWaterMmPerM, lessThan(clay.availableWaterMmPerM));
      expect(SoilProfile.byId('nope'), isNull);
    });
  });

  group('الفترة المقترحة بين الريات', () {
    test('محسوبة من مخزون التربة وعمق الجذور والاحتياج', () {
      final days = IrrigationAgronomy.recommendedIntervalDays(
        crop: CropProfile.byId('tomato')!,
        soil: SoilProfile.byId('loam')!,
        etcMmDay: 5.75,
        efficiency: 0.9,
      );
      // (160 × 1.0 × 0.5) ÷ (5.75 ÷ 0.9) = 12.5 يوم
      expect(days, closeTo(12.5, 0.05));
    });

    test('التربة الرملية تعطي ريّات أقرب من الطينية', () {
      final sand = IrrigationAgronomy.recommendedIntervalDays(
        crop: CropProfile.byId('tomato')!,
        soil: SoilProfile.byId('sand')!,
        etcMmDay: 5.75,
        efficiency: 0.9,
      );
      final clay = IrrigationAgronomy.recommendedIntervalDays(
        crop: CropProfile.byId('tomato')!,
        soil: SoilProfile.byId('clay')!,
        etcMmDay: 5.75,
        efficiency: 0.9,
      );
      expect(sand!, lessThan(clay!));
    });

    test('الحد الأدنى يوم واحد والأقصى 21 يومًا', () {
      final short = IrrigationAgronomy.recommendedIntervalDays(
        crop: CropProfile.byId('strawberry')!,
        soil: SoilProfile.byId('sand')!,
        etcMmDay: 40,
        efficiency: 0.9,
      );
      expect(short, 1.0);

      final long = IrrigationAgronomy.recommendedIntervalDays(
        crop: CropProfile.byId('alfalfa')!,
        soil: SoilProfile.byId('clay')!,
        etcMmDay: 0.5,
        efficiency: 1,
      );
      expect(long, IrrigationAgronomy.maxIntervalDays);
    });

    test('تعمل بعمق جذور يكتبه المستخدم للمحصول اليدوي', () {
      final soil = SoilProfile.byId('loam')!;
      final days = IrrigationAgronomy.intervalDaysForRootDepth(
        rootDepthM: 0.5,
        soil: soil,
        etcMmDay: 5.75,
        efficiency: 0.9,
      );
      // (160 × 0.5 × 0.5) ÷ (5.75 ÷ 0.9) = 6.3 يوم
      expect(days, closeTo(6.3, 0.05));

      expect(
          IrrigationAgronomy.intervalDaysForRootDepth(
              rootDepthM: 0, soil: soil, etcMmDay: 5.75, efficiency: 0.9),
          isNull);
      expect(
          IrrigationAgronomy.intervalDaysForRootDepth(
              rootDepthM: -1, soil: soil, etcMmDay: 5.75, efficiency: 0.9),
          isNull);
      // نفس النتيجة اللي بيعطيها الكتالوج لما المحصول معروف.
      expect(
          IrrigationAgronomy.intervalDaysForRootDepth(
            rootDepthM: CropProfile.byId('tomato')!.rootDepthM,
            soil: soil,
            etcMmDay: 5.75,
            efficiency: 0.9,
          ),
          IrrigationAgronomy.recommendedIntervalDays(
            crop: CropProfile.byId('tomato')!,
            soil: soil,
            etcMmDay: 5.75,
            efficiency: 0.9,
          ));
    });

    test('مدخلات غير صالحة ترجع null', () {
      final crop = CropProfile.byId('tomato')!;
      final soil = SoilProfile.byId('loam')!;
      expect(
          IrrigationAgronomy.recommendedIntervalDays(
              crop: crop, soil: soil, etcMmDay: 0, efficiency: 0.9),
          isNull);
      expect(
          IrrigationAgronomy.recommendedIntervalDays(
              crop: crop, soil: soil, etcMmDay: 5, efficiency: 0),
          isNull);
      expect(
          IrrigationAgronomy.recommendedIntervalDays(
              crop: crop, soil: soil, etcMmDay: 5, efficiency: 1.5),
          isNull);
      expect(
          IrrigationAgronomy.recommendedIntervalDays(
              crop: crop,
              soil: soil,
              etcMmDay: 5,
              efficiency: 0.9,
              depletionFraction: 0),
          isNull);
    });
  });

  group('حد المساحة', () {
    test('يدعم لحد 1000 فدان', () {
      expect(IrrigationAgronomy.maxAreaFeddan, 1000);
      expect(IrrigationAgronomy.maxAreaM2, 1000 * 4200);
      expect(IrrigationAgronomy.isAreaSupported(4200), isTrue);
      expect(IrrigationAgronomy.isAreaSupported(1000 * 4200), isTrue);
      expect(IrrigationAgronomy.isAreaSupported(1001 * 4200), isFalse);
      expect(IrrigationAgronomy.isAreaSupported(0), isFalse);
      expect(IrrigationAgronomy.isAreaSupported(-5), isFalse);
      expect(IrrigationAgronomy.isAreaSupported(double.nan), isFalse);
    });

    test('نص الحد يوضح الوحدة', () {
      expect(IrrigationAgronomy.maxAreaLabel('فدان'), '1000 فدان');
      expect(IrrigationAgronomy.maxAreaLabel('هكتار'), '420 هكتار');
    });
  });

  group('شاشة الحاسبة بالنموذج المبسّط', () {
    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: IrrigationCalculatorScreen()),
      );
      await tester.pumpAndSettle();
    }

    Future<void> scrollTo(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    Future<void> calculate(WidgetTester tester) async {
      await scrollTo(tester, find.text('احسب'));
      await tester.tap(find.text('احسب'));
      await tester.pumpAndSettle();
    }

    testWidgets('تختار المحصول والتربة وتحسب لمساحة 1000 فدان',
        (tester) async {
      await pumpScreen(tester);

      expect(find.text('المحصول والتربة'), findsOneWidget);
      expect(find.text('نوع التربة'), findsOneWidget);

      // اختيار محصول من القائمة.
      await tester.tap(find.text('المحصول'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قمح').last);
      await tester.pumpAndSettle();
      expect(find.text('قمح'), findsOneWidget);

      // اختيار نوع التربة.
      await tester.tap(find.text('نوع التربة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('طميية').last);
      await tester.pumpAndSettle();

      // أكبر مساحة مدعومة.
      await tester.tap(find.widgetWithText(ActionChip, '1000'));
      await tester.pumpAndSettle();

      await calculate(tester);

      await scrollTo(tester, find.text('تصميم التنقيط'));
      expect(find.text('تصميم التنقيط'), findsOneWidget);
      expect(find.textContaining('قمح'), findsWidgets);
    });

    testWidgets('ترفض مساحة أكبر من 1000 فدان', (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).first, '2000');
      await calculate(tester);

      expect(find.textContaining('أقصى مساحة تدعمها الحاسبة'), findsOneWidget);
    });

    testWidgets('تحذّر لو مقاس الأرض أكبر من قدرة الشبكة على التسرب',
        (tester) async {
      await pumpScreen(tester);

      // نظام الرش مع تربة طينية ثقيلة.
      await tester.tap(find.text('رش'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نوع التربة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('طينية ثقيلة').last);
      await tester.pumpAndSettle();

      await calculate(tester);

      await scrollTo(tester, find.text('تصميم الرش'));
      expect(find.text('تصميم الرش'), findsOneWidget);
      expect(find.textContaining('جريان سطحي'), findsWidgets);
    });

    testWidgets('اختيار «محصول آخر» يفتح إدخال البيانات يدويًا',
        (tester) async {
      await pumpScreen(tester);

      // حقل عمق الجذور مخفي لحد ما يختار المستخدم «محصول آخر».
      expect(find.text('عمق الجذور'), findsNothing);

      await tester.tap(find.text('المحصول'));
      await tester.pumpAndSettle();

      // خيار «محصول آخر» آخر القائمة فبننزل لقاعها قبل الاختيار.
      final menuState =
          tester.state<ScrollableState>(find.byType(Scrollable).last);
      menuState.position.jumpTo(menuState.position.maxScrollExtent);
      await tester.pumpAndSettle();

      final manualItem = find.text('محصول آخر (قيم يدوية)').last;
      await tester.tap(manualItem);
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text('عمق الجذور'));
      expect(find.text('عمق الجذور'), findsOneWidget);
      expect(find.textContaining('محصول آخر: اكتب معامل المحصول'), findsOneWidget);
    });
  });
}
