import 'dart:math' as math;

import 'dxf_export.dart' show DxfBuilder;
import 'site_irrigation_layout.dart';
import 'site_plan_dxf.dart';

/// مخطط DXF موحد لتصميم شبكة الري على حدود الأرض من الرفع المساحي:
/// حدود وإحداثيات ومساحة صافية + كنتور/شبكة مناسيب + مصدر مياه ونقطة طاقة
/// + خط رئيسي + سبماينات ومحابس + خطوط فرعية (خراطيم) + مواقع النباتات
/// + جدول إحداثيات النباتات.
class SiteLayoutDxf {
  SiteLayoutDxf._();

  static const int maxPlantMarkers = 6000;
  static const int maxEmitterMarkers = 12000;
  static const int maxPlantTableRows = 500;

  static String build({
    required SiteIrrigationLayout layout,
    SiteElevationGrid? elevationGrid,
    double groundZ = 0,
    SitePoint? powerPoint,
    String powerType = 'electricity',
    int? mainPipeMm,
    int? subMainPipeMm,
    double? lateralPipeMm,
    double? sectorFlowM3h,
    double? pumpKw,
    double? requiredPumpHeadM,
    double? totalNetworkLossM,
    String? title,
    double? rowsInputM,
  }) {
    final boundary = layout.boundary;
    final builder = DxfBuilder();
    final minX = boundary.map((p) => p.x).reduce(math.min);
    final maxX = boundary.map((p) => p.x).reduce(math.max);
    final minY = boundary.map((p) => p.y).reduce(math.min);
    final maxY = boundary.map((p) => p.y).reduce(math.max);
    final width = maxX - minX;
    final height = maxY - minY;
    final noteHeight = math.max(0.5, math.max(width, height) / 45).toDouble();
    final power = powerPoint ?? layout.waterSource;
    final fmt = DxfBuilder.fmt;

    // الجزء المساحي: الحدود والإحداثيات والمساحة والكنتور والمياه والطاقة.
    SitePlanDxf.draw(
      builder,
      boundary: boundary,
      netAreaM2: layout.areaM2,
      elevationGrid: elevationGrid,
      groundZ: groundZ,
      waterSource: layout.waterSource,
      powerPoint: power,
      powerType: powerType,
      title: title ?? 'IRRIGATION NETWORK LAYOUT - MAIN, SUBMAIN, LATERALS, PLANTS',
      spacingNote: 'Plant spacing: ${fmt(layout.rowSpacingM)} m rows x '
          '${fmt(layout.plantSpacingM)} m plants; emitters/plant: ${layout.emittersPerPlant}',
    );

    // ───── الخط الرئيسي ─────
    for (final seg in layout.mainSegments) {
      builder.line('MAIN', 5, seg.$1.x, seg.$1.y, seg.$2.x, seg.$2.y);
    }
    if (layout.mainSegments.isNotEmpty) {
      final first = layout.mainSegments.first;
      builder.text(
        'MAIN',
        5,
        (first.$1.x + first.$2.x) / 2 + noteHeight * 0.3,
        (first.$1.y + first.$2.y) / 2 + noteHeight * 0.3,
        noteHeight * 0.5,
        'MAIN PIPE${mainPipeMm == null ? '' : ' DIA $mainPipeMm mm'}',
      );
    }

    // ───── السبماينات والمحابس ─────
    for (final sub in layout.subMains) {
      builder.line('SUBMAIN', 4, sub.start.x, sub.start.y, sub.end.x, sub.end.y);
      final valve = sub.valve;
      final valveR = math.max(0.15, noteHeight * 0.25).toDouble();
      builder.circle('VALVE', 2, valve.x, valve.y, valveR);
      builder.line('VALVE', 2, valve.x - valveR, valve.y - valveR,
          valve.x + valveR, valve.y + valveR);
      builder.line('VALVE', 2, valve.x - valveR, valve.y + valveR,
          valve.x + valveR, valve.y - valveR);
      builder.text(
        'VALVE',
        2,
        valve.x + valveR * 1.4,
        valve.y + valveR * 1.4,
        noteHeight * 0.45,
        'V${SiteIrrigationLayout.blockLabel(sub.blockIndex)}'
        '${subMainPipeMm == null ? '' : ' ${subMainPipeMm}mm'}',
      );
    }

    // ───── الخطوط الفرعية (الخراطيم) والنباتات ─────
    final drawPlants = layout.plants.length <= maxPlantMarkers;
    final drawEmitters = layout.emittersPerPlant > 1 &&
        layout.plants.length * layout.emittersPerPlant <= maxEmitterMarkers;
    final plantR = math.max(
      0.05,
      math.min(layout.rowSpacingM * 0.15, layout.plantSpacingM * 0.25),
    ).clamp(0.05, 0.4).toDouble();
    final emitterR = math.max(0.03, plantR * 0.45).toDouble();
    final emitterGap = math.max(0.08, layout.plantSpacingM * 0.25);

    for (final lateral in layout.laterals) {
      builder.line('LATERAL', 3, lateral.start.x, lateral.start.y,
          lateral.end.x, lateral.end.y);
      final dx = lateral.end.x - lateral.start.x;
      final dy = lateral.end.y - lateral.start.y;
      final len = math.sqrt(dx * dx + dy * dy);
      final px = len > 0 ? -dy / len : 0.0;
      final py = len > 0 ? dx / len : 0.0;
      if (drawPlants) {
        for (final plant in lateral.plants) {
          builder.circle(
              'PLANT', 1, plant.position.x, plant.position.y, plantR);
          if (drawEmitters) {
            for (var e = 0; e < layout.emittersPerPlant; e++) {
              final offset =
                  (e - (layout.emittersPerPlant - 1) / 2) * emitterGap;
              builder.circle('EMITTER', 6, plant.position.x + px * offset,
                  plant.position.y + py * offset, emitterR);
            }
          }
        }
      }
    }

    // ───── جدول إحداثيات النباتات أسفل حدود الأرض ─────
    final tableText = noteHeight * 0.55;
    final rowH = tableText * 1.7;
    final tableRows = math.min(layout.plants.length, maxPlantTableRows);
    final totalH = rowH * (tableRows + 1);
    final tableY = minY - noteHeight * 2.2;
    final rows = <List<String>>[
      for (var i = 0; i < tableRows; i++)
        <String>[
          'P${layout.plants[i].id}',
          fmt(layout.plants[i].position.x, 3),
          fmt(layout.plants[i].position.y, 3),
          SiteIrrigationLayout.blockLabel(layout.plants[i].blockIndex),
          'L${(layout.plants[i].lateralIndex + 1).toString().padLeft(4, '0')}',
        ],
    ];
    builder.text(
      'PLANT_COORDS',
      7,
      minX,
      tableY + tableText * 0.5,
      tableText,
      'PLANT COORDINATES (m): $tableRows of ${layout.plants.length} plants'
      '${tableRows < layout.plants.length ? ' - full list in CSV export' : ''}',
    );
    SitePlanDxf.table(
      builder,
      layer: 'PLANT_COORDS',
      color: 7,
      x: minX,
      y: tableY,
      textHeight: tableText,
      headers: const <String>['ID', 'X (m)', 'Y (m)', 'SECTOR', 'LATERAL'],
      rows: rows,
    );

    // ───── ملخص التخطيط أسفل الجدول ─────
    final summary = <String>[
      'Layout rotation: ${fmt(layout.rotationDegrees, 1)} deg; actual row spacing: '
          '${fmt(layout.rowSpacingM)} m',
      if (rowsInputM != null) 'Requested row spacing: ${fmt(rowsInputM)} m',
      'Laterals (hoses): ${layout.lateralCount}; total length: '
          '${fmt(layout.totalLateralLengthM, 1)} m; longest: ${fmt(layout.maxLateralLengthM, 1)} m'
          '${lateralPipeMm == null ? '' : '; dia ${fmt(lateralPipeMm)} mm'}',
      'Submains: ${layout.subMains.length}; longest: ${fmt(layout.maxSubMainLengthM, 1)} m'
          '${subMainPipeMm == null ? '' : '; dia $subMainPipeMm mm'}',
      'Main pipe: ${fmt(layout.totalMainLengthM, 1)} m'
          '${mainPipeMm == null ? '' : '; dia $mainPipeMm mm'}',
      'Plants: ${layout.plants.length}; emitters/plant: ${layout.emittersPerPlant}; '
          'total emitters: ${layout.plants.length * layout.emittersPerPlant}',
      if (sectorFlowM3h != null)
        'Sector flow: ${fmt(sectorFlowM3h)} m3/h',
      if (pumpKw != null) 'Pump motor: ${fmt(pumpKw)} kW',
      if (requiredPumpHeadM != null)
        'Required pump head: ${fmt(requiredPumpHeadM)} m',
      if (totalNetworkLossM != null)
        'Network loss: ${fmt(totalNetworkLossM)} m',
      if (!drawPlants) 'Plant symbols omitted: drawing limit exceeded (see table/CSV)',
      if (drawPlants && !drawEmitters && layout.emittersPerPlant > 1)
        'Emitter symbols omitted: drawing limit exceeded',
      'Plant coordinates also exported as CSV: plant_id, x_m, y_m, sector, lateral',
      'DXF R12 ASCII in meters; open in AutoCAD and save as DWG',
    ];
    var y = tableY - totalH - noteHeight * 2.0;
    for (final line in summary) {
      builder.text('LAYOUT_NOTES', 7, minX, y, noteHeight * 0.55, line);
      y -= noteHeight * 1.5;
    }

    return builder.build();
  }
}
