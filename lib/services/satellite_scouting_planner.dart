import 'dart:math' as math;

import '../models/satellite_monitoring_model.dart';

/// نقطة تفقد مقترحة من عينة NDVI منخفضة نسبيًا داخل حدود الحقل.
class SatelliteScoutingCheckpoint {
  final String sampleId;
  final double latitude;
  final double longitude;
  final double ndvi;

  const SatelliteScoutingCheckpoint({
    required this.sampleId,
    required this.latitude,
    required this.longitude,
    required this.ndvi,
  });

  Map<String, dynamic> toMap() => {
        'sample_id': sampleId,
        'latitude': latitude,
        'longitude': longitude,
        'ndvi': ndvi,
      };

  factory SatelliteScoutingCheckpoint.fromMap(Map<String, dynamic> map) =>
      SatelliteScoutingCheckpoint(
        sampleId: map['sample_id']?.toString() ?? '',
        latitude: _finiteNumber(map['latitude']) ?? double.nan,
        longitude: _finiteNumber(map['longitude']) ?? double.nan,
        ndvi: _finiteNumber(map['ndvi']) ?? double.nan,
      );
}

/// لقطة طريق محفوظة من تحليل فضائي محدد، لتبقى الجولة قابلة للفتح لاحقًا.
class SatelliteScoutingRoute {
  static const String noteCategory = 'satellite_scouting_route_v1';
  static const String inspectionCategory = 'satellite_scouting_result_v1';

  final String fieldId;
  final String fieldName;
  final String crop;
  final DateTime observationDate;
  final String metric;
  final double fieldMedian;
  final double threshold;
  final List<SatelliteScoutingCheckpoint> checkpoints;

  const SatelliteScoutingRoute({
    required this.fieldId,
    required this.fieldName,
    required this.crop,
    required this.observationDate,
    required this.metric,
    required this.fieldMedian,
    required this.threshold,
    required this.checkpoints,
  });

  Map<String, dynamic> toMap() => {
        'schema': 1,
        'field_id': fieldId,
        'field_name': fieldName,
        'crop': crop,
        'observation_date': observationDate.toIso8601String(),
        'metric': metric,
        'field_median': fieldMedian,
        'threshold': threshold,
        'checkpoints': checkpoints.map((point) => point.toMap()).toList(),
      };

  factory SatelliteScoutingRoute.fromMap(Map<String, dynamic> map) {
    final rawPoints = map['checkpoints'];
    final rawDate = DateTime.tryParse(map['observation_date']?.toString() ?? '');
    if (map['schema'] != 1 || rawDate == null || rawPoints is! List) {
      throw const FormatException('صيغة جولة التفقد غير مدعومة.');
    }
    final points = rawPoints
        .whereType<Map>()
        .map((point) => SatelliteScoutingCheckpoint.fromMap(
              Map<String, dynamic>.from(point),
            ))
        .toList(growable: false);
    if (points.isEmpty ||
        points.any((point) =>
            !point.latitude.isFinite ||
            !point.longitude.isFinite ||
            !point.ndvi.isFinite)) {
      throw const FormatException('نقاط جولة التفقد غير صالحة.');
    }
    return SatelliteScoutingRoute(
      fieldId: map['field_id']?.toString() ?? '',
      fieldName: map['field_name']?.toString() ?? '',
      crop: map['crop']?.toString() ?? '',
      observationDate: rawDate,
      metric: map['metric']?.toString() ?? 'NDVI',
      fieldMedian: _finiteNumber(map['field_median']) ?? 0,
      threshold: _finiteNumber(map['threshold']) ?? 0,
      checkpoints: points,
    );
  }
}

enum SatelliteScoutingOutcome {
  issueFound('issue_found', 'لوحظت مشكلة'),
  noIssue('no_issue', 'لم تُلاحظ مشكلة'),
  needsFollowUp('needs_follow_up', 'تحتاج متابعة');

  const SatelliteScoutingOutcome(this.key, this.label);

  final String key;
  final String label;

