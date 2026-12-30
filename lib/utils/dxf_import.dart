import 'dart:math' as math;

import 'dxf_export.dart' show DxfBuilder;
import 'site_plan_dxf.dart';

/// عنصر خطي مستخرج من ملف DXF نصي (LINE أو LWPOLYLINE أو POLYLINE).
class DxfPolyline {
  final String layer;
  final List<SitePoint> points;
  final List<double> zs;
  final bool closed;

  const DxfPolyline({
    required this.layer,
    required this.points,
    required this.zs,
    required this.closed,
  });
}

class DxfCircle {
  final String layer;
  final SitePoint center;
  final double radius;
  final double z;

  const DxfCircle({
    required this.layer,
    required this.center,
    required this.radius,
    required this.z,
  });
}

class DxfMark {
  final String layer;
  final SitePoint position;
  final double z;

  const DxfMark({required this.layer, required this.position, required this.z});
}

class DxfLabel {
  final String layer;
  final SitePoint position;
  final String text;
  final double height;

  const DxfLabel({
    required this.layer,
    required this.position,
    required this.text,
    required this.height,
  });
}

/// محتوى ملف DXF نصي بعد القراءة (العناصر الرسومية فقط).
class DxfDrawing {
  final List<DxfPolyline> polylines;
  final List<DxfCircle> circles;
  final List<DxfMark> marks;
  final List<DxfLabel> labels;

  const DxfDrawing({
    required this.polylines,
    required this.circles,
    required this.marks,
    required this.labels,
  });

  bool get isEmpty =>
      polylines.isEmpty && circles.isEmpty && marks.isEmpty && labels.isEmpty;
}

/// قارئ DXF نصي (ASCII) R12 وما بعده. يقرأ قسم ENTITIES فقط.
class DxfAsciiReader {
  DxfAsciiReader._();

  static DxfDrawing read(String content) {
    if (content.contains('AutoCAD Binary DXF')) {
      throw const FormatException(
          'الملف DXF ثنائي — افتحه في AutoCAD واحفظه بصيغة ASCII DXF وارفعه تاني.');
    }
    final normalized = content
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    final pairs = <({int code, String value})>[];
    var i = 0;
    while (i < lines.length) {
      final codeLine = lines[i].trim();
      if (codeLine.isEmpty) {
        i++;
        continue;
      }
      final code = int.tryParse(codeLine);
      if (code == null) {
        throw const FormatException('الملف مش DXF نصي صالح (فيه سطر أكواد غير رقمي).');
      }
      if (i + 1 >= lines.length) break;
      pairs.add((code: code, value: lines[i + 1]));
      i += 2;
    }
    if (pairs.isEmpty) {
      throw const FormatException('الملف فاضي أو مش DXF نصي صالح.');
    }

    final collector = _DxfCollector();
    var inEntities = false;
    var idx = 0;
    while (idx < pairs.length) {
      final pair = pairs[idx];
      if (pair.code != 0) {
        idx++;
        continue;
      }
      final type = pair.value.trim().toUpperCase();
      if (type == 'SECTION') {
        if (idx + 1 < pairs.length && pairs[idx + 1].code == 2) {
          inEntities =
              pairs[idx + 1].value.trim().toUpperCase() == 'ENTITIES';
          idx += 2;
          continue;
        }
        idx++;
        continue;
      }
      if (type == 'ENDSEC' || type == 'EOF') {
        collector.flushPolyline();
        inEntities = false;
        idx++;
        continue;
      }
      if (!inEntities) {
        idx++;
        continue;
      }
      final props = <({int code, String value})>[];
      var j = idx + 1;
      while (j < pairs.length && pairs[j].code != 0) {
        props.add(pairs[j]);
        j++;
      }
      idx = j;
      switch (type) {
        case 'POLYLINE':
          collector.startPolyline(props);
          break;
        case 'VERTEX':
          collector.addVertex(props);
          break;
        case 'SEQEND':
          collector.flushPolyline();
          break;
        default:
          collector.addEntity(type, props);
      }
    }
    collector.flushPolyline();
    return collector.build();
  }
}

class _DxfCollector {
  final List<DxfPolyline> _polylines = <DxfPolyline>[];
  final List<DxfCircle> _circles = <DxfCircle>[];
  final List<DxfMark> _marks = <DxfMark>[];
  final List<DxfLabel> _labels = <DxfLabel>[];

