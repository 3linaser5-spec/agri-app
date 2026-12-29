import 'dart:math' as math;

import 'dxf_export.dart' show DxfBuilder;
import 'site_plan_dxf.dart';

/// نقطة نبات بإحداثياتها في نفس نظام إحداثيات حدود الأرض.
class PlantPoint {
  final int id;
  final SitePoint position;
  final int lateralIndex;
  final int blockIndex;

  const PlantPoint({
    required this.id,
    required this.position,
    required this.lateralIndex,
    required this.blockIndex,
  });
}

/// خط فرعي (خرطوم تنقيط) داخل حدود الأرض مع نباتاته.
class LateralRun {
  final SitePoint start;
  final SitePoint end;
  final SitePoint connection;
  final int blockIndex;
  final List<PlantPoint> plants;

  const LateralRun({
    required this.start,
    required this.end,
    required this.connection,
    required this.blockIndex,
    required this.plants,
  });

  double get lengthM => _distance(start, end);
}

/// خط سبماين يغذي صفًا من الخطوط الفرعية داخل قطاع.
class SubMainRun {
  final SitePoint start;
  final SitePoint end;
  final SitePoint valve;
  final int blockIndex;

  const SubMainRun({
    required this.start,
    required this.end,
    required this.valve,
    required this.blockIndex,
  });

  double get lengthM => _distance(start, end);
}

/// تقسيم شبكة التنقيط على حدود الأرض من الرفع المساحي:
/// خط رئيسي، ثم سبماين لكل قطاع، ثم خطوط فرعية (خراطيم) داخل المضلع، ثم
/// إحداثيات كل نبات. الاتجاه الافتراضي: الخراطيم على المحور الأقصر للمضلع
/// (لتقليل أطول خط فرعي)، والخطوط موزعة على المحور الأطول.
class SiteIrrigationLayout {
  final List<SitePoint> boundary;
  final double areaM2;
  final SitePoint waterSource;
  final double rotationDegrees;
  final double rowSpacingM;
  final double plantSpacingM;
  final int emittersPerPlant;
  final int blockCount;
  final double maxLateralLengthM;
  final double totalLateralLengthM;
  final double maxSubMainLengthM;
  final double totalSubMainLengthM;
  final List<(SitePoint, SitePoint)> mainSegments;
  final List<SubMainRun> subMains;
  final List<LateralRun> laterals;
  final List<PlantPoint> plants;
  final List<SitePoint> valves;

  const SiteIrrigationLayout({
    required this.boundary,
    required this.areaM2,
    required this.waterSource,
    required this.rotationDegrees,
    required this.rowSpacingM,
    required this.plantSpacingM,
    required this.emittersPerPlant,
    required this.blockCount,
    required this.maxLateralLengthM,
    required this.totalLateralLengthM,
    required this.maxSubMainLengthM,
    required this.totalSubMainLengthM,
    required this.mainSegments,
    required this.subMains,
    required this.laterals,
    required this.plants,
    required this.valves,
  });

  int get lateralCount => laterals.length;
  int get plantCount => plants.length;
  double get totalMainLengthM =>
      mainSegments.fold<double>(0, (sum, s) => sum + _distance(s.$1, s.$2));

  /// إحداثيات كل النباتات بصيغة CSV (رقم النبات، X، Y، القطاع، الخط).
  String toCsv() {
    final out = StringBuffer('plant_id,x_m,y_m,sector,lateral\r\n');
    for (final p in plants) {
      out.write('${p.id},${DxfBuilder.fmt(p.position.x, 3)},'
          '${DxfBuilder.fmt(p.position.y, 3)},${blockLabel(p.blockIndex)},'
          'L${(p.lateralIndex + 1).toString().padLeft(4, '0')}\r\n');
    }
    return out.toString();
  }

  static String blockLabel(int blockIndex) =>
      'D-V${(blockIndex + 1).toString().padLeft(2, '0')}';

