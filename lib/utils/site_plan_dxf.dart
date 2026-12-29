import 'dart:math' as math;

import 'dxf_export.dart' show DxfBuilder;

/// نقطة في إحداثيات الموقع المحلية (بالمتر).
class SitePoint {
  final double x;
  final double y;
  const SitePoint(this.x, this.y);
}

/// شبكة مناسيب مستطيلة: الصف الأول أعلى الشبكة (أقصى Y).
class SiteElevationGrid {
  final List<List<double>> rows;

  SiteElevationGrid(List<List<double>> rows)
      : rows = List<List<double>>.unmodifiable(
          rows.map((row) => List<double>.unmodifiable(row)),
        );

  int get rowCount => rows.length;
  int get colCount => rows.isEmpty ? 0 : rows.first.length;

  double get minZ =>
      rows.expand((row) => row).reduce((a, b) => a < b ? a : b);
  double get maxZ =>
      rows.expand((row) => row).reduce((a, b) => a > b ? a : b);
}

/// إحصائيات الميل المستخرجة من شبكة المناسيب.
class SiteSlopeStats {
  final double averagePercent;
  final double maxPercent;
  final double highM;
  final double lowM;

  /// اتجاه الهبوط بالدرجات من محور X الموجب (0 = شرق، 90 = شمال).
  final double downhillDegrees;

  const SiteSlopeStats({
    required this.averagePercent,
    required this.maxPercent,
    required this.highM,
    required this.lowM,
    required this.downhillDegrees,
  });

  bool get isFlat => averagePercent.abs() < 1e-6 && maxPercent.abs() < 1e-6;
}

/// مخطط موقع بصيغة DXF R12 ASCII (يفتح في AutoCAD ويُحفظ منه بصيغة DWG).
///
/// يحتوي على: حدود الأرض وإحداثيات نقاطها ومساحتها الصافية، وشبكة مناسيب
/// وخطوط كنتورية واتجاه الميل، وموقع مصدر المياه ونقطة الكهرباء أو الطاقة
/// الشمسية. كل الإحداثيات بالمتر في نظام محلي واحد.
class SitePlanDxf {
  SitePlanDxf._();

  static const _boundaryLayer = 'SITE_BOUNDARY';
  static const _coordsLayer = 'BOUNDARY_COORDS';
  static const _gridLayer = 'ELEV_GRID';
  static const _gridLabelsLayer = 'ELEV_LABELS';
  static const _contourLayer = 'CONTOUR';
  static const _slopeLayer = 'SLOPE';
  static const _waterLayer = 'WATER_SOURCE';
  static const _powerLayer = 'POWER_SOURCE';
  static const _notesLayer = 'NOTES';

  static final RegExp _number = RegExp(r'-?\d+(?:\.\d+)?');