  String? _polyLayer;
  bool _polyClosed = false;
  double _polyElev = 0;
  List<SitePoint> _polyPoints = <SitePoint>[];
  List<double> _polyZ = <double>[];

  static String? _rawStr(List<({int code, String value})> props, int code) {
    for (final p in props) {
      if (p.code == code) return p.value;
    }
    return null;
  }

  static String? _str(List<({int code, String value})> props, int code) =>
      _rawStr(props, code)?.trim();

  static double? _num(List<({int code, String value})> props, int code) {
    final raw = _str(props, code);
    if (raw == null) return null;
    final v = double.tryParse(raw);
    return v == null || !v.isFinite ? null : v;
  }

  static int? _int(List<({int code, String value})> props, int code) {
    final v = _num(props, code);
    return v?.round();
  }

  void startPolyline(List<({int code, String value})> props) {
    flushPolyline();
    _polyLayer = _str(props, 8) ?? '0';
    final flags = _int(props, 70) ?? 0;
    _polyClosed = flags & 1 != 0;
    final elev = _num(props, 30) ?? 0;
    _polyElev = elev;
    _polyPoints = <SitePoint>[];
    _polyZ = <double>[];
  }

  void addVertex(List<({int code, String value})> props) {
    if (_polyLayer == null) return;
    final x = _num(props, 10);
    final y = _num(props, 20);
    if (x == null || y == null) return;
    _polyPoints.add(SitePoint(x, y));
    _polyZ.add(_num(props, 30) ?? _polyElev);
  }

  void flushPolyline() {
    final layer = _polyLayer;
    if (layer != null && _polyPoints.length >= 2) {
      _addPolyline(layer, _polyPoints, _polyZ, _polyClosed);
    }
    _polyLayer = null;
    _polyPoints = <SitePoint>[];
    _polyZ = <double>[];
  }

  void _addPolyline(
    String layer,
    List<SitePoint> points,
    List<double> zs,
    bool closed,
  ) {
    var pts = List<SitePoint>.of(points);
    var z = List<double>.of(zs);
    if (pts.length > 1) {
      final minX = pts.map((p) => p.x).reduce(math.min);
      final maxX = pts.map((p) => p.x).reduce(math.max);
      final minY = pts.map((p) => p.y).reduce(math.min);
      final maxY = pts.map((p) => p.y).reduce(math.max);
      final diag = math.sqrt((maxX - minX) * (maxX - minX) + (maxY - minY) * (maxY - minY));
      final tol = math.max(1e-6, diag * 1e-6);
      final first = pts.first;
      final last = pts.last;
      if ((first.x - last.x).abs() <= tol && (first.y - last.y).abs() <= tol) {
        closed = true;
        pts.removeLast();
        if (z.length == pts.length + 1) z.removeLast();
      }
    }
    if (pts.length < 2) return;
    _polylines.add(DxfPolyline(
      layer: layer,
      points: List<SitePoint>.unmodifiable(pts),
      zs: List<double>.unmodifiable(z),
      closed: closed,
    ));
  }