  static SatelliteScoutingOutcome fromKey(Object? value) {
    for (final outcome in SatelliteScoutingOutcome.values) {
      if (outcome.key == value?.toString()) return outcome;
    }
    return SatelliteScoutingOutcome.needsFollowUp;
  }
}

class SatelliteScoutingInspection {
  final String routeKey;
  final String sampleId;
  final SatelliteScoutingOutcome outcome;
  final String note;
  final String? photoStoragePath;
  final DateTime recordedAt;

  const SatelliteScoutingInspection({
    required this.routeKey,
    required this.sampleId,
    required this.outcome,
    required this.note,
    required this.recordedAt,
    this.photoStoragePath,
  });

  Map<String, dynamic> toMap({
    required double latitude,
    required double longitude,
    required double ndvi,
  }) => {
        'schema': 1,
        'route_key': routeKey,
        'sample_id': sampleId,
        'outcome': outcome.key,
        'note': note,
        'photo_storage_path': photoStoragePath,
        'latitude': latitude,
        'longitude': longitude,
        'ndvi': ndvi,
        'recorded_at': recordedAt.toIso8601String(),
      };

  factory SatelliteScoutingInspection.fromMap(Map<String, dynamic> map) {
    final recordedAt = DateTime.tryParse(map['recorded_at']?.toString() ?? '');
    final routeKey = map['route_key']?.toString() ?? '';
    final sampleId = map['sample_id']?.toString() ?? '';
    if (map['schema'] != 1 ||
        recordedAt == null ||
        routeKey.isEmpty ||
        sampleId.isEmpty) {
      throw const FormatException('نتيجة المعاينة غير صالحة.');
    }
    return SatelliteScoutingInspection(
      routeKey: routeKey,
      sampleId: sampleId,
      outcome: SatelliteScoutingOutcome.fromKey(map['outcome']),
      note: map['note']?.toString() ?? '',
      photoStoragePath: map['photo_storage_path']?.toString(),
      recordedAt: recordedAt,
    );
  }
}

/// يبني مسارًا استرشاديًا من المناطق الأقل NDVI نسبيًا داخل حدود الحقل.
/// لا يُعد هذا كشفًا لمرض أو توصية علاجية؛ الغرض تحديد مواقع للمعاينة فقط.
class SatelliteScoutingPlanner {
  SatelliteScoutingPlanner._();

  static const double minimumRelativeDrop = 0.10;
  static const int minimumValidSamples = 5;
  static const int maximumCheckpoints = 6;
  static const double minimumCheckpointSpacingMeters = 35;

  static SatelliteScoutingRoute? build({
    required HlsField field,
    required HlsObservation observation,
  }) {
    if (field.polygon.length < 3 || observation.samples.length < minimumValidSamples) {
      return null;
    }

    final metric = _metricWithCoverage(field, observation.samples);
    if (metric == null) return null;

    final values = <SatelliteScoutingCheckpoint>[];
    for (final sample in observation.samples) {
      final value = sample.indices[metric];
      if (value == null ||
          !value.isFinite ||
          value < -1 ||
          value > 1 ||
          !sample.latitude.isFinite ||
          !sample.longitude.isFinite ||
          sample.latitude < -90 ||
          sample.latitude > 90 ||
          sample.longitude < -180 ||
          sample.longitude > 180 ||
          !_contains(field.polygon, sample.latitude, sample.longitude)) {
        continue;
      }
      values.add(SatelliteScoutingCheckpoint(
        sampleId: sample.id,
        latitude: sample.latitude,
        longitude: sample.longitude,
        ndvi: value,
      ));
    }

    if (values.length < minimumValidSamples) return null;
    final sortedValues = values.map((point) => point.ndvi).toList()..sort();
    final median = _quantile(sortedValues, 0.5);
    final threshold = median - minimumRelativeDrop;
    final candidates = values.where((point) => point.ndvi <= threshold).toList()
      ..sort((a, b) => a.ndvi.compareTo(b.ndvi));
    if (candidates.isEmpty) return null;

    final spaced = <SatelliteScoutingCheckpoint>[];
    for (final candidate in candidates) {
      if (spaced.every((chosen) =>
          _distanceMeters(candidate, chosen) >= minimumCheckpointSpacingMeters)) {
        spaced.add(candidate);
      }
      if (spaced.length == maximumCheckpoints) break;
    }
    if (spaced.isEmpty) return null;

    final centroid = HlsCoordinate(
      latitude: field.polygon.map((point) => point.latitude).reduce((a, b) => a + b) /
          field.polygon.length,
      longitude: field.polygon.map((point) => point.longitude).reduce((a, b) => a + b) /
          field.polygon.length,
    );
    final ordered = _nearestNeighborOrder(spaced, centroid);

    return SatelliteScoutingRoute(
      fieldId: field.id,
      fieldName: field.name,
      crop: field.crop,
      observationDate: observation.date,
      metric: metric,
      fieldMedian: median,
      threshold: threshold,
      checkpoints: List.unmodifiable(ordered),
    );
  }