  /// يبني التخطيط من حدود الأرض. يرمي ArgumentError لو المدخلات غير صالحة.
  static SiteIrrigationLayout plan({
    required List<SitePoint> boundary,
    required double rowSpacingM,
    required double plantSpacingM,
    int emittersPerPlant = 1,
    int sectors = 1,
    SitePoint? waterSource,
    double pumpDistanceM = 200,
    double? rotationOverrideDegrees,
  }) {
    if (!rowSpacingM.isFinite || rowSpacingM <= 0) {
      throw ArgumentError.value(
          rowSpacingM, 'rowSpacingM', 'المسافة بين الخطوط لازم تكون أكبر من صفر');
    }
    if (!plantSpacingM.isFinite || plantSpacingM <= 0) {
      throw ArgumentError.value(
          plantSpacingM, 'plantSpacingM', 'المسافة بين النباتات لازم تكون أكبر من صفر');
    }
    if (emittersPerPlant < 1) {
      throw ArgumentError.value(
          emittersPerPlant, 'emittersPerPlant', 'عدد النقاطات لازم يكون 1 على الأقل');
    }
    if (sectors < 1) {
      throw ArgumentError.value(sectors, 'sectors', 'عدد القطاعات لازم يكون 1 على الأقل');
    }
    if (!pumpDistanceM.isFinite || pumpDistanceM <= 0) {
      throw ArgumentError.value(
          pumpDistanceM, 'pumpDistanceM', 'بعد المضخة عن الحقل لازم يكون أكبر من صفر');
    }
    final pts = _clean(boundary);
    if (pts.length < 3) {
      throw ArgumentError.value(
          boundary.length, 'boundary', 'حدود الأرض لازم تكون 3 نقاط على الأقل');
    }
    final area = SitePlanDxf.polygonAreaM2(pts);
    if (!area.isFinite || area <= 1e-6) {
      throw ArgumentError.value(area, 'boundary', 'حدود الأرض مساحتها صفر');
    }
    for (final p in pts) {
      if (!p.x.isFinite || !p.y.isFinite) {
        throw ArgumentError.value(p, 'boundary', 'إحداثيات الحدود غير صالحة');
      }
    }
    if (waterSource != null &&
        (!waterSource.x.isFinite || !waterSource.y.isFinite)) {
      throw ArgumentError.value(waterSource, 'waterSource', 'إحداثيات مصدر المياه غير صالحة');
    }
    if (rotationOverrideDegrees != null &&
        !rotationOverrideDegrees.isFinite) {
      throw ArgumentError.value(
          rotationOverrideDegrees, 'rotationOverrideDegrees', 'زاوية الدوران غير صالحة');
    }

    // المحور الأقصر (u) للخراطيم، والمحور الأطول (v) لتوزيع الخطوط.
    final rotationRad = rotationOverrideDegrees != null
        ? rotationOverrideDegrees * math.pi / 180
        : _shortAxisAngle(pts);
    final cosA = math.cos(rotationRad);
    final sinA = math.sin(rotationRad);
    var cx = 0.0;
    var cy = 0.0;
    for (final p in pts) {
      cx += p.x;
      cy += p.y;
    }
    cx /= pts.length;
    cy /= pts.length;
    SitePoint toUv(SitePoint p) {
      final dx = p.x - cx;
      final dy = p.y - cy;
      return SitePoint(dx * cosA + dy * sinA, -dx * sinA + dy * cosA);
    }

    SitePoint toXy(double u, double v) =>
        SitePoint(cx + u * cosA - v * sinA, cy + u * sinA + v * cosA);

    final uv = pts.map(toUv).toList();
    double uMin = uv.first.x, uMax = uv.first.x;
    double vMin = uv.first.y, vMax = uv.first.y;
    for (final p in uv) {
      if (p.x < uMin) uMin = p.x;
      if (p.x > uMax) uMax = p.x;
      if (p.y < vMin) vMin = p.y;
      if (p.y > vMax) vMax = p.y;
    }
    final vSpan = vMax - vMin;
    final rows = (vSpan / rowSpacingM + 1e-9).floor();
    if (rows < 1) {
      throw ArgumentError.value(rowSpacingM, 'rowSpacingM',
          'المسافة بين الخطوط أكبر من عرض الأرض — مفيش ولا خط فرعي داخل الحدود');
    }
    final rowStep = vSpan / rows;

    final rowItems = <({double v, List<(double, double)> intervals})>[];
    for (var k = 0; k < rows; k++) {
      final v = vMin + (k + 0.5) * rowStep;
      final intervals = _rowIntervals(uv, v);
      if (intervals.isNotEmpty) rowItems.add((v: v, intervals: intervals));
    }
    if (rowItems.isEmpty) {
      throw ArgumentError.value(rowSpacingM, 'rowSpacingM',
          'المسافة بين الخطوط أكبر من عرض الأرض — مفيش ولا خط فرعي داخل الحدود');
    }

    final uCenter = (uMin + uMax) / 2;
    final bool headAtLowU;
    if (waterSource != null) {
      headAtLowU = toUv(waterSource).x <= uCenter;
    } else {
      headAtLowU = true;
    }

    final rowCount = rowItems.length;
    final blockCount = math.min(sectors, rowCount);
    final rowsPerBlock = (rowCount / blockCount).ceil();

    // موضع الخراطيم (u) وموضع الخط الرئيسي.
    final uHeads = <double>[];
    for (var b = 0; b < blockCount; b++) {
      final first = b * rowsPerBlock;
      if (first >= rowCount) break;
      final last = math.min(rowCount, first + rowsPerBlock);
      double? head;
      for (var r = first; r < last; r++) {
        for (final interval in rowItems[r].intervals) {
          if (headAtLowU) {
            head = head == null ? interval.$1 : math.max(head, interval.$1);
          } else {
            head = head == null ? interval.$2 : math.min(head, interval.$2);
          }
        }
      }
      uHeads.add(head ?? uCenter);
    }
    if (uHeads.isEmpty) uHeads.add(uCenter);
    final headerOffset = 1.2;
    final uMain = uHeads.first + (headAtLowU ? -headerOffset : headerOffset);

    final laterals = <LateralRun>[];
    final subMains = <SubMainRun>[];
    final plants = <PlantPoint>[];
    final valves = <SitePoint>[];
    var totalLateralLength = 0.0;
    var maxLateralLength = 0.0;
    var totalSubMainLength = 0.0;
    var maxSubMainLength = 0.0;

    for (var b = 0; b < blockCount; b++) {
      final first = b * rowsPerBlock;
      if (first >= rowCount) break;
      final last = math.min(rowCount, first + rowsPerBlock);
      final uHead = uHeads[math.min(b, uHeads.length - 1)];
      final vFirst = rowItems[first].v;
      final vLast = rowItems[last - 1].v;
      final vSubStart = vFirst - rowStep * 0.25;
      final vSubEnd = vLast + rowStep * 0.25;
      final subStart = toXy(uHead, vSubStart);
      final subEnd = toXy(uHead, vSubEnd);
      final vBlockMid = (vFirst + vLast) / 2;
      final valve = toXy(uMain, vBlockMid);
      subMains.add(SubMainRun(
        start: subStart,
        end: subEnd,
        valve: valve,
        blockIndex: b,
      ));
      valves.add(valve);
      final subLen = _distance(subStart, subEnd);
      totalSubMainLength += subLen;
      if (subLen > maxSubMainLength) maxSubMainLength = subLen;

      for (var r = first; r < last; r++) {
        final item = rowItems[r];
        for (final interval in item.intervals) {
          final u1 = interval.$1;
          final u2 = interval.$2;
          final len = u2 - u1;
          if (len <= 1e-6) continue;
          final connectionU = math.min(math.max(uHead, u1), u2);
          final plantCount = math.max(1, (len / plantSpacingM + 1e-9).floor());
          final lateralIndex = laterals.length;
          final lateralPlants = <PlantPoint>[];
          for (var i = 0; i < plantCount; i++) {
            final u = u1 + (i + 0.5) * len / plantCount;
            final plant = PlantPoint(
              id: plants.length + 1,
              position: toXy(u, item.v),
              lateralIndex: lateralIndex,
              blockIndex: b,
            );
            lateralPlants.add(plant);
            plants.add(plant);
          }
          laterals.add(LateralRun(
            start: toXy(u1, item.v),
            end: toXy(u2, item.v),
            connection: toXy(connectionU, item.v),
            blockIndex: b,
            plants: lateralPlants,
          ));
          totalLateralLength += len;
          if (len > maxLateralLength) maxLateralLength = len;
        }
      }
    }

    // الخط الرئيسي: من مصدر المياه إلى الهيدر (أمام كل السبماينات).
    final vMainFirst = rowItems.first.v - rowStep * 0.5;
    final vMainLast = rowItems.last.v + rowStep * 0.5;
    final vMid = (vMainFirst + vMainLast) / 2;
    final SitePoint water;
    if (waterSource != null) {
      water = waterSource;
    } else {
      water = toXy(
        uMain + (headAtLowU ? -pumpDistanceM : pumpDistanceM),
        vMid,
      );
    }
    final waterUv = toUv(water);
    final attachV = math.min(math.max(waterUv.y, vMainFirst), vMainLast);
    final attach = toXy(uMain, attachV);
    final headerA = toXy(uMain, vMainFirst);
    final headerB = toXy(uMain, vMainLast);
    final mainSegments = <(SitePoint, SitePoint)>[];
    if (_distance(water, attach) > 1e-6) {
      mainSegments.add((water, attach));
    }
    if (_distance(attach, headerA) > 1e-6) mainSegments.add((attach, headerA));
    if (_distance(attach, headerB) > 1e-6) mainSegments.add((attach, headerB));

    var rotationDegrees = rotationRad * 180 / math.pi;
    rotationDegrees = rotationDegrees % 180;
    if (rotationDegrees < 0) rotationDegrees += 180;

    return SiteIrrigationLayout(
      boundary: List<SitePoint>.unmodifiable(pts),
      areaM2: area,
      waterSource: water,
      rotationDegrees: rotationDegrees,
      rowSpacingM: rowStep,
      plantSpacingM: plantSpacingM,
      emittersPerPlant: emittersPerPlant,
      blockCount: blockCount,
      maxLateralLengthM: maxLateralLength,
      totalLateralLengthM: totalLateralLength,
      maxSubMainLengthM: maxSubMainLength,
      totalSubMainLengthM: totalSubMainLength,
      mainSegments: List<(SitePoint, SitePoint)>.unmodifiable(mainSegments),
      subMains: List<SubMainRun>.unmodifiable(subMains),
      laterals: List<LateralRun>.unmodifiable(laterals),
      plants: List<PlantPoint>.unmodifiable(plants),
      valves: List<SitePoint>.unmodifiable(valves),
    );
  }

