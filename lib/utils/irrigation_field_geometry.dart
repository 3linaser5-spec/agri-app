import 'dart:math' as math;

/// A finite, immutable point in a local metric coordinate system (meters).
class PointM {
  PointM(this.x, this.y) {
    if (!x.isFinite || !y.isFinite) {
      throw ArgumentError('Point coordinates must be finite.');
    }
  }

  final double x;
  final double y;
}

/// A non-zero-length segment between two metric points.
class SegmentM {
  SegmentM(this.start, this.end) {
    if (length <= IrrigationZone.geometryToleranceM) {
      throw ArgumentError('A segment must have positive length.');
    }
  }

  final PointM start;
  final PointM end;

  double get length =>
      math.sqrt(math.pow(end.x - start.x, 2) + math.pow(end.y - start.y, 2));
}

/// A vertical row location and the field portions irrigated at that x value.
class IrrigationRowLocation {
  IrrigationRowLocation({required this.x, required Iterable<SegmentM> segments})
    : segments = List<SegmentM>.unmodifiable(segments);

  final double x;
  final List<SegmentM> segments;
}

/// A simple polygon whose vertices are local (x, y) coordinates in meters.
///
/// Vertices may be clockwise or counter-clockwise. The first vertex must not
/// be repeated at the end; the polygon closes automatically.
class IrrigationZone {
  IrrigationZone(Iterable<PointM> vertices)
    : vertices = List<PointM>.unmodifiable(vertices) {
    _validate();
  }

  /// Absolute tolerance in meters for geometric comparisons.
  static const double geometryToleranceM = 1e-9;

  /// Minimum accepted absolute shoelace area in square meters.
  static const double minimumAreaM2 = 1e-9;

  final List<PointM> vertices;

  double get minX => vertices.map((point) => point.x).reduce(math.min);
  double get maxX => vertices.map((point) => point.x).reduce(math.max);
  double get minY => vertices.map((point) => point.y).reduce(math.min);
  double get maxY => vertices.map((point) => point.y).reduce(math.max);

  /// Signed shoelace area, in square meters (negative for clockwise vertices).
  double get signedAreaM2 => _signedArea(vertices);

  /// Absolute shoelace area, in square meters.
  double get areaM2 => signedAreaM2.abs();

  /// Returns true if these zones overlap in area or touch/cross at their edges.
  bool intersectsOrOverlaps(IrrigationZone other) {
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      for (var j = 0; j < other.vertices.length; j++) {
        final c = other.vertices[j];
        final d = other.vertices[(j + 1) % other.vertices.length];
        if (_segmentsIntersect(a, b, c, d, _toleranceFor(this, other))) {
          return true;
        }
      }
    }

