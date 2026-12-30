import 'dart:math' as math;

import 'irrigation_field_geometry.dart';

/// منشئ DXF نصي متوافق مع DXF 2007 ويدعم نصوص Unicode والوحدات المترية.
///
/// تُكتب تعريفات الطبقات داخل TABLES، بينما تُكتب الأشكال الهندسية داخل
/// ENTITIES. الإحداثيات بوحدة المتر، ويُحفظ النص بترميز Unicode.
class DxfBuilder {
  final StringBuffer _entities = StringBuffer();
  final Map<String, int> _layers = <String, int>{};

  static final RegExp _validLayerName = RegExp(r'^[A-Za-z0-9_$-]{1,31}$');

  /// تنسيق عشري بلا صيغة علمية، مع عدد خانات عشرية اختياري (أربع افتراضيًا).
  static String fmt(double value, [int digits = 4]) {
    if (!value.isFinite) return '0';
    var result = value.toStringAsFixed(digits);
    if (result.contains('.')) {
      result = result.replaceFirst(RegExp(r'0+$'), '');
      result = result.replaceFirst(RegExp(r'\.$'), '');
    }
    return result == '-0' ? '0' : result;
  }

  static void _requireFinite(String name, double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(
        value,
        name,
        'يجب أن تكون القيمة رقماً محدوداً.',
      );
    }
  }

  static void _requirePositive(String name, double value) {
    _requireFinite(name, value);
    if (value <= 0) {
      throw ArgumentError.value(value, name, 'يجب أن تكون القيمة أكبر من صفر.');
    }
  }

  void _pair(StringBuffer buffer, int code, String value) {
    buffer.writeln(code);
    buffer.writeln(value);
  }

  String _registerLayer(String name, int color) {
    final normalized = name.trim();
    if (normalized != '0' && !_validLayerName.hasMatch(normalized)) {
      throw ArgumentError.value(
        name,
        'layer',
        'اسم الطبقة يجب أن يكون ASCII، من 1 إلى 31 محرفاً، ومن دون مسافات.',
      );
    }
    if (color < 1 || color > 255) {
      throw ArgumentError.value(
        color,
        'color',
        'لون DXF يجب أن يكون بين 1 و255.',
      );
    }
    if (normalized != '0') {
      _layers.putIfAbsent(normalized, () => color);
    }
    return normalized;
  }

  void line(
    String layer,
    int color,
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    final safeLayer = _registerLayer(layer, color);
    _requireFinite('x1', x1);
    _requireFinite('y1', y1);
    _requireFinite('x2', x2);
    _requireFinite('y2', y2);

    _pair(_entities, 0, 'LINE');
    _pair(_entities, 8, safeLayer);
    _pair(_entities, 10, fmt(x1));
    _pair(_entities, 20, fmt(y1));
    _pair(_entities, 30, '0');
    _pair(_entities, 11, fmt(x2));
    _pair(_entities, 21, fmt(y2));
    _pair(_entities, 31, '0');
  }

  void circle(String layer, int color, double x, double y, double radius) {
    final safeLayer = _registerLayer(layer, color);
    _requireFinite('x', x);
    _requireFinite('y', y);
    _requirePositive('radius', radius);

    _pair(_entities, 0, 'CIRCLE');
    _pair(_entities, 8, safeLayer);
    _pair(_entities, 10, fmt(x));
    _pair(_entities, 20, fmt(y));
    _pair(_entities, 30, '0');
    _pair(_entities, 40, fmt(radius));
  }

  void text(
    String layer,
    int color,
    double x,
    double y,
    double height,
    String value,
  ) {
    final safeLayer = _registerLayer(layer, color);
    _requireFinite('x', x);
    _requireFinite('y', y);
    _requirePositive('height', height);

    // تحويل فواصل الأسطر لمحارف مسافة وإزالة محارف التحكم مع إبقاء Unicode.
    final safeText = value
        .replaceAll(RegExp(r'[\r\n\t]'), ' ')
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');

    _pair(_entities, 0, 'TEXT');
    _pair(_entities, 8, safeLayer);
    _pair(_entities, 7, 'STANDARD');
    _pair(_entities, 10, fmt(x));
    _pair(_entities, 20, fmt(y));
    _pair(_entities, 30, '0');
    _pair(_entities, 40, fmt(height));
    _pair(_entities, 1, safeText);
  }

  void rect(
    String layer,
    int color,
    double x,
    double y,
    double width,
    double height,
  ) {
    _requirePositive('width', width);
    _requirePositive('height', height);
    _requireFinite('x', x);
    _requireFinite('y', y);

    line(layer, color, x, y, x + width, y);
    line(layer, color, x + width, y, x + width, y + height);
    line(layer, color, x + width, y + height, x, y + height);
    line(layer, color, x, y + height, x, y);
  }

  String build() {
    final output = StringBuffer();
    final sortedLayers = _layers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    // Header.
    _pair(output, 0, 'SECTION');
    _pair(output, 2, 'HEADER');
    _pair(output, 9, r'$ACADVER');
    _pair(output, 1, 'AC1021'); // AutoCAD 2007: UTF-8 DXF strings
    _pair(output, 9, r'$INSUNITS');
    _pair(output, 70, '6'); // meters
    _pair(output, 9, r'$MEASUREMENT');
    _pair(output, 70, '1'); // metric
    _pair(output, 0, 'ENDSEC');

    // LTYPE table: يعرّف النمط المستخدم من الطبقات.
    _pair(output, 0, 'SECTION');
    _pair(output, 2, 'TABLES');
    _pair(output, 0, 'TABLE');
    _pair(output, 2, 'LTYPE');
    _pair(output, 70, '1');
    _pair(output, 0, 'LTYPE');
    _pair(output, 2, 'CONTINUOUS');
    _pair(output, 70, '0');
    _pair(output, 3, 'Solid line');
    _pair(output, 72, '65');
    _pair(output, 73, '0');
    _pair(output, 40, '0');
    _pair(output, 0, 'ENDTAB');

    // STYLE table: النمط القياسي المستخدم لعناصر TEXT.
    _pair(output, 0, 'TABLE');
    _pair(output, 2, 'STYLE');
    _pair(output, 70, '1');
    _pair(output, 0, 'STYLE');
    _pair(output, 2, 'STANDARD');
    _pair(output, 70, '0');
    _pair(output, 40, '0');
    _pair(output, 41, '1');
    _pair(output, 50, '0');
    _pair(output, 71, '0');
    _pair(output, 42, '2.5');
    _pair(output, 3, 'txt');
    _pair(output, 4, '');
    _pair(output, 0, 'ENDTAB');

    // LAYER table: لا تكتب أي LINE أو CIRCLE أو TEXT في هذا القسم.
    _pair(output, 0, 'TABLE');
    _pair(output, 2, 'LAYER');
    _pair(output, 70, '${sortedLayers.length + 1}');
    _writeLayer(output, '0', 7);
    for (final entry in sortedLayers) {
      _writeLayer(output, entry.key, entry.value);
    }
    _pair(output, 0, 'ENDTAB');
    _pair(output, 0, 'ENDSEC');

    // جميع عناصر الرسم في ENTITIES بعد إغلاق TABLES.
    _pair(output, 0, 'SECTION');
    _pair(output, 2, 'ENTITIES');
    output.write(_entities.toString());
    _pair(output, 0, 'ENDSEC');
    _pair(output, 0, 'EOF');

    return output.toString();
  }

  void _writeLayer(StringBuffer output, String name, int color) {
    _pair(output, 0, 'LAYER');
    _pair(output, 2, name);
    _pair(output, 70, '0');
    _pair(output, 62, color.toString());
    _pair(output, 6, 'CONTINUOUS');
  }
}