  void addEntity(String type, List<({int code, String value})> props) {
    final layer = _str(props, 8) ?? '0';
    switch (type) {
      case 'LINE':
        {
          final x1 = _num(props, 10);
          final y1 = _num(props, 20);
          final x2 = _num(props, 11);
          final y2 = _num(props, 21);
          if (x1 == null || y1 == null || x2 == null || y2 == null) return;
          _addPolyline(
            layer,
            <SitePoint>[SitePoint(x1, y1), SitePoint(x2, y2)],
            <double>[_num(props, 30) ?? 0, _num(props, 31) ?? 0],
            false,
          );
          break;
        }
      case 'LWPOLYLINE':
        {
          final flags = _int(props, 70) ?? 0;
          final elev = _num(props, 38) ?? 0;
          final pts = <SitePoint>[];
          final zs = <double>[];
          double? curX;
          for (final p in props) {
            if (p.code == 10) {
              curX = double.tryParse(p.value);
            } else if (p.code == 20) {
              final y = double.tryParse(p.value);
              if (curX != null && y != null) {
                pts.add(SitePoint(curX, y));
                zs.add(elev);
              }
              curX = null;
            }
          }
          if (pts.length >= 2) {
            _addPolyline(layer, pts, zs, flags & 1 != 0);
          }
          break;
        }
      case 'POINT':
        {
          final x = _num(props, 10);
          final y = _num(props, 20);
          if (x == null || y == null) return;
          _marks.add(DxfMark(
            layer: layer,
            position: SitePoint(x, y),
            z: _num(props, 30) ?? 0,
          ));
          break;
        }
      case 'CIRCLE':
        {
          final x = _num(props, 10);
          final y = _num(props, 20);
          final r = _num(props, 40);
          if (x == null || y == null || r == null || r <= 0) return;
          _circles.add(DxfCircle(
            layer: layer,
            center: SitePoint(x, y),
            radius: r,
            z: _num(props, 30) ?? 0,
          ));
          break;
        }
      case 'TEXT':
        {
          final x = _num(props, 10);
          final y = _num(props, 20);
          final text = _rawStr(props, 1) ?? '';
          if (x == null || y == null || text.trim().isEmpty) return;
          var px = x;
          var py = y;
          final halign = _int(props, 72) ?? 0;
          final valign = _int(props, 73) ?? 0;
          if (halign != 0 || valign != 0) {
            final ax = _num(props, 11);
            final ay = _num(props, 21);
            if (ax != null && ay != null) {
              px = ax;
              py = ay;
            }
          }
          _labels.add(DxfLabel(
            layer: layer,
            position: SitePoint(px, py),
            text: text.trim(),
            height: _num(props, 40) ?? 0,
          ));
          break;
        }
      case 'MTEXT':
        {
          final x = _num(props, 10);
          final y = _num(props, 20);
          if (x == null || y == null) return;
          final chunk = StringBuffer();
          for (final p in props) {
            if (p.code == 3) chunk.write(p.value);
          }
          chunk.write(_rawStr(props, 1) ?? '');
          final text = _cleanMText(chunk.toString());
          if (text.isEmpty) return;
          _labels.add(DxfLabel(
            layer: layer,
            position: SitePoint(x, y),
            text: text,
            height: _num(props, 40) ?? 0,
          ));
          break;
        }
    }
  }

  static String _cleanMText(String raw) {
    var s = raw.replaceAll(RegExp(r'\\[Pp]'), ' ');
    s = s.replaceAll(RegExp(r'\\[A-Za-z][^;\\]*;'), '');
    s = s.replaceAll(RegExp(r'[{}]'), '');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  DxfDrawing build() => DxfDrawing(
        polylines: List<DxfPolyline>.unmodifiable(_polylines),
        circles: List<DxfCircle>.unmodifiable(_circles),
        marks: List<DxfMark>.unmodifiable(_marks),
        labels: List<DxfLabel>.unmodifiable(_labels),
      );
}

/// نتيجة قراءة ملف الرفع المساحي (حدود + مناسيب/كنتور + مياه وطاقة).
class SurveyImportResult {
  final List<SitePoint>? boundary;
  final double areaM2;
  final SiteElevationGrid? elevationGrid;
  final SitePoint? waterSource;
  final SitePoint? powerSource;
  final String? boundaryLayer;
  final double? minElevationM;
  final double? maxElevationM;
  final int contourCount;
  final int elevationSampleCount;
  final List<String> issues;

  const SurveyImportResult({
    required this.boundary,
    required this.areaM2,
    this.elevationGrid,
    this.waterSource,
    this.powerSource,
    this.boundaryLayer,
    this.minElevationM,
    this.maxElevationM,
    this.contourCount = 0,
    this.elevationSampleCount = 0,
    this.issues = const <String>[],
  });

  bool get hasBoundary => boundary != null;
}

/// استخراج بيانات الموقع من ملف الرفع المساحي DXF.
///
/// يختار أكبر خط مغلق كحدود للأرض (مع تفضيل الطبقات المسماة حدود/BOUNDARY)،
/// ويبني شبكة مناسيب من الكنتور أو النقاط المنسوبة، ويحدد موقع مصدر المياه
/// ونقطة الطاقة من أسماء الطبقات أو النصوص.
class SurveyDxfImport {
  SurveyDxfImport._();