    // With no boundary crossings, one interior vertex detects containment.
    return _locatePoint(vertices.first, other) == _PointLocation.inside ||
        _locatePoint(other.vertices.first, this) == _PointLocation.inside;
  }

  /// Clips the polygon at x and returns its positive-length interior intervals.
  ///
  /// Tangencies and intervals lying on the polygon boundary are omitted. A
  /// concave zone may produce multiple intervals for the same x coordinate.
  List<SegmentM> clipVertical(double x) {
    if (!x.isFinite) {
      throw ArgumentError.value(x, 'x', 'Must be finite.');
    }
    final tolerance = _toleranceFor(this);
    if (x < minX - tolerance || x > maxX + tolerance) {
      return const <SegmentM>[];
    }

    // Snap near-vertex values to the exact vertex x to preserve half-open
    // crossing behavior at scan lines that pass through polygon vertices.
    var scanX = x;
    for (final point in vertices) {
      if ((scanX - point.x).abs() <= tolerance) {
        scanX = point.x;
        break;
      }
    }

    final intersections = <double>[];
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      final dx = b.x - a.x;
      if (dx.abs() <= tolerance) {
        // A vertical boundary edge is not an interior crossing.
        continue;
      }
      final lowerX = math.min(a.x, b.x);
      final upperX = math.max(a.x, b.x);
      if (scanX < lowerX || scanX >= upperX) {
        continue;
      }
      final fraction = (scanX - a.x) / dx;
      intersections.add(a.y + fraction * (b.y - a.y));
    }
    intersections.sort();

    final segments = <SegmentM>[];
    for (var i = 0; i + 1 < intersections.length; i += 2) {
      final lowY = intersections[i];
      final highY = intersections[i + 1];
      if (highY - lowY <= tolerance) {
        continue;
      }
      final midpoint = PointM(scanX, (lowY + highY) / 2);
      if (_locatePoint(midpoint, this) != _PointLocation.inside) {
        continue;
      }
      segments.add(SegmentM(PointM(scanX, lowY), PointM(scanX, highY)));
    }
    return List<SegmentM>.unmodifiable(segments);
  }

  /// Generates evenly spaced x locations across the zone bounds.
  ///
  /// The row count is chosen to keep spacing close to [rowSpacingM] while
  /// centering the layout: when there is room, both outside offsets are half
  /// of the resulting regular spacing. Each location includes its vertical
  /// interior segments; an empty segment list denotes a tangent-only row.
  List<IrrigationRowLocation> generateRows(double rowSpacingM) {
    if (!rowSpacingM.isFinite || rowSpacingM <= 0) {
      throw ArgumentError.value(
        rowSpacingM,
        'rowSpacingM',
        'Must be finite and greater than zero.',
      );
    }
    final width = maxX - minX;
    if (width <= _toleranceFor(this)) {
      return const <IrrigationRowLocation>[];
    }
    final count = math.max(1, (width / rowSpacingM).round());
    final actualSpacing = width / count;
    return List<IrrigationRowLocation>.unmodifiable(
      List<IrrigationRowLocation>.generate(count, (index) {
        final x = minX + actualSpacing * (index + 0.5);
        return IrrigationRowLocation(x: x, segments: clipVertical(x));
      }),
    );
  }

  void _validate() {
    if (vertices.length < 3) {
      throw ArgumentError('A zone requires at least three vertices.');
    }
    final tolerance = _toleranceFor(this);
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      if (_distance(a, b) <= tolerance) {
        throw ArgumentError('A zone cannot contain a zero-length edge.');
      }
      for (var j = i + 1; j < vertices.length; j++) {
        if (_distance(a, vertices[j]) <= tolerance) {
          throw ArgumentError('A zone cannot repeat a vertex.');
        }
      }
    }

    final area = _signedArea(vertices);
    if (!area.isFinite || area.abs() <= minimumAreaM2) {
      throw ArgumentError('A zone must have positive area above the minimum.');
    }

    // Adjacent collinear edges may continue straight, but must not fold back
    // over one another beyond their shared vertex.
    for (var i = 0; i < vertices.length; i++) {
      final previous = vertices[(i - 1 + vertices.length) % vertices.length];
      final current = vertices[i];
      final next = vertices[(i + 1) % vertices.length];
      final incomingBack = PointM(
        previous.x - current.x,
        previous.y - current.y,
      );
      final outgoing = PointM(next.x - current.x, next.y - current.y);
      if (_crossVectors(incomingBack, outgoing).abs() <= tolerance &&
          _dot(incomingBack, outgoing) > tolerance) {
        throw ArgumentError('Adjacent zone edges cannot overlap.');
      }
    }

    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      for (var j = i + 1; j < vertices.length; j++) {
        // Neighboring edges share an endpoint by definition.
        if (j == i + 1 || (i == 0 && j == vertices.length - 1)) {
          continue;
        }
        final c = vertices[j];
        final d = vertices[(j + 1) % vertices.length];
        if (_segmentsIntersect(a, b, c, d, tolerance)) {
          throw ArgumentError('A zone cannot self-intersect or self-touch.');
        }
      }
    }
  }
}

/// Throws when any pair of zones overlaps in area or touches at the boundary.
void validateZonesDisjoint(Iterable<IrrigationZone> zones) {
  final list = zones.toList(growable: false);
  for (var i = 0; i < list.length; i++) {
    for (var j = i + 1; j < list.length; j++) {
      if (list[i].intersectsOrOverlaps(list[j])) {
        throw ArgumentError('Irrigation zones must be separate and disjoint.');
      }
    }
  }
}

/// One independently installed drip lateral along a positive-length segment.
class DripLateralGeometry {
  const DripLateralGeometry({
    required this.zoneIndex,
    required this.rowX,
    required this.segment,
  });

  final int zoneIndex;
  final double rowX;
  final SegmentM segment;

  double get lengthM => segment.length;

  /// Includes a plant at each segment end, following floor(length / spacing)+1.
  int plantsCount(double plantSpacingM) {
    _validatePositiveFinite(plantSpacingM, 'plantSpacingM');
    return (lengthM / plantSpacingM).floor() + 1;
  }
}

/// A unified, immutable layout of rows and drip laterals across zones.
class DripFieldLayout {
  DripFieldLayout._({
    required Iterable<IrrigationZone> zones,
    required Iterable<DripLateralGeometry> laterals,
    required this.rowSpacingM,
    required this.plantSpacingM,
    required this.rowCount,
  }) : zones = List<IrrigationZone>.unmodifiable(zones),
       laterals = List<DripLateralGeometry>.unmodifiable(laterals);