/// قطعة أرض مستطيلة: العرض (على محور الخطوط) والطول (على محور الخط الفرعي)
/// بالمتر.
class FieldPlot {
  final double widthM;
  final double lengthM;
  const FieldPlot(this.widthM, this.lengthM);
}

/// مخططات DXF تخطيطية لأنظمة الري.
/// الأصل (0,0) في الركن السفلي الأيسر، والأبعاد بالمتر.
class IrrigationDxf {
  IrrigationDxf._();

  /// حد أقصى لعلامات النقاطات/الرشاشات والخطوط المتكررة في المخطط.
  static const int maxPoints = 5000;

  static void _positive(String name, double value) {
    if (!value.isFinite || value <= 0) {
      throw ArgumentError.value(
        value,
        name,
        'يجب أن تكون القيمة موجبة ومحدودة.',
      );
    }
  }

  static void _optionalPositive(
    String name,
    num? value, {
    bool allowZero = false,
  }) {
    if (value == null) return;
    if (!value.isFinite || (allowZero ? value < 0 : value <= 0)) {
      throw ArgumentError.value(
        value,
        name,
        allowZero
            ? 'يجب ألا تكون القيمة سالبة.'
            : 'يجب أن تكون القيمة أكبر من صفر.',
      );
    }
  }

  static int _count(double span, double spacing, {required bool roundUp}) {
    final ratio = span / spacing;
    if (!ratio.isFinite || ratio >= maxPoints) return maxPoints;
    final raw = roundUp ? ratio.ceil() : ratio.floor();
    if (raw < 1) return 1;
    return raw > maxPoints ? maxPoints : raw;
  }