  static List<SitePoint> _clean(List<SitePoint> input) {
    final out = <SitePoint>[];
    for (final p in input) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      if (out.isEmpty || _distance(out.last, p) > 1e-9) out.add(p);
    }
    if (out.length > 1 && _distance(out.first, out.last) <= 1e-9) {
      out.removeLast();
    }
    return out;
  }

  /// زاوية المحور الأقصر لمستطيل الأحاطة الأصغر مساحة (بالراديان).
  static double _shortAxisAngle(List<SitePoint> pts) {
    final step = math.max(1, (pts.length / 200).ceil());
    final sample = <SitePoint>[
      for (var i = 0; i < pts.length; i += step) pts[i],
    ];
    var bestArea = double.infinity;
    var bestAngle = 0.0;
    var bestWidth = 0.0;
    var bestHeight = 0.0;
    for (var i = 0; i < sample.length; i++) {
      final a = sample[i];
      final b = sample[(i + 1) % sample.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx == 0 && dy == 0) continue;
      final angle = math.atan2(dy, dx);
      final ca = math.cos(angle);
      final sa = math.sin(angle);
      var uMin = double.infinity, uMax = -double.infinity;
      var vMin = double.infinity, vMax = -double.infinity;
      for (final p in sample) {
        final u = p.x * ca + p.y * sa;
        final v = -p.x * sa + p.y * ca;
        if (u < uMin) uMin = u;
        if (u > uMax) uMax = u;
        if (v < vMin) vMin = v;
        if (v > vMax) vMax = v;
      }
      final w = uMax - uMin;
      final h = vMax - vMin;
      final area = w * h;
      final better = area < bestArea - 1e-9 ||
          ((area - bestArea).abs() <= 1e-9 && w * h > 0 && w < bestWidth);
      if (better) {
        bestArea = area;
        bestAngle = angle;
        bestWidth = w;
        bestHeight = h;
      }
    }
    // المحور الأقصر هو اتجاه الخراطيم.
    final shortAngle = bestWidth <= bestHeight ? bestAngle : bestAngle + math.pi / 2;
    var degrees = shortAngle * 180 / math.pi;
    degrees = degrees % 180;
    if (degrees < 0) degrees += 180;
    return degrees * math.pi / 180;
  }

  /// تقاطع خط أفقي v=const مع المضلع (قاعدة even-odd) كنطاقات [u1,u2].
  static List<(double, double)> _rowIntervals(List<SitePoint> poly, double v) {
    final xs = <double>[];
    final n = poly.length;
    for (var i = 0; i < n; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % n];
      if ((a.y <= v && b.y > v) || (b.y <= v && a.y > v)) {
        final t = (v - a.y) / (b.y - a.y);
        xs.add(a.x + t * (b.x - a.x));
      }
    }
    xs.sort();
    final out = <(double, double)>[];
    for (var i = 0; i + 1 < xs.length; i += 2) {
      if (xs[i + 1] - xs[i] > 1e-6) out.add((xs[i], xs[i + 1]));
    }
    return out;
  }
}

double _distance(SitePoint a, SitePoint b) =>
    math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