  factory DripFieldLayout.fromZones({
    required List<IrrigationZone> zones,
    required double rowSpacingM,
    required double plantSpacingM,
  }) {
    if (zones.isEmpty) {
      throw ArgumentError('يجب تحديد منطقة ري واحدة على الأقل.');
    }
    _validatePositiveFinite(rowSpacingM, 'rowSpacingM');
    _validatePositiveFinite(plantSpacingM, 'plantSpacingM');
    validateZonesDisjoint(zones);

    final laterals = <DripLateralGeometry>[];
    var nonEmptyRowCount = 0;
    for (var zoneIndex = 0; zoneIndex < zones.length; zoneIndex++) {
      final rows = zones[zoneIndex].generateRows(rowSpacingM);
      for (final row in rows) {
        if (row.segments.isNotEmpty) {
          nonEmptyRowCount++;
        }
        for (final segment in row.segments) {
          if (segment.length > 0) {
            laterals.add(
              DripLateralGeometry(
                zoneIndex: zoneIndex,
                rowX: row.x,
                segment: segment,
              ),
            );
          }
        }
      }
    }

    return DripFieldLayout._(
      zones: zones,
      laterals: laterals,
      rowSpacingM: rowSpacingM,
      plantSpacingM: plantSpacingM,
      rowCount: nonEmptyRowCount,
    );
  }

  final List<IrrigationZone> zones;
  final List<DripLateralGeometry> laterals;
  final double rowSpacingM;
  final double plantSpacingM;

  /// Number of generated row positions having at least one interior segment.
  final int rowCount;

  double get areaM2 => zones.fold<double>(0, (sum, zone) => sum + zone.areaM2);

  int get totalPlants => laterals.fold<int>(
    0,
    (sum, lateral) => sum + lateral.plantsCount(plantSpacingM),
  );

  /// Splits consecutive laterals into approximately balanced adjacent sectors.
  ///
  /// Each sector receives at least one lateral. Cumulative plant targets are
  /// rounded from an even division, while reserving one lateral for every
  /// sector still to be assigned.
  List<List<DripLateralGeometry>> sectorGroups(int sectors) {
    if (sectors < 1 || sectors > laterals.length) {
      throw ArgumentError.value(
        sectors,
        'sectors',
        'Must be between one and the number of laterals.',
      );
    }

    final groups = <List<DripLateralGeometry>>[];
    var lateralIndex = 0;
    var cumulativePlants = 0;
    for (var sector = 0; sector < sectors; sector++) {
      final group = <DripLateralGeometry>[];
      final sectorsRemaining = sectors - sector - 1;
      final target = (totalPlants * (sector + 1) / sectors).round();
      while (lateralIndex < laterals.length - sectorsRemaining &&
          (group.isEmpty || cumulativePlants < target)) {
        final lateral = laterals[lateralIndex++];
        group.add(lateral);
        cumulativePlants += lateral.plantsCount(plantSpacingM);
      }
      groups.add(List<DripLateralGeometry>.unmodifiable(group));
    }
    return List<List<DripLateralGeometry>>.unmodifiable(groups);
  }

  /// Returns the plant total in each of [sectorGroups]'s adjacent sectors.
  List<int> sectorPlantCounts(int sectors) => List<int>.unmodifiable(
    sectorGroups(sectors).map(
      (group) => group.fold<int>(
        0,
        (sum, lateral) => sum + lateral.plantsCount(plantSpacingM),
      ),
    ),
  );

  int totalEmitters(int emittersPerPlant) {
    if (emittersPerPlant <= 0) {
      throw ArgumentError.value(
        emittersPerPlant,
        'emittersPerPlant',
        'يجب أن يكون عدد النقاطات لكل نبات أكبر من صفر.',
      );
    }
    return totalPlants * emittersPerPlant;
  }

  double get totalLateralLengthM =>
      laterals.fold<double>(0, (sum, lateral) => sum + lateral.lengthM);

  double get maxLateralLengthM => laterals.fold<double>(
    0,
    (maximum, lateral) => lateral.lengthM > maximum ? lateral.lengthM : maximum,
  );

  int get maxPlantCountPerLateral => laterals.fold<int>(0, (maximum, lateral) {
    final count = lateral.plantsCount(plantSpacingM);
    return count > maximum ? count : maximum;
  });
}