  static List<({int row, int plant, int emitter})> _sampleMarkerPositions(
    List<int> plantsPerRow,
    int emittersPerPlant,
  ) {
    final emitters = BigInt.from(emittersPerPlant);
    final cumulative = <BigInt>[];
    var total = BigInt.zero;
    for (final plants in plantsPerRow) {
      total += BigInt.from(plants) * emitters;
      cumulative.add(total);
    }
    if (total == BigInt.zero) return const [];
    final sampleCount = total > BigInt.from(maxPoints)
        ? maxPoints
        : total.toInt();
    final result = <({int row, int plant, int emitter})>[];
    for (var i = 0; i < sampleCount; i++) {
      final target =
          (total * BigInt.from(2 * i + 1)) ~/ BigInt.from(2 * sampleCount);
      var low = 0;
      var high = cumulative.length;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (target < cumulative[mid]) {
          high = mid;
        } else {
          low = mid + 1;
        }
      }
      final row = low;
      final previous = row == 0 ? BigInt.zero : cumulative[row - 1];
      final local = target - previous;
      result.add((
        row: row,
        plant: (local ~/ emitters).toInt(),
        emitter: (local % emitters).toInt(),
      ));
    }
    return result;
  }

  static double _noteHeight(double widthM, double lengthM) {
    final shortSide = math.min(widthM, lengthM);
    return math.max(0.15, math.min(0.75, shortSide / 80)).toDouble();
  }

  static void _addNotes(
    DxfBuilder builder, {
    required double widthM,
    required double lengthM,
    required String title,
    List<String> details = const <String>[],
  }) {
    final height = _noteHeight(widthM, lengthM);
    final notes = <String>[
      title,
      ...details.where((line) => line.trim().isNotEmpty),
    ];
    for (var i = 0; i < notes.length; i++) {
      builder.text(
        'NOTES',
        7,
        0,
        lengthM + 2 + i * (height + 0.4),
        height,
        notes[i],
      );
    }
  }

  static List<String> _dripDetails({
    required int sectors,
    required int emittersPerPlant,
    int concurrentSectors = 1,
    int? mainPipeMm,
    bool mainPipeOk = true,
    int? subMainPipeMm,
    bool subMainPipeOk = true,
    double? lateralPipeMm,
    double? sectorFlowM3h,
    double? designFlowM3h,
    double? pumpKw,
    double? requiredPumpHeadM,
    double? totalNetworkLossM,
    BigInt? totalEmitters,
    int? drawnEmitters,
    bool dimensionsEstimated = false,
  }) {
    final details = <String>[
      'Sectors: $sectors',
      'Concurrent sectors: $concurrentSectors',
      'Emitters per plant: $emittersPerPlant',
    ];
    if (mainPipeMm != null) details.add('Main pipe: $mainPipeMm mm');
    if (subMainPipeMm != null) details.add('Submain pipe: $subMainPipeMm mm');
    if (!mainPipeOk) {
      details.add(
        'WARNING: Main pipe size does not meet velocity/loss limits; do not build from this size.',
      );
    }
    if (!subMainPipeOk) {
      details.add(
        'WARNING: Submain pipe size does not meet velocity/loss limits; do not build from this size.',
      );
    }
    if (lateralPipeMm != null) {
      details.add('Lateral pipe: ${DxfBuilder.fmt(lateralPipeMm)} mm');
    }
    if (sectorFlowM3h != null) {
      details.add('Sector flow: ${DxfBuilder.fmt(sectorFlowM3h)} m3/h');
      details.add(
        'Main design flow: ${DxfBuilder.fmt(designFlowM3h ?? sectorFlowM3h * concurrentSectors)} m3/h',
      );
    }
    if (pumpKw != null) details.add('Pump motor: ${DxfBuilder.fmt(pumpKw)} kW');
    if (requiredPumpHeadM != null) {
      details.add('Required pump head: ${DxfBuilder.fmt(requiredPumpHeadM)} m');
    }
    if (totalNetworkLossM != null) {
      details.add('Network loss: ${DxfBuilder.fmt(totalNetworkLossM)} m');
    }
    if (dimensionsEstimated) {
      details.add(
        'FIELD WIDTH ESTIMATED FROM AREA / LATERAL LENGTH; ENTER ACTUAL PLOT DIMENSIONS',
      );
    }
    if (totalEmitters != null && drawnEmitters != null) {
      details.add(
        'Emitter markers: $drawnEmitters/$totalEmitters (sampled when over limit)',
      );
    }
    return details;
  }

  /// حساب أبعاد حقل مستطيل من المساحة ونسبة الطول إلى العرض.
  static ({double width, double length}) fieldDims(
    double areaM2,
    double lengthToWidth,
  ) {
    _positive('areaM2', areaM2);
    _positive('lengthToWidth', lengthToWidth);
    final width = math.sqrt(areaM2 / lengthToWidth);
    final length = width * lengthToWidth;
    _positive('calculated width', width);
    _positive('calculated length', length);
    return (width: width, length: length);
  }

  /// يحلل نص أبعاد القطع: كل قطعة «العرضxالطول» بالأمتار، مفصولة بفاصلة أو
  /// سطر جديد. مثال: `50x200, 30x150`. يرجع null لو النص فاضي.
  static List<FieldPlot>? parsePlots(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final pattern = RegExp(r'(\d+(?:\.\d+)?)\s*[xX×*]\s*(\d+(?:\.\d+)?)');
    final matches = pattern.allMatches(trimmed).toList();
    final leftover = trimmed
        .replaceAll(pattern, '')
        .replaceAll(RegExp(r'[,\s;؛،/|]+'), '');
    if (leftover.isNotEmpty) {
      throw const FormatException(
        'اكتب كل قطعة بالشكل: العرضxالطول، مثال: 50x200، 30x150',
      );
    }
    final plots = <FieldPlot>[];
    for (final match in matches) {
      final width = double.parse(match.group(1)!);
      final length = double.parse(match.group(2)!);
      if (!width.isFinite || !length.isFinite || width <= 0 || length <= 0) {
        throw const FormatException('أبعاد القطعة لازم تكون أكبر من صفر');
      }
      plots.add(FieldPlot(width, length));
    }
    if (plots.isEmpty) {
      throw const FormatException('اكتب أبعاد القطع بالشكل: 50x200، 30x150');
    }
    return plots;
  }

  /// مخطط تنقيط تفصيلي: الحقل والخطوط الفرعية والسبماين والماسورة الرئيسية
  /// والمضخة والمحابس، مع بيانات كل قطاع (Block) وجدول أقطار وتصرفات.
  ///
  /// الأصل (0,0) عند الركن السفلي الأيسر للحقل، والأبعاد بالمتر.
  static String drip({
    required double widthM,
    required double lengthM,
    required double rowSpacingM,
    required double plantSpacingM,
    required int emittersPerPlant,
    int sectors = 1,
    int concurrentSectors = 1,
    int? mainPipeMm,
    bool mainPipeOk = true,
    int? subMainPipeMm,
    bool subMainPipeOk = true,
    double? lateralPipeMm,
    double? mainLengthM,
    double? emitterLph,
    double? sectorFlowM3h,
    double? designFlowM3h,
    double? pumpKw,
    double? requiredPumpHeadM,
    double? totalNetworkLossM,
    List<FieldPlot>? plots,
    bool dimensionsEstimated = false,
    String? title,
    DripFieldLayout? fieldLayout,
    List<double>? sectorFlowsM3h,
  }) {
    _positive('widthM', widthM);
    _positive('lengthM', lengthM);
    _positive('rowSpacingM', rowSpacingM);
    _positive('plantSpacingM', plantSpacingM);
    if (emittersPerPlant < 1) {
      throw ArgumentError.value(
        emittersPerPlant,
        'emittersPerPlant',
        'يجب أن يكون واحداً أو أكثر.',
      );
    }
    if (sectors < 1) {
      throw ArgumentError.value(
        sectors,
        'sectors',
        'يجب أن يكون عدد القطاعات واحداً أو أكثر.',
      );
    }
    if (concurrentSectors < 1 || concurrentSectors > sectors) {
      throw ArgumentError.value(
        concurrentSectors,
        'concurrentSectors',
        'يجب أن يكون بين 1 وإجمالي عدد القطاعات.',
      );
    }
    if (mainPipeMm != null && mainPipeMm < 1) {
      throw ArgumentError.value(
        mainPipeMm,
        'mainPipeMm',
        'يجب أن يكون القطر موجباً.',
      );
    }
    if (subMainPipeMm != null && subMainPipeMm < 1) {
      throw ArgumentError.value(
        subMainPipeMm,
        'subMainPipeMm',
        'يجب أن يكون القطر موجباً.',
      );
    }
    _optionalPositive('lateralPipeMm', lateralPipeMm);
    _optionalPositive('mainLengthM', mainLengthM);
    _optionalPositive('emitterLph', emitterLph);
    _optionalPositive('sectorFlowM3h', sectorFlowM3h);
    _optionalPositive('pumpKw', pumpKw);
    _optionalPositive('requiredPumpHeadM', requiredPumpHeadM);
    _optionalPositive('totalNetworkLossM', totalNetworkLossM, allowZero: true);

    if (fieldLayout != null) {
      for (var i = 0; i < (sectorFlowsM3h?.length ?? 0); i++) {
        _optionalPositive('sectorFlowsM3h[$i]', sectorFlowsM3h![i]);
      }
      return _dripFieldLayout(
        widthM: widthM,
        lengthM: lengthM,
        rowSpacingM: rowSpacingM,
        plantSpacingM: plantSpacingM,
        emittersPerPlant: emittersPerPlant,
        sectors: sectors,
        concurrentSectors: concurrentSectors,
        mainPipeMm: mainPipeMm,
        mainPipeOk: mainPipeOk,
        subMainPipeMm: subMainPipeMm,
        subMainPipeOk: subMainPipeOk,
        lateralPipeMm: lateralPipeMm,
        mainLengthM: mainLengthM,
        sectorFlowM3h: sectorFlowM3h,
        designFlowM3h: designFlowM3h,
        sectorFlowsM3h: sectorFlowsM3h,
        pumpKw: pumpKw,
        requiredPumpHeadM: requiredPumpHeadM,
        totalNetworkLossM: totalNetworkLossM,
        fieldLayout: fieldLayout,
        title: title,
      );
    }

    final builder = DxfBuilder();
    const mainY = -2.0;
    const subY = -0.9;

    final areaPlots = plots == null || plots.isEmpty
        ? <FieldPlot>[FieldPlot(widthM, lengthM)]
        : plots;
    final multiPlot = areaPlots.length > 1;
    var totalWidth = 0.0;
    var maxLength = 0.0;
    for (var i = 0; i < areaPlots.length; i++) {
      _positive('plots[$i].widthM', areaPlots[i].widthM);
      _positive('plots[$i].lengthM', areaPlots[i].lengthM);
      totalWidth += areaPlots[i].widthM;
      maxLength = math.max(maxLength, areaPlots[i].lengthM);
    }
    final noteHeight = _noteHeight(totalWidth, maxLength);

    // صفوف الخطوط: لكل قطعة صفوفها حسب عرضها، وطول كل خط = طول قطعته.
    final rows = <({double x, double x0, double x1, double length})>[];
    var plotX = 0.0;
    for (var i = 0; i < areaPlots.length; i++) {
      final plot = areaPlots[i];
      builder.rect('FIELD', 7, plotX, 0, plot.widthM, plot.lengthM);
      if (multiPlot) {
        builder.text(
          'FIELD',
          8,
          plotX + 0.3,
          plot.lengthM - noteHeight * 0.8,
          noteHeight * 0.6,
          'PLOT ${i + 1} (${DxfBuilder.fmt(plot.widthM)} x ${DxfBuilder.fmt(plot.lengthM)} m)',
        );
      }
      final plotRows = _count(plot.widthM, rowSpacingM, roundUp: false);
      final rowWidth = plot.widthM / plotRows;
      for (var r = 0; r < plotRows; r++) {
        final x0 = plotX + r * rowWidth;
        rows.add((
          x: x0 + rowWidth / 2,
          x0: x0,
          x1: x0 + rowWidth,
          length: plot.lengthM,
        ));
      }
      plotX += plot.widthM;
    }

    // محطة المضخة والماسورة الرئيسية من المضخة إلى الحقل.
    final pumpDistance = mainLengthM ?? 2.0;
    final pumpX = -pumpDistance - 0.8;
    builder.circle('PUMP_STATION', 1, pumpX, mainY, 0.5);
    builder.text(
      'PUMP_STATION',
      7,
      pumpX - 0.35,
      mainY + 0.75,
      noteHeight * 0.6,
      'PUMP',
    );
    builder.line('MAIN', 5, pumpX + 0.5, mainY, totalWidth, mainY);
    if (mainPipeMm != null) {
      builder.text(
        'PIPE_LABELS',
        7,
        math.max(pumpX + 0.5, (pumpX + totalWidth) / 2 - 2),
        mainY - noteHeight * 0.8 - 0.3,
        noteHeight * 0.6,
        'MAIN DIA $mainPipeMm mm',
      );
    }

    final rowCount = rows.length;
    final plantsPerRow = rows
        .map((row) => _count(row.length, plantSpacingM, roundUp: false))
        .toList();
    final markerTotal = plantsPerRow.fold<BigInt>(
      BigInt.zero,
      (total, plants) =>
          total + BigInt.from(plants) * BigInt.from(emittersPerPlant),
    );
    final markerSamples = _sampleMarkerPositions(
      plantsPerRow,
      emittersPerPlant,
    );
    final markerGap = math
        .min(0.2, rowSpacingM / (emittersPerPlant.toDouble() + 1))
        .toDouble();
    final markerRadius = math.min(0.05, markerGap * 0.3).toDouble();

    final blockCount = sectors >= rowCount ? rowCount : sectors;
    final rowsPerBlock = (rowCount / blockCount).ceil();
    final tableRows = <List<String>>[];
    final tableX = totalWidth + 4;
    final tableY = maxLength - 1;

    for (var block = 0; block < blockCount; block++) {
      final firstRow = block * rowsPerBlock;
      if (firstRow >= rowCount) break;
      final lastRow = math.min(rowCount, firstRow + rowsPerBlock);
      final x0 = rows[firstRow].x0;
      final x1 = rows[lastRow - 1].x1;
      final midX = (x0 + x1) / 2;
      final blockId = 'D-V${(block + 1).toString().padLeft(2, '0')}';
      final lateralsInBlock = lastRow - firstRow;
      var blockAreaM2 = 0.0;
      for (var i = firstRow; i < lastRow; i++) {
        blockAreaM2 += (rows[i].x1 - rows[i].x0) * rows[i].length;
      }
      final areaFed = blockAreaM2 / 4200;

      // السبماين والمحبس اللي يغذي القطاع من الماسورة الرئيسية.
      builder.line('SUBMAIN', 4, x0, subY, x1, subY);
      builder.line('MAIN', 5, midX, mainY, midX, subY);
      final valveY = (mainY + subY) / 2;
      builder.circle('VALVE', 2, midX, valveY, 0.25);
      builder.line(
        'VALVE',
        2,
        midX - 0.25,
        valveY - 0.25,
        midX + 0.25,
        valveY + 0.25,
      );
      builder.line(
        'VALVE',
        2,
        midX - 0.25,
        valveY + 0.25,
        midX + 0.25,
        valveY - 0.25,
      );

      // الخطوط الفرعية والنقاطات.
      for (var i = firstRow; i < lastRow; i++) {
        final row = rows[i];
        builder.line('CONNECTOR', 6, row.x, subY, row.x, 0);
        builder.line('LATERAL', 3, row.x, 0, row.x, row.length);
      }

      // لوحة بيانات القطاع بنفس حقول نموذج RainCAD.
      final labelH = math
          .max(0.18, math.min(noteHeight * 0.6, (x1 - x0) / 12))
          .toDouble();
      final sizeText = subMainPipeMm != null
          ? '${(subMainPipeMm / 25.4).round()} INCH'
          : '-';
      final flowText = sectorFlowM3h == null
          ? '-'
          : DxfBuilder.fmt(sectorFlowM3h * sectors / blockCount);
      final callout = <String>[
        'Size: $sizeText',
        'Flow: $flowText m3/h',
        'Area: ${DxfBuilder.fmt(areaFed)} Fed',
        'Block: $blockId',
      ];
      for (var i = 0; i < callout.length; i++) {
        builder.text(
          'BLOCK_LABELS',
          7,
          midX + 0.35,
          mainY - labelH * 1.4 * (i + 1) - 0.2,
          labelH,
          callout[i],
        );
      }

      tableRows.add(<String>[
        blockId,
        sizeText,
        flowText,
        DxfBuilder.fmt(areaFed),
        '$lateralsInBlock',
        lateralPipeMm == null ? '-' : DxfBuilder.fmt(lateralPipeMm),
      ]);
    }

    // عند تجاوز الحد، تُرسم عينة موزعة على كامل الشبكة بدل إسقاط الرموز كلها.
    for (final sample in markerSamples) {
      final row = rows[sample.row];
      final plants = plantsPerRow[sample.row];
      final y = (sample.plant + 0.5) * row.length / plants;
      final offset = (sample.emitter - (emittersPerPlant - 1) / 2) * markerGap;
      builder.circle('EMITTER', 1, row.x + offset, y, markerRadius);
    }

    final details = _dripDetails(
      sectors: blockCount,
      concurrentSectors: concurrentSectors,
      emittersPerPlant: emittersPerPlant,
      mainPipeMm: mainPipeMm,
      mainPipeOk: mainPipeOk,
      subMainPipeMm: subMainPipeMm,
      subMainPipeOk: subMainPipeOk,
      lateralPipeMm: lateralPipeMm,
      sectorFlowM3h: sectorFlowM3h,
      designFlowM3h: designFlowM3h,
      pumpKw: pumpKw,
      requiredPumpHeadM: requiredPumpHeadM,
      totalNetworkLossM: totalNetworkLossM,
      totalEmitters: markerTotal,
      drawnEmitters: markerSamples.length,
      dimensionsEstimated: dimensionsEstimated,
    );
    if (multiPlot) {
      var totalArea = 0.0;
      for (final plot in areaPlots) {
        totalArea += plot.widthM * plot.lengthM;
      }
      details.insert(
        0,
        'Plots: ${areaPlots.length}; total area: ${DxfBuilder.fmt(totalArea / 4200)} Fed',
      );
    }
    _addNotes(
      builder,
      widthM: widthM,
      lengthM: maxLength,
      title: title ?? 'Drip layout: $rowCount laterals, $blockCount blocks',
      details: details,
    );

    // جدول القطاعات إلى يمين الحقل.
    builder.text(
      'SCHEDULE',
      7,
      tableX,
      tableY + noteHeight * 0.6,
      noteHeight,
      'BLOCK SCHEDULE',
    );
    _table(
      builder,
      x: tableX,
      y: tableY,
      textHeight: noteHeight * 0.7,
      headers: const <String>[
        'BLOCK',
        'SIZE',
        'FLOW M3/H',
        'AREA FED',
        'LATERALS',
        'LAT MM',
      ],
      rows: tableRows,
    );
    return builder.build();
  }

  static String _dripFieldLayout({
    required double widthM,
    required double lengthM,
    required double rowSpacingM,
    required double plantSpacingM,
    required int emittersPerPlant,
    required int sectors,
    required int concurrentSectors,
    required int? mainPipeMm,
    required bool mainPipeOk,
    required int? subMainPipeMm,
    required bool subMainPipeOk,
    required double? lateralPipeMm,
    required double? mainLengthM,
    required double? sectorFlowM3h,
    required double? designFlowM3h,
    required List<double>? sectorFlowsM3h,
    required double? pumpKw,
    required double? requiredPumpHeadM,
    required double? totalNetworkLossM,
    required DripFieldLayout fieldLayout,
    required String? title,
  }) {
    final laterals = fieldLayout.laterals;
    // sectorGroups validates the requested range and is the canonical sector
    // ordering used by the irrigation calculation itself.
    final sectorGroups = fieldLayout.sectorGroups(sectors);
    final zones = fieldLayout.zones;
    final minX = zones.map((zone) => zone.minX).reduce(math.min);
    final maxX = zones.map((zone) => zone.maxX).reduce(math.max);
    final minY = zones.map((zone) => zone.minY).reduce(math.min);
    final maxY = zones.map((zone) => zone.maxY).reduce(math.max);
    final extentWidth = maxX - minX;
    final extentHeight = maxY - minY;
    final builder = DxfBuilder();

    // Draw the submitted polygon vertices verbatim; no bounding-box field is
    // substituted and no zone is translated or otherwise modified.
    for (var zoneIndex = 0; zoneIndex < zones.length; zoneIndex++) {
      final vertices = zones[zoneIndex].vertices;
      for (var i = 0; i < vertices.length; i++) {
        final a = vertices[i];
        final b = vertices[(i + 1) % vertices.length];
        builder.line('FIELD', 7, a.x, a.y, b.x, b.y);
      }
    }

    final plantsPerLateral = laterals
        .map((lateral) => lateral.plantsCount(plantSpacingM))
        .toList(growable: false);
    final markerTotal = plantsPerLateral.fold<BigInt>(
      BigInt.zero,
      (total, plants) =>
          total + BigInt.from(plants) * BigInt.from(emittersPerPlant),
    );
    final markerSamples = _sampleMarkerPositions(
      plantsPerLateral,
      emittersPerPlant,
    );
    final markerGap = math
        .min(0.2, rowSpacingM / (emittersPerPlant.toDouble() + 1))
        .toDouble();
    final markerRadius = math.min(0.05, markerGap * 0.3).toDouble();

    // Schematic headers stay below the lowest zone boundary, outside the
    // actual field coordinates. Each sector gets its own submain and riser.
    final subY = minY - 0.9;
    final mainY = minY - 2.0;
    final pumpDistance = mainLengthM ?? 2.0;
    final pumpX = minX - pumpDistance - 0.8;
    builder.line('MAIN', 5, pumpX + 0.5, mainY, maxX, mainY);
    builder.circle('PUMP_STATION', 1, pumpX, mainY, 0.5);
    builder.text(
      'PUMP_STATION',
      7,
      pumpX - 0.35,
      mainY + 0.75,
      _noteHeight(extentWidth, extentHeight) * 0.6,
      'PUMP',
    );
    if (mainPipeMm != null) {
      builder.text(
        'PIPE_LABELS',
        7,
        (pumpX + maxX) / 2,
        mainY - 0.5,
        _noteHeight(extentWidth, extentHeight) * 0.6,
        'MAIN DIA $mainPipeMm mm',
      );
    }

    final weightedAreas = <double>[];
    var totalWeight = 0.0;
    for (final group in sectorGroups) {
      final weight = group.fold<double>(
        0,
        (sum, lateral) => sum + lateral.lengthM * rowSpacingM,
      );
      weightedAreas.add(weight);
      totalWeight += weight;
    }
    final allocatedAreas = <double>[];
    var allocatedArea = 0.0;
    for (var i = 0; i < weightedAreas.length; i++) {
      final area = i == weightedAreas.length - 1
          ? fieldLayout.areaM2 - allocatedArea
          : fieldLayout.areaM2 * weightedAreas[i] / totalWeight;
      allocatedAreas.add(area);
      allocatedArea += area;
    }

    final tableRows = <List<String>>[];
    for (
      var sectorIndex = 0;
      sectorIndex < sectorGroups.length;
      sectorIndex++
    ) {
      final group = sectorGroups[sectorIndex];
      final groupMinX = group.map((lateral) => lateral.rowX).reduce(math.min);
      final groupMaxX = group.map((lateral) => lateral.rowX).reduce(math.max);
      final centerX = (groupMinX + groupMaxX) / 2;
      final rowsByZone = <int, List<double>>{};
      for (final lateral in group) {
        rowsByZone
            .putIfAbsent(lateral.zoneIndex, () => <double>[])
            .add(lateral.rowX);
      }
      for (final positions in rowsByZone.values) {
        final zoneMinX = positions.reduce(math.min);
        final zoneMaxX = positions.reduce(math.max);
        final halfSpan = (zoneMaxX - zoneMinX) / 2;
        final halfLength = math.max(halfSpan, rowSpacingM / 2);
        final zoneCenterX = (zoneMinX + zoneMaxX) / 2;
        builder.line(
          'SUBMAIN',
          4,
          zoneCenterX - halfLength,
          subY,
          zoneCenterX + halfLength,
          subY,
        );
      }
      builder.line('MAIN', 5, centerX, mainY, centerX, subY);
      builder.circle('VALVE', 2, centerX, (mainY + subY) / 2, 0.2);

      for (final lateral in group) {
        final lowY = math.min(lateral.segment.start.y, lateral.segment.end.y);
        final highY = math.max(lateral.segment.start.y, lateral.segment.end.y);
        builder.line('CONNECTOR', 6, lateral.rowX, lowY, lateral.rowX, subY);
        builder.line(
          'LATERAL',
          3,
          lateral.rowX,
          lateral.segment.start.y,
          lateral.rowX,
          lateral.segment.end.y,
        );
        // Keep the variable explicit for documentation: geometry segments are
        // clipped rows, so no lateral is extended through an un-irrigated gap.
        assert(highY >= lowY);
      }

      final flow = sectorFlowsM3h != null && sectorIndex < sectorFlowsM3h.length
          ? DxfBuilder.fmt(sectorFlowsM3h[sectorIndex])
          : '-';
      tableRows.add(<String>[
        'S-${(sectorIndex + 1).toString().padLeft(2, '0')}',
        flow,
        DxfBuilder.fmt(allocatedAreas[sectorIndex]),
        '${group.length}',
        lateralPipeMm == null ? '-' : DxfBuilder.fmt(lateralPipeMm),
      ]);
    }

    for (final sample in markerSamples) {
      final lateral = laterals[sample.row];
      final direction = lateral.segment.end.y >= lateral.segment.start.y
          ? 1.0
          : -1.0;
      final y =
          lateral.segment.start.y + direction * sample.plant * plantSpacingM;
      final offset = (sample.emitter - (emittersPerPlant - 1) / 2) * markerGap;
      builder.circle('EMITTER', 1, lateral.rowX + offset, y, markerRadius);
    }

    final details =
        _dripDetails(
          sectors: sectors,
          concurrentSectors: concurrentSectors,
          emittersPerPlant: emittersPerPlant,
          mainPipeMm: mainPipeMm,
          mainPipeOk: mainPipeOk,
          subMainPipeMm: subMainPipeMm,
          subMainPipeOk: subMainPipeOk,
          lateralPipeMm: lateralPipeMm,
          sectorFlowM3h: sectorFlowM3h,
          designFlowM3h: designFlowM3h,
          pumpKw: pumpKw,
          requiredPumpHeadM: requiredPumpHeadM,
          totalNetworkLossM: totalNetworkLossM,
          totalEmitters: markerTotal,
          drawnEmitters: markerSamples.length,
        )..addAll(<String>[
          'Field coordinates: meters; original zone vertices preserved',
          'Laterals: clipped to zone interiors; no rows extended through gaps',
        ]);
    if (sectorFlowsM3h != null) {
      for (var i = 0; i < sectorFlowsM3h.length && i < sectors; i++) {
        details.add(
          'Sector ${i + 1} flow: ${DxfBuilder.fmt(sectorFlowsM3h[i])} m3/h',
        );
      }
    }
    if (sectorFlowM3h == null &&
        sectorFlowsM3h != null &&
        sectorFlowsM3h.length >= concurrentSectors) {
      final designFlows = sectorFlowsM3h.toList()
        ..sort((a, b) => b.compareTo(a));
      final mainDesignFlow = designFlows
          .take(concurrentSectors)
          .fold<double>(0, (sum, flow) => sum + flow);
      details.add('Main design flow: ${DxfBuilder.fmt(mainDesignFlow)} m3/h');
    }
    _addNotes(
      builder,
      widthM: extentWidth,
      lengthM: maxY,
      title:
          title ??
          'Drip field layout: ${laterals.length} laterals, $sectors sectors',
      details: details,
    );

    final noteHeight = _noteHeight(extentWidth, extentHeight);
    final tableX = maxX + 4;
    final tableY = maxY;
    builder.text(
      'SCHEDULE',
      7,
      tableX,
      tableY + noteHeight * 0.6,
      noteHeight,
      'SECTOR SCHEDULE',
    );
    _table(
      builder,
      x: tableX,
      y: tableY,
      textHeight: noteHeight * 0.7,
      headers: const <String>[
        'SECTOR',
        'FLOW M3/H',
        'AREA M2',
        'LATERALS',
        'LAT MM',
      ],
      rows: tableRows,
    );
    return builder.build();
  }

  /// رسم جدول نصي بسيط بخطوط داخل DXF.
  static void _table(
    DxfBuilder builder, {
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
    builder.rect('SCHEDULE', 7, x, y - totalH, totalW, totalH);

    var cx = x;
    for (var c = 0; c < headers.length; c++) {
      builder.text(
        'SCHEDULE',
        7,
        cx + textHeight * 0.4,
        y - rowH + textHeight * 0.3,
        textHeight,
        headers[c],
      );
      cx += widths[c];
    }
    for (var r = 0; r < rows.length; r++) {
      final rowY = y - rowH * (r + 2);
      builder.line('SCHEDULE', 8, x, rowY + rowH, x + totalW, rowY + rowH);
      cx = x;
      for (var c = 0; c < rows[r].length; c++) {
        builder.text(
          'SCHEDULE',
          7,
          cx + textHeight * 0.4,
          rowY + textHeight * 0.3,
          textHeight,
          rows[r][c],
        );
        cx += widths[c];
      }
    }
    builder.line('SCHEDULE', 8, x, y - totalH, x + totalW, y - totalH);
    cx = x;
    for (var c = 0; c <= headers.length; c++) {
      builder.line('SCHEDULE', 8, cx, y, cx, y - totalH);
      if (c < headers.length) cx += widths[c];
    }
  }

  /// مخطط رشاشات مربع/مستطيل.
  static String sprinkler({
    required double widthM,
    required double lengthM,
    required double spacingAlongM,
    required double spacingAcrossM,
    double? radiusM,
    String? title,
  }) {
    _positive('widthM', widthM);
    _positive('lengthM', lengthM);
    _positive('spacingAlongM', spacingAlongM);
    _positive('spacingAcrossM', spacingAcrossM);
    if (radiusM != null) _optionalPositive('radiusM', radiusM);

    final builder = DxfBuilder();
    builder.rect('FIELD', 7, 0, 0, widthM, lengthM);
    final columns = _count(widthM, spacingAcrossM, roundUp: true);
    final rows = _count(lengthM, spacingAlongM, roundUp: true);
    final markerTotal = BigInt.from(columns) * BigInt.from(rows);
    final samples = _sampleMarkerPositions(List<int>.filled(columns, rows), 1);

    for (var column = 0; column < columns; column++) {
      final x = spacingAcrossM / 2 + column * spacingAcrossM;
      builder.line('LATERAL', 3, x, 0, x, lengthM);
    }
    for (final sample in samples) {
      final x = spacingAcrossM / 2 + sample.row * spacingAcrossM;
      final y = spacingAlongM / 2 + sample.plant * spacingAlongM;
      builder.circle('SPRINKLER', 1, x, y, 0.3);
      if (radiusM != null && radiusM > 0 && markerTotal <= BigInt.from(500)) {
        builder.circle('COVERAGE', 8, x, y, radiusM);
      }
    }

    builder.line('MAIN', 5, 0, -2, widthM, -2);
    _addNotes(
      builder,
      widthM: widthM,
      lengthM: lengthM,
      title: title ?? 'Sprinkler layout: ${columns * rows} sprinklers',
      details: <String>[
        'Sprinkler markers: ${samples.length}/$markerTotal (sampled when over limit)',
      ],
    );
    return builder.build();
  }

  /// مخطط ري سطحي بخطوط الأخاديد.
  static String surface({
    required double widthM,
    required double lengthM,
    required double furrowSpacingM,
    String? title,
  }) {
    _positive('widthM', widthM);
    _positive('lengthM', lengthM);
    _positive('furrowSpacingM', furrowSpacingM);

    final builder = DxfBuilder();
    builder.rect('FIELD', 7, 0, 0, widthM, lengthM);
    final furrows = _count(widthM, furrowSpacingM, roundUp: false);
    for (var index = 0; index < furrows; index++) {
      final x = furrowSpacingM / 2 + index * furrowSpacingM;
      builder.line('FURROW', 3, x, 0, x, lengthM);
    }
    builder.line('MAIN', 5, 0, -2, widthM, -2);
    _addNotes(
      builder,
      widthM: widthM,
      lengthM: lengthM,
      title: title ?? 'Surface irrigation: $furrows furrows',
    );
    return builder.build();
  }

  /// مخطط ري محوري: دائرة الجهاز وخط الذراع.
  static String pivot({required double radiusM, String? title}) {
    _positive('radiusM', radiusM);
    final builder = DxfBuilder();
    builder.circle('PIVOT', 3, 0, 0, radiusM);
    builder.circle('CENTER', 1, 0, 0, math.max(1, radiusM / 100).toDouble());
    builder.line('SPAN', 5, 0, 0, radiusM, 0);
    builder.text(
      'NOTES',
      7,
      -radiusM,
      radiusM + 10,
      math.max(2, radiusM / 40).toDouble(),
      title ?? 'Center pivot R=${DxfBuilder.fmt(radiusM)} m',
    );
    return builder.build();
  }
}