  static const List<String> _boundaryWords = <String>[
    'boundary', 'bound', 'border', 'parcel', 'plot', 'field', 'site',
    'حدود', 'قطعة', 'قطعه', 'حوض', 'حقل', 'ارض', 'أرض',
  ];
  static const List<String> _waterHints = <String>[
    'water', 'well', 'pump', 'مياه', 'ماء', 'بئر', 'مضخ',
  ];
  static const List<String> _powerHints = <String>[
    'power', 'elec', 'solar', 'panel', 'energy', 'كهرب', 'طاق', 'شمس',
  ];
  static const List<String> _contourWords = <String>[
    'contour', 'contur', 'cont', 'level', 'elev', 'topo', 'كنتور', 'كونتور',
    'منسوب', 'مناسيب',
  ];
  static const List<String> _spotWords = <String>[
    'level', 'spot', 'elev', 'bench', 'منسوب', 'مناسيب',
  ];
  static final RegExp _labelNumber =
      RegExp(r'^([+-]?\d+(?:[.,]\d+)?)\s*(?:m|M|م)?$');

  /// يحلل محتوى ملف DXF نصي ويستخرج حدود الأرض والمناسيب والمياه والطاقة.
  static SurveyImportResult parse(String content) {
    final drawing = DxfAsciiReader.read(content);
    if (drawing.isEmpty) {
      throw const FormatException('الملف مش DXF نصي صالح أو مافيهوش عناصر.');
    }
    final issues = <String>[];
    final boundaryResult = _pickBoundary(drawing);
    final boundary = boundaryResult?.points;
    final area = boundary == null ? 0.0 : SitePlanDxf.polygonAreaM2(boundary);

    if (boundary == null) {
      issues.add(
          'مفيش حدود أرض مغلقة في الملف — ارسم حدود الأرض كخط مغلق (LWPOLYLINE/POLYLINE) أو خطوط LINE مقفولة.');
    }

    final extent = _extentOf(drawing, boundary);
    final tol = math.max(0.5, extent.diagonal * 0.01);

    final water = _findMarker(drawing, _waterHints, _powerHints);
    final power = _findMarker(drawing, _powerHints, const <String>[]);

    final elevations = _extractElevations(
      drawing,
      boundary,
      boundaryResult?.source,
      tol,
      issues,
    );

    if (boundary != null && area > 50e6) {
      issues.add('مساحة الأرض كبيرة جدًا (${DxfBuilder.fmt(area / 10000, 1)} هكتار) — راجع وحدة الرسم في الملف؛ لازم تكون بالمتر.');
    }

    return SurveyImportResult(
      boundary: boundary,
      areaM2: area,
      elevationGrid: elevations.grid,
      waterSource: water,
      powerSource: power,
      boundaryLayer: boundaryResult?.source?.layer,
      minElevationM: elevations.minZ,
      maxElevationM: elevations.maxZ,
      contourCount: elevations.contourCount,
      elevationSampleCount: elevations.sampleCount,
      issues: List<String>.unmodifiable(issues),
    );
  }

  static bool _matchesAny(String text, List<String> words) {
    final l = text.toLowerCase();
    for (final w in words) {
      if (l.contains(w)) return true;
    }
    return false;
  }

  static double _dist(SitePoint a, SitePoint b) =>
      math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  static List<SitePoint> _cleanPoints(List<SitePoint> pts) {
    final out = <SitePoint>[];
    for (final p in pts) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      if (out.isEmpty || _dist(out.last, p) > 1e-9) out.add(p);
    }
    return out;
  }

  static ({List<SitePoint> points, DxfPolyline? source})? _pickBoundary(
      DxfDrawing drawing) {
    final candidates =
        <({List<SitePoint> points, double area, bool hinted, DxfPolyline source})>[];
    for (final poly in drawing.polylines) {
      if (poly.points.length < 3) continue;
      if (!poly.closed) continue;
      final pts = _cleanPoints(poly.points);
      if (pts.length < 3) continue;
      final area = SitePlanDxf.polygonAreaM2(pts);
      if (!area.isFinite || area <= 1e-6) continue;
      candidates.add((
        points: pts,
        area: area,
        hinted: _matchesAny(poly.layer, _boundaryWords),
        source: poly,
      ));
    }
    if (candidates.isNotEmpty) {
      final hinted = candidates.where((c) => c.hinted).toList();
      final pool = hinted.isNotEmpty ? hinted : candidates;
      pool.sort((a, b) => b.area.compareTo(a.area));
      return (points: pool.first.points, source: pool.first.source);
    }

    // خط مفتوح على طبقة حدود → نغلقه.
    final hintedOpen = drawing.polylines
        .where((p) =>
            p.points.length >= 3 && _matchesAny(p.layer, _boundaryWords))
        .toList()
      ..sort((a, b) => _bboxArea(b.points).compareTo(_bboxArea(a.points)));
    if (hintedOpen.isNotEmpty) {
      final pts = _cleanPoints(hintedOpen.first.points);
      if (pts.length >= 3 && SitePlanDxf.polygonAreaM2(pts) > 1e-6) {
        return (points: pts, source: hintedOpen.first);
      }
    }

    // محاولة تجميع خطوط LINE في حلقة مغلقة.
    final loop = _findLargestLineLoop(drawing);
    if (loop != null) return (points: loop, source: null);
    return null;
  }