/// Parses semicolon-separated polygon vertices and pipe-separated zones.
///
/// Each point is written as `x,y` in meters. Returns null for blank input.
/// Only a period is accepted as the decimal separator.
List<IrrigationZone>? parseIrrigationZones(String text) {
  if (text.trim().isEmpty) {
    return null;
  }

  try {
    final zones = <IrrigationZone>[];
    for (final rawPolygon in text.split('|')) {
      final polygon = rawPolygon.trim();
      if (polygon.isEmpty) {
        throw const FormatException('يوجد مضلع فارغ في قائمة المناطق.');
      }
      final vertices = <PointM>[];
      for (final rawPoint in polygon.split(';')) {
        final coordinates = rawPoint.trim().split(',');
        if (coordinates.length != 2) {
          throw const FormatException(
            'صيغة النقطة غير صحيحة؛ استخدم x,y مع فاصلة عشرية بالنقطة.',
          );
        }
        final x = double.tryParse(coordinates[0].trim());
        final y = double.tryParse(coordinates[1].trim());
        if (x == null || y == null || !x.isFinite || !y.isFinite) {
          throw const FormatException(
            'إحداثيات غير صحيحة؛ استخدم أرقاماً مع النقطة للفواصل العشرية.',
          );
        }
        vertices.add(PointM(x, y));
      }
      zones.add(IrrigationZone(vertices));
    }
    validateZonesDisjoint(zones);
    return List<IrrigationZone>.unmodifiable(zones);
  } on FormatException catch (error) {
    throw FormatException('خطأ في قراءة مناطق الري: ${error.message}');
  } on ArgumentError catch (error) {
    throw FormatException('خطأ في هندسة مناطق الري: ${error.message}');
  }
}

void _validatePositiveFinite(double value, String name) {
  if (!value.isFinite || value <= 0) {
    throw ArgumentError.value(value, name, 'يجب أن تكون القيمة أكبر من صفر.');
  }
}

enum _PointLocation { outside, boundary, inside }

_PointLocation _locatePoint(PointM point, IrrigationZone zone) {
  final tolerance = _toleranceFor(zone);
  var inside = false;
  for (var i = 0; i < zone.vertices.length; i++) {
    final a = zone.vertices[i];
    final b = zone.vertices[(i + 1) % zone.vertices.length];
    if (_pointOnSegment(point, a, b, tolerance)) {
      return _PointLocation.boundary;
    }
    if ((a.y > point.y) != (b.y > point.y)) {
      final crossingX = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y);
      if (crossingX > point.x) {
        inside = !inside;
      }
    }
  }
  return inside ? _PointLocation.inside : _PointLocation.outside;
}

bool _segmentsIntersect(
  PointM a,
  PointM b,
  PointM c,
  PointM d,
  double tolerance,
) {
  final abC = _cross(a, b, c);
  final abD = _cross(a, b, d);
  final cdA = _cross(c, d, a);
  final cdB = _cross(c, d, b);
  final abTolerance = tolerance * math.max(1, _distance(a, b));
  final cdTolerance = tolerance * math.max(1, _distance(c, d));

  if (((abC > abTolerance && abD < -abTolerance) ||
          (abC < -abTolerance && abD > abTolerance)) &&
      ((cdA > cdTolerance && cdB < -cdTolerance) ||
          (cdA < -cdTolerance && cdB > cdTolerance))) {
    return true;
  }
  return (abC.abs() <= abTolerance && _pointOnSegment(c, a, b, tolerance)) ||
      (abD.abs() <= abTolerance && _pointOnSegment(d, a, b, tolerance)) ||
      (cdA.abs() <= cdTolerance && _pointOnSegment(a, c, d, tolerance)) ||
      (cdB.abs() <= cdTolerance && _pointOnSegment(b, c, d, tolerance));
}

bool _pointOnSegment(PointM point, PointM a, PointM b, double tolerance) {
  final crossTolerance = tolerance * math.max(1, _distance(a, b));
  return _cross(a, b, point).abs() <= crossTolerance &&
      point.x >= math.min(a.x, b.x) - tolerance &&
      point.x <= math.max(a.x, b.x) + tolerance &&
      point.y >= math.min(a.y, b.y) - tolerance &&
      point.y <= math.max(a.y, b.y) + tolerance;
}

double _signedArea(List<PointM> points) {
  final origin = points.first;
  var twiceArea = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    twiceArea +=
        (a.x - origin.x) * (b.y - origin.y) -
        (b.x - origin.x) * (a.y - origin.y);
  }
  return twiceArea / 2;
}

double _cross(PointM a, PointM b, PointM c) =>
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

double _crossVectors(PointM a, PointM b) => a.x * b.y - a.y * b.x;

double _dot(PointM a, PointM b) => a.x * b.x + a.y * b.y;

double _distance(PointM a, PointM b) =>
    math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

double _toleranceFor(IrrigationZone zone, [IrrigationZone? other]) {
  var scale = math.max(zone.maxX - zone.minX, zone.maxY - zone.minY);
  if (other != null) {
    scale = math.max(
      scale,
      math.max(other.maxX - other.minX, other.maxY - other.minY),
    );
  }
  return IrrigationZone.geometryToleranceM * math.max(1, scale);
}