  static String? _metricWithCoverage(
    HlsField field,
    List<HlsSamplePoint> samples,
  ) {
    for (final key in const ['NDVI', 'NDVI_10M']) {
      final count = samples.where((sample) {
        final value = sample.indices[key];
        return value != null &&
            value.isFinite &&
            value >= -1 &&
            value <= 1 &&
            sample.latitude.isFinite &&
            sample.longitude.isFinite &&
            sample.latitude >= -90 &&
            sample.latitude <= 90 &&
            sample.longitude >= -180 &&
            sample.longitude <= 180 &&
            _contains(field.polygon, sample.latitude, sample.longitude);
      }).length;
      if (count >= minimumValidSamples) return key;
    }
    return null;
  }

  static List<SatelliteScoutingCheckpoint> _nearestNeighborOrder(
    List<SatelliteScoutingCheckpoint> points,
    HlsCoordinate start,
  ) {
    final remaining = List<SatelliteScoutingCheckpoint>.of(points);
    final ordered = <SatelliteScoutingCheckpoint>[];
    var current = SatelliteScoutingCheckpoint(
      sampleId: '',
      latitude: start.latitude,
      longitude: start.longitude,
      ndvi: 0,
    );
    while (remaining.isNotEmpty) {
      remaining.sort((a, b) => _distanceMeters(current, a).compareTo(
            _distanceMeters(current, b),
          ));
      current = remaining.removeAt(0);
      ordered.add(current);
    }
    return ordered;
  }

  static bool _contains(List<HlsCoordinate> polygon, double latitude, double longitude) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final yi = polygon[i].latitude;
      final xi = polygon[i].longitude;
      final yj = polygon[j].latitude;
      final xj = polygon[j].longitude;
      final crosses = (yi > latitude) != (yj > latitude) &&
          longitude < (xj - xi) * (latitude - yi) / (yj - yi) + xi;
      if (crosses) inside = !inside;
    }
    return inside;
  }

  static double _quantile(List<double> sorted, double quantile) {
    if (sorted.length == 1) return sorted.first;
    final position = (sorted.length - 1) * quantile;
    final lowerIndex = position.floor();
    final upperIndex = position.ceil();
    if (lowerIndex == upperIndex) return sorted[lowerIndex];
    final fraction = position - lowerIndex;
    return sorted[lowerIndex] * (1 - fraction) + sorted[upperIndex] * fraction;
  }

  static double _distanceMeters(
    SatelliteScoutingCheckpoint a,
    SatelliteScoutingCheckpoint b,
  ) {
    const earthRadius = 6371008.8;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final deltaLat = (b.latitude - a.latitude) * math.pi / 180;
    final deltaLon = (b.longitude - a.longitude) * math.pi / 180;
    final haversine = math.sin(deltaLat / 2) * math.sin(deltaLat / 2) +
        math.cos(lat1) * math.cos(lat2) *
            math.sin(deltaLon / 2) * math.sin(deltaLon / 2);
    return earthRadius * 2 * math.atan2(
      math.sqrt(haversine.clamp(0, 1)),
      math.sqrt((1 - haversine).clamp(0, 1)),
    );
  }
}

double? _finiteNumber(dynamic value) {
  if (value is num && value.isFinite) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}
