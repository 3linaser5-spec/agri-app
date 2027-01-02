import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:agri_app/screens/calculators/irrigation_calculator_screen.dart';

Future<void> _fill(WidgetTester tester, String label, String value) async {
  final field = find.ancestor(
    of: find.text(label),
    matching: find.byType(TextField),
  );
  expect(field, findsOneWidget, reason: 'field $label');
  await tester.enterText(field, value);
}

void main() {
  testWidgets('الحاسبة تكمل التخطيط من حدود الأرض وتصدّر إحداثيات النباتات',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 7000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: IrrigationCalculatorScreen()),
    );
    await tester.pumpAndSettle();

    // زر استيراد ملف الرفع المساحي موجود.
    expect(find.text('استيراد ملف الرفع المساحي (DXF/DWG)'), findsOneWidget);

    // نفس الحقول اللي ملف الرفع بيملأها.
    await _fill(tester, 'إحداثيات حدود الأرض (x,y) بالأمتار',
        '0,0; 120,0; 120,80; 0,80');
    await _fill(tester, 'شبكة المناسيب (صفوف من الأرقام)',
        '12,11.5,11; 11,10.5,10; 10,9.5,9');
    await _fill(tester, 'المسافة بين الخطوط', '1');
    await _fill(tester, 'المسافة بين النباتات', '0.5');

    final calcButton = find.text('احسب');
    await tester.ensureVisible(calcButton);
    await tester.tap(calcButton);
    await tester.pumpAndSettle();

    expect(find.text('تخطيط الشبكة من حدود الأرض'), findsOneWidget);
    expect(find.text('عدد الخطوط الفرعية (الخراطيم)'), findsOneWidget);
    expect(find.text('الخطوط الفرعية'), findsOneWidget);

    final csvButton = find.text('تصدير إحداثيات النباتات (CSV)');
    await tester.ensureVisible(csvButton);
    expect(csvButton, findsOneWidget);
  });
}