  /// يحلل إحداثيات حدود الأرض: `x,y; x,y; ...` بالأمتار. يرجع null لو النص فاضي.
  static List<SitePoint>? parseBoundary(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final points = <SitePoint>[];
    for (final raw in trimmed.split(RegExp(r'[;\n]+'))) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      final cleaned = part.replaceAll(RegExp(r'[()\[\]]'), ' ');
      final matches = _number.allMatches(cleaned).toList();
      final leftover = cleaned
          .replaceAll(_number, '')
          .replaceAll(RegExp(r'[,\s]+'), '');
      if (matches.length != 2 || leftover.isNotEmpty) {
        throw const FormatException(
            'اكتب حدود الأرض بالشكل: x,y; x,y; ... مثال: 0,0; 120,0; 120,80; 0,80');
      }
      points.add(SitePoint(
        double.parse(matches[0].group(0)!),
        double.parse(matches[1].group(0)!),
      ));
    }
    if (points.length < 3) {
      throw const FormatException('حدود الأرض لازم تكون 3 نقاط على الأقل');
    }
    if (polygonAreaM2(points) <= 1e-9) {
      throw const FormatException('إحداثيات الحدود مساحتها صفر — راجع النقاط');
    }
    return points;
  }

  /// يحلل نقطة واحدة `x,y`. يرجع null لو النص فاضي.
  static SitePoint? parsePoint(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final cleaned = trimmed.replaceAll(RegExp(r'[()\[\]]'), ' ');
    final matches = _number.allMatches(cleaned).toList();
    final leftover = cleaned
        .replaceAll(_number, '')
        .replaceAll(RegExp(r'[,\s]+'), '');
    if (matches.length != 2 || leftover.isNotEmpty) {
      throw const FormatException('اكتب النقطة بالشكل: x,y بالأمتار');
    }
    return SitePoint(
      double.parse(matches[0].group(0)!),
      double.parse(matches[1].group(0)!),
    );
  }

  /// يحلل شبكة المناسيب: صفوف مفصولة بفاصلة منقوطة أو سطر جديد، والقيم
  /// داخلها بفاصلة أو مسافة. مثال: `12,11.5,11; 11,10.5,10; 10,9.5,9`.
  static SiteElevationGrid? parseElevationGrid(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final rows = <List<double>>[];
    for (final rawRow in trimmed.split(RegExp(r'[;\n]+'))) {
      final rowText = rawRow.trim();
      if (rowText.isEmpty) continue;
      final cells = rowText.split(RegExp(r'[,\s]+')).where((e) => e.isNotEmpty);
      final row = <double>[];
      for (final cell in cells) {
        final value = double.tryParse(cell);
        if (value == null || !value.isFinite) {
          throw FormatException('شبكة المناسيب: القيمة «$cell» غير صالحة');
        }
        row.add(value);
      }
      rows.add(row);
    }
    if (rows.length < 2 || rows.first.length < 2) {
      throw const FormatException(
          'شبكة المناسيب لازم صفين وعمودين على الأقل، مثال: 12,11; 11,10');
    }
    final cols = rows.first.length;
    if (rows.any((row) => row.length != cols)) {
      throw const FormatException('كل صفوف شبكة المناسيب لازم نفس عدد الأرقام');
    }
    if (rows.length > 100 || cols > 100) {
      throw const FormatException('شبكة المناسيب كبيرة جدًا (الحد 100×100)');
    }
    return SiteElevationGrid(rows);
  }

  /// المساحة الصافية للمضلع (م²) بطريقة Shoelace.
  static double polygonAreaM2(List<SitePoint> points) {
    if (points.length < 3) return 0;
    var sum = 0.0;
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum.abs() / 2;
  }

  /// يحسب متوسط وأقصى ميل واتجاه الهبوط من شبكة المناسيب.
  static SiteSlopeStats slopeStats(
    SiteElevationGrid grid, {
    required double widthM,
    required double heightM,
  }) {
    final rows = grid.rowCount;
    final cols = grid.colCount;
    final dx = widthM / (cols - 1);
    final dy = heightM / (rows - 1);
    var sumSlope = 0.0;
    var maxSlope = 0.0;
    var sumGx = 0.0;
    var sumGy = 0.0;
    var cells = 0;
    for (var i = 0; i < rows - 1; i++) {
      for (var j = 0; j < cols - 1; j++) {
        final ztl = grid.rows[i][j];
        final ztr = grid.rows[i][j + 1];
        final zbl = grid.rows[i + 1][j];
        final zbr = grid.rows[i + 1][j + 1];
        final gx = ((ztr + zbr) - (ztl + zbl)) / (2 * dx);
        final gy = ((ztl + ztr) - (zbl + zbr)) / (2 * dy);
        final slope = math.sqrt(gx * gx + gy * gy);
        sumSlope += slope;
        if (slope > maxSlope) maxSlope = slope;
        sumGx += gx;
        sumGy += gy;
        cells++;
      }
    }
    final avg = cells == 0 ? 0.0 : sumSlope / cells;
    final angle = cells == 0
        ? 0.0
        : math.atan2(-sumGy, -sumGx) * 180 / math.pi;
    return SiteSlopeStats(
      averagePercent: avg * 100,
      maxPercent: maxSlope * 100,
      highM: grid.maxZ,
      lowM: grid.minZ,
      downhillDegrees: angle,
    );
  }

  /// يبني مخطط الموقع كاملًا. لو مفيش شبكة مناسيب يفترض سطح مستوٍ عند
  /// `groundZ` ويكتب ملاحظة بذلك.
  static String build({
    required List<SitePoint> boundary,
    required double netAreaM2,
    SiteElevationGrid? elevationGrid,
    double groundZ = 0,
    required SitePoint waterSource,
    required SitePoint powerPoint,
    String powerType = 'electricity',
    String? title,
    String? spacingNote,
  }) {
    if (boundary.length < 3) {
      throw ArgumentError.value(boundary.length, 'boundary', 'الحدود لازم 3 نقاط على الأقل');
    }
    if (!netAreaM2.isFinite || netAreaM2 <= 0) {
      throw ArgumentError.value(netAreaM2, 'netAreaM2', 'المساحة لازم تكون أكبر من صفر');
    }
    if (!groundZ.isFinite) {
      throw ArgumentError.value(groundZ, 'groundZ', 'منسوب الأرض لازم يكون رقمًا محدودًا');
    }
    for (final p in boundary) {
      if (!p.x.isFinite || !p.y.isFinite) {
        throw ArgumentError.value(p, 'boundary', 'إحداثيات الحدود لازم تكون أرقامًا محدودة');
      }
    }
    if (!waterSource.x.isFinite || !waterSource.y.isFinite) {
      throw ArgumentError.value(waterSource, 'waterSource', 'إحداثيات مصدر المياه غير صالحة');
    }
    if (!powerPoint.x.isFinite || !powerPoint.y.isFinite) {
      throw ArgumentError.value(powerPoint, 'powerPoint', 'إحداثيات نقطة الطاقة غير صالحة');
    }
    final builder = DxfBuilder();
    draw(
      builder,
      boundary: boundary,
      netAreaM2: netAreaM2,
      elevationGrid: elevationGrid,
      groundZ: groundZ,
      waterSource: waterSource,
      powerPoint: powerPoint,
      powerType: powerType,
      title: title,
      spacingNote: spacingNote,
    );
    return builder.build();
  }

  /// يرسم محتوى مخطط الموقع على منشئ DXF موجود (يستخدمه مخطط الشبكة الموحد).
  static void draw(
    DxfBuilder builder, {
    required List<SitePoint> boundary,
    required double netAreaM2,
    SiteElevationGrid? elevationGrid,
    double groundZ = 0,
    required SitePoint waterSource,
    required SitePoint powerPoint,
    String powerType = 'electricity',
    String? title,
    String? spacingNote,
  }) {
    final grid = elevationGrid ?? SiteElevationGrid(<List<double>>[
      <double>[groundZ, groundZ],
      <double>[groundZ, groundZ],
    ]);
    final flatAssumed = elevationGrid == null;

    final minX = boundary.map((p) => p.x).reduce(math.min);
    final maxX = boundary.map((p) => p.x).reduce(math.max);
    final minY = boundary.map((p) => p.y).reduce(math.min);
    final maxY = boundary.map((p) => p.y).reduce(math.max);
    final width = maxX - minX;
    final height = maxY - minY;
    if (width <= 0 || height <= 0) {
      throw ArgumentError('حدود الأرض لازم يكون لها عرض وطول أكبر من صفر');
    }
    final noteHeight = math.max(0.5, math.max(width, height) / 45).toDouble();

    // ───── حدود الأرض وإحداثياتها ─────
    for (var i = 0; i < boundary.length; i++) {
      final a = boundary[i];
      final b = boundary[(i + 1) % boundary.length];
      builder.line(_boundaryLayer, 5, a.x, a.y, b.x, b.y);
    }
    for (var i = 0; i < boundary.length; i++) {
      final p = boundary[i];
      final marker = math.max(0.1, noteHeight * 0.22).toDouble();
      builder.circle(_boundaryLayer, 5, p.x, p.y, marker);
      builder.text(
        _coordsLayer,
        6,
        p.x + marker * 1.4,
        p.y + marker * 1.4,
        noteHeight * 0.5,
        'P${i + 1} (${DxfBuilder.fmt(p.x)}, ${DxfBuilder.fmt(p.y)})',
      );
    }

    // جدول إحداثيات الحدود على يمين الرسم.
    final tableX = maxX + math.max(noteHeight * 8, width * 0.22);
    final tableText = noteHeight * 0.55;
    final tableRows = <List<String>>[
      for (var i = 0; i < boundary.length; i++)
        <String>[
          'P${i + 1}',
          DxfBuilder.fmt(boundary[i].x),
          DxfBuilder.fmt(boundary[i].y),
        ],
    ];
    builder.text(_coordsLayer, 6, tableX, maxY + noteHeight * 0.4, noteHeight * 0.7,
        'BOUNDARY COORDINATES (m)');
    table(
      builder,
      layer: _coordsLayer,
      color: 6,
      x: tableX,
      y: maxY,
      textHeight: tableText,
      headers: const <String>['POINT', 'X (m)', 'Y (m)'],
      rows: tableRows,
    );

    // ───── شبكة المناسيب والكنتور والميل ─────
    final rows = grid.rowCount;
    final cols = grid.colCount;
    final dx = width / (cols - 1);
    final dy = height / (rows - 1);
    double gx(int row, int col) => minX + col * dx;
    double gy(int row) => maxY - row * dy;

    for (var r = 0; r < rows; r++) {
      builder.line(_gridLayer, 8, minX, gy(r), maxX, gy(r));
    }
    for (var c = 0; c < cols; c++) {
      builder.line(_gridLayer, 8, gx(0, c), minY, gx(0, c), maxY);
    }
    final drawLabels = rows * cols <= 400;
    final gridMarker = math.max(0.04, noteHeight * 0.09).toDouble();
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final x = gx(r, c);
        final y = gy(r);
        builder.circle(_gridLayer, 8, x, y, gridMarker);
        if (drawLabels) {
          builder.text(
            _gridLabelsLayer,
            7,
            x + gridMarker * 1.6,
            y + gridMarker * 1.6,
            noteHeight * 0.4,
            DxfBuilder.fmt(grid.rows[r][c], 2),
          );
        }
      }
    }

    final minZ = grid.minZ;
    final maxZ = grid.maxZ;
    final range = maxZ - minZ;
    var contourCount = 0;
    if (!flatAssumed && range > 1e-6) {
      final step = _niceStep(range / 8);
      final first = (minZ / step).ceil() * step;
      var level = first;
      var levels = 0;
      while (level < maxZ - 1e-9 && levels < 25) {
        final segments = _marchingSquares(
          grid,
          level,
          minX: minX,
          maxY: maxY,
          dx: dx,
          dy: dy,
        );
        for (final seg in segments) {
          if (contourCount >= 4000) break;
          builder.line(_contourLayer, 1, seg.$1.x, seg.$1.y, seg.$2.x, seg.$2.y);
          contourCount++;
        }
        builder.text(
          _contourLayer,
          1,
          minX + dx * 0.15,
          maxY - dy * 0.15 - (levels % 3) * noteHeight * 0.45,
          noteHeight * 0.38,
          'L=${DxfBuilder.fmt(level, 2)}',
        );
        level += step;
        levels++;
      }
    }

    final slope = slopeStats(grid, widthM: width, heightM: height);
    final centroidX = boundary.fold<double>(0, (s, p) => s + p.x) / boundary.length;
    final centroidY = boundary.fold<double>(0, (s, p) => s + p.y) / boundary.length;
    if (!slope.isFlat) {
      final arrowLength = math.min(width, height) * 0.18;
      final angle = slope.downhillDegrees * math.pi / 180;
      final endX = centroidX + math.cos(angle) * arrowLength;
      final endY = centroidY + math.sin(angle) * arrowLength;
      builder.line(_slopeLayer, 2, centroidX, centroidY, endX, endY);
      // رأس السهم.
      const headAngle = 0.45;
      for (final sign in <double>[1, -1]) {
        final a = angle + math.pi + sign * headAngle;
        builder.line(
          _slopeLayer,
          2,
          endX,
          endY,
          endX + math.cos(a) * arrowLength * 0.22,
          endY + math.sin(a) * arrowLength * 0.22,
        );
      }
      builder.text(
        _slopeLayer,
        2,
        centroidX + noteHeight * 0.5,
        centroidY - noteHeight * 0.7,
        noteHeight * 0.5,
        'DOWNHILL ${DxfBuilder.fmt(slope.downhillDegrees, 1)} deg',
      );
    }

    // ───── مصدر المياه ونقطة الطاقة ─────
    final sourceRadius = math.max(0.4, noteHeight * 1.1).toDouble();
    builder.circle(_waterLayer, 4, waterSource.x, waterSource.y, sourceRadius);
    builder.line(_waterLayer, 4, waterSource.x - sourceRadius, waterSource.y,
        waterSource.x + sourceRadius, waterSource.y);
    builder.line(_waterLayer, 4, waterSource.x, waterSource.y - sourceRadius,
        waterSource.x, waterSource.y + sourceRadius);
    builder.text(
      _waterLayer,
      4,
      waterSource.x + sourceRadius * 1.3,
      waterSource.y + sourceRadius * 0.8,
      noteHeight * 0.5,
      'WATER SOURCE (${DxfBuilder.fmt(waterSource.x)}, ${DxfBuilder.fmt(waterSource.y)})',
    );

    final solar = powerType.trim().toLowerCase() == 'solar';
    builder.circle(_powerLayer, 2, powerPoint.x, powerPoint.y, sourceRadius);
    builder.line(_powerLayer, 2, powerPoint.x - sourceRadius, powerPoint.y,
        powerPoint.x + sourceRadius, powerPoint.y);
    builder.line(_powerLayer, 2, powerPoint.x, powerPoint.y - sourceRadius,
        powerPoint.x, powerPoint.y + sourceRadius);
    if (solar) {
      for (var i = 0; i < 8; i++) {
        final a = i * math.pi / 4;
        builder.line(
          _powerLayer,
          2,
          powerPoint.x + math.cos(a) * sourceRadius * 1.25,
          powerPoint.y + math.sin(a) * sourceRadius * 1.25,
          powerPoint.x + math.cos(a) * sourceRadius * 1.7,
          powerPoint.y + math.sin(a) * sourceRadius * 1.7,
        );
      }
    }
    builder.text(
      _powerLayer,
      2,
      powerPoint.x + sourceRadius * 1.3,
      powerPoint.y + sourceRadius * 0.8,
      noteHeight * 0.5,
      '${solar ? 'SOLAR POWER' : 'ELECTRICITY POINT'} '
      '(${DxfBuilder.fmt(powerPoint.x)}, ${DxfBuilder.fmt(powerPoint.y)})',
    );

    // ───── المساحة الصافية والملاحظات ─────
    final netAreaFed = netAreaM2 / 4200;
    final notes = <String>[
      title ?? 'SITE PLAN - BOUNDARY, LEVELS, WATER AND POWER',
      'Net area: ${DxfBuilder.fmt(netAreaM2)} m2 = ${DxfBuilder.fmt(netAreaFed)} feddan',
      'Boundary points: ${boundary.length}',
      if (flatAssumed)
        'No elevation grid supplied; flat level ${DxfBuilder.fmt(groundZ)} m assumed'
      else
        'Elevation range: ${DxfBuilder.fmt(minZ)} to ${DxfBuilder.fmt(maxZ)} m; contours: $contourCount segments',
      'Slope avg: ${DxfBuilder.fmt(slope.averagePercent, 2)}%; max: ${DxfBuilder.fmt(slope.maxPercent, 2)}%',
      'High: ${DxfBuilder.fmt(slope.highM)} m; Low: ${DxfBuilder.fmt(slope.lowM)} m',
      if (spacingNote != null && spacingNote.trim().isNotEmpty) spacingNote,
      'DXF R12 ASCII in meters; open in AutoCAD and save as DWG',
    ];
    for (var i = 0; i < notes.length; i++) {
      builder.text(
        _notesLayer,
        7,
        minX,
        maxY + noteHeight * (1.8 + i * 1.6),
        noteHeight * 0.55,
        notes[i],
      );
    }
    builder.text(
      _notesLayer,
      7,
      minX,
      maxY + noteHeight * 0.6,
      noteHeight * 0.55,
      'NET AREA: ${DxfBuilder.fmt(netAreaM2)} m2 = ${DxfBuilder.fmt(netAreaFed)} FEDDAN',
    );

  }

  /// مستويات الكنتور: يقرّب الخطوة لقيمة سهلة القراءة.
  static double _niceStep(double raw) {
    if (!raw.isFinite || raw <= 0) return 1;
    final exponent = (math.log(raw) / math.ln10).floor();
    final base = math.pow(10, exponent).toDouble();
    final fraction = raw / base;
    final double nice;
    if (fraction <= 1) {
      nice = 1;
    } else if (fraction <= 2) {
      nice = 2;
    } else if (fraction <= 2.5) {
      nice = 2.5;
    } else if (fraction <= 5) {
      nice = 5;
    } else {
      nice = 10;
    }
    return nice * base;
  }

  /// خطوط الكنتور بطريقة marching squares على خلايا الشبكة.
  static List<(SitePoint, SitePoint)> _marchingSquares(
    SiteElevationGrid grid,
    double level, {
    required double minX,
    required double maxY,
    required double dx,
    required double dy,
  }) {
    final result = <(SitePoint, SitePoint)>[];
    for (var i = 0; i < grid.rowCount - 1; i++) {
      for (var j = 0; j < grid.colCount - 1; j++) {
        final ztl = grid.rows[i][j];
        final ztr = grid.rows[i][j + 1];
        final zbl = grid.rows[i + 1][j];
        final zbr = grid.rows[i + 1][j + 1];
        final x0 = minX + j * dx;
        final x1 = x0 + dx;
        final y0 = maxY - i * dy;
        final y1 = y0 - dy;
        final points = <SitePoint>[];
        void edge(double za, double zb, double xa, double ya, double xb, double yb) {
          final crosses = (za <= level && zb > level) ||
              (za > level && zb <= level);
          if (!crosses) return;
          final t = (level - za) / (zb - za);
          points.add(SitePoint(xa + t * (xb - xa), ya + t * (yb - ya)));
        }

        edge(ztl, ztr, x0, y0, x1, y0); // أعلى
        edge(ztr, zbr, x1, y0, x1, y1); // يمين
        edge(zbl, zbr, x0, y1, x1, y1); // أسفل
        edge(ztl, zbl, x0, y0, x0, y1); // يسار
        if (points.length == 2) {
          result.add((points[0], points[1]));
        } else if (points.length == 4) {
          result.add((points[0], points[1]));
          result.add((points[2], points[3]));
        }
      }
    }
    return result;
  }

  /// رسم جدول نصي بخطوط داخل DXF (يستخدمه أيضًا مخطط الشبكة الموحد).
  static void table(
    DxfBuilder builder, {
    required String layer,
    required int color,
    required double x,
    required double y,
    required double textHeight,
    required List<String> headers,
    required List<List<String>> rows,
  }) {
    final widths = List<double>.generate(headers.length, (c) {
      var maxLen = headers[c].length;
      for (final row in rows) {
        if (row[c].length > maxLen) maxLen = row[c].length;
      }
      return maxLen * textHeight * 0.62 + textHeight;
    });
    final rowH = textHeight * 1.7;
    final totalW = widths.fold<double>(0, (a, b) => a + b);
    final totalH = rowH * (rows.length + 1);
    builder.rect(layer, color, x, y - totalH, totalW, totalH);
    var cx = x;
    for (var c = 0; c < headers.length; c++) {
      builder.text(layer, color, cx + textHeight * 0.4,
          y - rowH + textHeight * 0.3, textHeight, headers[c]);
      cx += widths[c];
    }
    for (var r = 0; r < rows.length; r++) {
      final rowY = y - rowH * (r + 2);
      builder.line(layer, color, x, rowY + rowH, x + totalW, rowY + rowH);
      cx = x;
      for (var c = 0; c < rows[r].length; c++) {
        builder.text(layer, color, cx + textHeight * 0.4,
            rowY + textHeight * 0.3, textHeight, rows[r][c]);
        cx += widths[c];
      }
    }
    builder.line(layer, color, x, y - totalH, x + totalW, y - totalH);
    cx = x;
    for (var c = 0; c <= headers.length; c++) {
      builder.line(layer, color, cx, y, cx, y - totalH);
      if (c < headers.length) cx += widths[c];
    }
  }
}