  static double _bboxArea(List<SitePoint> pts) {
    if (pts.isEmpty) return 0;
    final minX = pts.map((p) => p.x).reduce(math.min);
    final maxX = pts.map((p) => p.x).reduce(math.max);
    final minY = pts.map((p) => p.y).reduce(math.min);
    final maxY = pts.map((p) => p.y).reduce(math.max);
    return (maxX - minX) * (maxY - minY);
  }

  static List<SitePoint>? _findLargestLineLoop(DxfDrawing drawing) {
    final segments = <({SitePoint a, SitePoint b, String layer})>[];
    for (final pl in drawing.polylines) {
      if (pl.points.length == 2 && !pl.closed) {
        segments.add((a: pl.points[0], b: pl.points[1], layer: pl.layer));
      }
      if (segments.length >= 6000) break;
    }
    if (segments.length < 3) return null;
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final s in segments) {
      for (final p in <SitePoint>[s.a, s.b]) {
        if (p.x < minX) minX = p.x;
        if (p.x > maxX) maxX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.y > maxY) maxY = p.y;
      }
    }
    final diag = math.sqrt((maxX - minX) * (maxX - minX) + (maxY - minY) * (maxY - minY));
    final tol = math.max(1e-3, diag * 1e-5);
    String key(SitePoint p) =>
        '${(p.x / tol).round()}_${(p.y / tol).round()}';
    final positions = <String, SitePoint>{};
    final adjacency = <String, List<({String next, int seg, bool hinted})>>{};
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      if (_dist(s.a, s.b) <= tol) continue;
      final ka = key(s.a), kb = key(s.b);
      if (ka == kb) continue;
      positions.putIfAbsent(ka, () => s.a);
      positions.putIfAbsent(kb, () => s.b);
      final hinted = _matchesAny(s.layer, _boundaryWords);
      adjacency.putIfAbsent(ka, () => []).add((next: kb, seg: i, hinted: hinted));
      adjacency.putIfAbsent(kb, () => []).add((next: ka, seg: i, hinted: hinted));
    }

    final visited = <String>{};
    ({List<SitePoint> points, double area, bool hinted})? best;
    for (final start in adjacency.keys) {
      if (visited.contains(start)) continue;
      // نجمع المكوّن المتصل أولًا.
      final component = <String>[];
      final stack = <String>[start];
      visited.add(start);
      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        component.add(cur);
        for (final e in adjacency[cur]!) {
          if (visited.add(e.next)) stack.add(e.next);
        }
      }
      if (component.length < 3) continue;
      final isCycle = component.every((k) => adjacency[k]!.length == 2);
      if (!isCycle) continue;
      // نمشي حول الحلقة.
      final ring = <SitePoint>[];
      var hinted = false;
      var prev = '';
      var cur = start;
      for (var step = 0; step < component.length; step++) {
        final edges = adjacency[cur]!;
        final edge = edges.first.next == prev ? edges.last : edges.first;
        if (edge.hinted) hinted = true;
        ring.add(positions[cur]!);
        final next = edge.next;
        prev = cur;
        cur = next;
        if (cur == start) break;
      }
      if (cur != start || ring.length < 3) continue;
      final area = SitePlanDxf.polygonAreaM2(ring);
      if (area <= 1e-6) continue;
      if (best == null ||
          (hinted && !best.hinted) ||
          (hinted == best.hinted && area > best.area)) {
        best = (points: ring, area: area, hinted: hinted);
      }
    }
    return best?.points;
  }

  static ({double diagonal}) _extentOf(
      DxfDrawing drawing, List<SitePoint>? boundary) {
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    void add(SitePoint p) {
      if (!p.x.isFinite || !p.y.isFinite) return;
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }

    if (boundary != null) {
      boundary.forEach(add);
    } else {
      for (final pl in drawing.polylines) {
        if (pl.points.isEmpty) continue;
        add(pl.points.first);
        add(pl.points.last);
      }
      for (final c in drawing.circles) {
        add(c.center);
      }
      for (final m in drawing.marks) {
        add(m.position);
      }
      for (final l in drawing.labels) {
        add(l.position);
      }
    }
    if (!minX.isFinite) return (diagonal: 1.0);
    final diag = math.sqrt((maxX - minX) * (maxX - minX) + (maxY - minY) * (maxY - minY));
    return (diagonal: diag <= 0 ? 1.0 : diag);
  }

  static SitePoint? _findMarker(
    DxfDrawing drawing,
    List<String> hints,
    List<String> excludeHints,
  ) {
    SitePoint? best;
    var bestPriority = 0;
    void consider(SitePoint p, int priority) {
      if (priority > bestPriority) {
        best = p;
        bestPriority = priority;
      }
    }

    for (final c in drawing.circles) {
      if (_matchesAny(c.layer, excludeHints)) continue;
      if (_matchesAny(c.layer, hints)) consider(c.center, 3);
    }
    for (final m in drawing.marks) {
      if (_matchesAny(m.layer, excludeHints)) continue;
      if (_matchesAny(m.layer, hints)) consider(m.position, 3);
    }
    for (final l in drawing.labels) {
      if (_matchesAny(l.layer, excludeHints) ||
          _matchesAny(l.text, excludeHints)) {
        continue;
      }
      if (_matchesAny(l.layer, hints) || _matchesAny(l.text, hints)) {
        consider(l.position, 2);
      }
    }
    for (final pl in drawing.polylines) {
      if (pl.points.isEmpty) continue;
      if (_matchesAny(pl.layer, excludeHints)) continue;
      if (_matchesAny(pl.layer, hints)) consider(pl.points.first, 1);
    }
    return best;
  }

  static double? _layerElevation(String layer) {
    final l = layer.trim();
    if (l.isEmpty || l == '0') return null;
    if (_matchesAny(l, _contourWords)) {
      final matches = RegExp(r'-?\d+(?:\.\d+)?').allMatches(l).toList();
      if (matches.isEmpty) return null;
      return double.tryParse(matches.last.group(0)!);
    }
    // اسم طبقة رقمي مثل "12.50" أو "L12" أو "Z-12.5".
    final match =
        RegExp(r'^[A-Za-z]{0,2}[-_ ]?\d+(?:\.\d+)?$').firstMatch(l);
    if (match != null) return double.tryParse(l.replaceAll(RegExp(r'^[A-Za-z]{0,2}[-_ ]?'), ''));
    return null;
  }

  static double? _numericLabel(String text) {
    final match = _labelNumber.firstMatch(text.trim());
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (value == null || !value.isFinite || value.abs() > 20000) return null;
    return value;
  }

  static double? _distToPolyline(
    SitePoint p,
    List<SitePoint> line, {
    required double maxDistance,
  }) {
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final q in line) {
      if (q.x < minX) minX = q.x;
      if (q.x > maxX) maxX = q.x;
      if (q.y < minY) minY = q.y;
      if (q.y > maxY) maxY = q.y;
    }
    if (p.x < minX - maxDistance ||
        p.x > maxX + maxDistance ||
        p.y < minY - maxDistance ||
        p.y > maxY + maxDistance) {
      return null;
    }
    var best = double.infinity;
    final count = line.length;
    final segmentCount = count > 1 ? count - 1 : 0;
    for (var i = 0; i < segmentCount; i++) {
      final a = line[i];
      final b = line[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len2 = dx * dx + dy * dy;
      double t = 0;
      if (len2 > 0) {
        t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2;
        if (t < 0) t = 0;
        if (t > 1) t = 1;
      }
      final qx = a.x + t * dx;
      final qy = a.y + t * dy;
      final d = math.sqrt((p.x - qx) * (p.x - qx) + (p.y - qy) * (p.y - qy));
      if (d < best) best = d;
      if (best <= 1e-9) break;
    }
    return best <= maxDistance ? best : null;
  }

  static ({
    SiteElevationGrid? grid,
    int contourCount,
    int sampleCount,
    double? minZ,
    double? maxZ,
  }) _extractElevations(
    DxfDrawing drawing,
    List<SitePoint>? boundary,
    DxfPolyline? boundarySource,
    double tolerance,
    List<String> issues,
  ) {
    final candidates = <int>[];
    for (var i = 0; i < drawing.polylines.length; i++) {
      final pl = drawing.polylines[i];
      if (identical(pl, boundarySource)) continue;
      if (pl.points.length < 2) continue;
      if (_matchesAny(pl.layer, _boundaryWords)) continue;
      if (_matchesAny(pl.layer, _waterHints) ||
          _matchesAny(pl.layer, _powerHints)) {
        continue;
      }
      candidates.add(i);
    }

    final assigned = <int, double>{};
    final constantZ = <int, bool>{};
    for (final i in candidates) {
      final pl = drawing.polylines[i];
      final zs = pl.zs;
      final hasZ = zs.isNotEmpty && zs.any((z) => z.abs() > 1e-9);
      if (hasZ) {
        assigned[i] = zs.first;
        constantZ[i] =
            zs.every((z) => (z - zs.first).abs() < 1e-9) || zs.length != pl.points.length;
        continue;
      }
      final layerZ = _layerElevation(pl.layer);
      if (layerZ != null) {
        assigned[i] = layerZ;
        constantZ[i] = true;
      }
    }

    final numericLabels = <({int index, double value})>[];
    for (var i = 0; i < drawing.labels.length; i++) {
      final label = drawing.labels[i];
      if (_matchesAny(label.layer, _waterHints) ||
          _matchesAny(label.layer, _powerHints)) {
        continue;
      }
      final v = _numericLabel(label.text);
      if (v != null) numericLabels.add((index: i, value: v));
    }

    final consumed = <int>{};
    for (final nl in numericLabels) {
      final label = drawing.labels[nl.index];
      final tol = math.max(label.height * 3, tolerance);
      var bestDist = double.infinity;
      int? bestIdx;
      for (final i in candidates) {
        if (assigned.containsKey(i)) continue;
        final d = _distToPolyline(label.position, drawing.polylines[i].points,
            maxDistance: tol);
        if (d != null && d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      if (bestIdx != null) {
        assigned[bestIdx] = nl.value;
        constantZ[bestIdx] = true;
        consumed.add(nl.index);
      }
    }
    // النصوص القريبة من كنتور له منسوب بالفعل تُعتبر تسميات كنتور.
    for (final nl in numericLabels) {
      if (consumed.contains(nl.index)) continue;
      final label = drawing.labels[nl.index];
      final tol = math.max(label.height * 3, tolerance);
      for (final i in assigned.keys) {
        final d = _distToPolyline(label.position, drawing.polylines[i].points,
            maxDistance: tol);
        if (d != null) {
          consumed.add(nl.index);
          break;
        }
      }
    }

    final samples = <({double x, double y, double z})>[];
    var contourCount = 0;
    for (final entry in assigned.entries) {
      contourCount++;
      final pl = drawing.polylines[entry.key];
      final n = pl.points.length;
      final stride = math.max(1, (n / 200).ceil());
      double zAt(int k) {
        if (constantZ[entry.key] == true || pl.zs.length != n) return entry.value;
        return pl.zs[k];
      }

      for (var k = 0; k < n; k += stride) {
        samples.add((x: pl.points[k].x, y: pl.points[k].y, z: zAt(k)));
      }
      if (n > 1 && (n - 1) % stride != 0) {
        samples.add((x: pl.points.last.x, y: pl.points.last.y, z: zAt(n - 1)));
      }
    }
    for (final mark in drawing.marks) {
      if (mark.z.abs() > 1e-9) {
        samples.add((x: mark.position.x, y: mark.position.y, z: mark.z));
      }
    }

    // نقاط منسوب من النصوص (اختياري): على طبقة مناسيب، أو لو مفيش أي مناسيب.
    final freeLabels = <({int index, double value})>[
      for (final nl in numericLabels)
        if (!consumed.contains(nl.index)) nl,
    ];
    if (freeLabels.isNotEmpty) {
      final anyOnLevelLayer = freeLabels.any(
          (nl) => _matchesAny(drawing.labels[nl.index].layer, _spotWords));
      if (anyOnLevelLayer || (samples.isEmpty && freeLabels.length >= 3)) {
        for (final nl in freeLabels) {
          final label = drawing.labels[nl.index];
          if (anyOnLevelLayer &&
              !_matchesAny(label.layer, _spotWords)) {
            continue;
          }
          samples.add(
              (x: label.position.x, y: label.position.y, z: nl.value));
        }
      }
    }

    double? minZ;
    double? maxZ;
    if (samples.isNotEmpty) {
      minZ = samples.map((s) => s.z).reduce(math.min);
      maxZ = samples.map((s) => s.z).reduce(math.max);
    }

    SiteElevationGrid? grid;
    if (samples.length >= 3 && boundary != null) {
      final minX = boundary.map((p) => p.x).reduce(math.min);
      final maxX = boundary.map((p) => p.x).reduce(math.max);
      final minY = boundary.map((p) => p.y).reduce(math.min);
      final maxY = boundary.map((p) => p.y).reduce(math.max);
      if (maxX > minX && maxY > minY) {
        grid = _gridFromSamples(samples, minX, maxX, minY, maxY);
      }
    } else if (samples.isNotEmpty && boundary == null) {
      issues.add('مفيش حدود أرض، فمش ممكن بناء شبكة مناسيب من البيانات المستخرجة.');
    } else if (samples.isNotEmpty) {
      issues.add(
          'المناسيب في الملف غير كافية لبناء شبكة مناسيب (مطلوب 3 نقاط على الأقل).');
    }
    if (samples.isEmpty) {
      issues.add(
          'مفيش مناسيب أو كنتور في الملف — هيتم افتراض سطح مستوٍ عند منسوب سطح الحقل.');
    }
    return (
      grid: grid,
      contourCount: contourCount,
      sampleCount: samples.length,
      minZ: minZ,
      maxZ: maxZ,
    );
  }

  /// شبكة مناسيب منتظمة (بحد أقصى 13×13) من عينات (x,y,z) بطريقة عكس المسافة.
  static SiteElevationGrid _gridFromSamples(
    List<({double x, double y, double z})> samples,
    double minX,
    double maxX,
    double minY,
    double maxY,
  ) {
    const maxSide = 13;
    final width = maxX - minX;
    final height = maxY - minY;
    final maxDim = math.max(width, height);
    final cols = math.max(2, math.min(maxSide, (width / maxDim * (maxSide - 1)).round() + 1));
    final rows = math.max(2, math.min(maxSide, (height / maxDim * (maxSide - 1)).round() + 1));
    final stride = math.max(1, (samples.length / 1200).ceil());
    final pts = <({double x, double y, double z})>[
      for (var i = 0; i < samples.length; i += stride) samples[i],
    ];
    final out = <List<double>>[];
    for (var r = 0; r < rows; r++) {
      final y = maxY - r * height / (rows - 1);
      final row = <double>[];
      for (var c = 0; c < cols; c++) {
        final x = minX + c * width / (cols - 1);
        row.add(_idw(pts, x, y));
      }
      out.add(row);
    }
    return SiteElevationGrid(out);
  }

  static double _idw(
    List<({double x, double y, double z})> pts,
    double x,
    double y,
  ) {
    const k = 8;
    final bestD = List<double>.filled(k, double.infinity);
    final bestZ = List<double>.filled(k, 0);
    var count = 0;
    for (final p in pts) {
      final dx = p.x - x;
      final dy = p.y - y;
      final d2 = dx * dx + dy * dy;
      if (d2 < 1e-12) return p.z;
      if (count < k) {
        bestD[count] = d2;
        bestZ[count] = p.z;
        count++;
        if (count == k) {
          // ترتيب تصاعدي مرة واحدة عند الامتلاء.
          _sortPairs(bestD, bestZ, k);
        }
        continue;
      }
      if (d2 < bestD[k - 1]) {
        var pos = k - 1;
        while (pos > 0 && bestD[pos - 1] > d2) {
          bestD[pos] = bestD[pos - 1];
          bestZ[pos] = bestZ[pos - 1];
          pos--;
        }
        bestD[pos] = d2;
        bestZ[pos] = p.z;
      }
    }
    if (count < k) {
      _sortPairs(bestD, bestZ, count);
    }
    var weighted = 0.0;
    var totalWeight = 0.0;
    for (var i = 0; i < count; i++) {
      final w = 1 / bestD[i];
      weighted += bestZ[i] * w;
      totalWeight += w;
    }
    return totalWeight > 0 ? weighted / totalWeight : 0;
  }

  static void _sortPairs(List<double> d, List<double> z, int count) {
    for (var i = 1; i < count; i++) {
      final kd = d[i];
      final kz = z[i];
      var j = i - 1;
      while (j >= 0 && d[j] > kd) {
        d[j + 1] = d[j];
        z[j + 1] = z[j];
        j--;
      }
      d[j + 1] = kd;
      z[j + 1] = kz;
    }
  }
}
