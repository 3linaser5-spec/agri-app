/// سجل العمليات الفنية في المزرعة (Firestore: `farm_activities/{activityId}`).
///
/// كل عملية بيسجلها عضو من الفريق (مهندس/عامل) بصور ووصف مختصر، وبتوصل
/// إشعار للمالك والمدير. الطبقة دي نقيّة (بدون Firebase) عشان تُختبر بسهولة
/// وتُخزَّن مؤقتًا وهي بدون إنترنت.
library;

import 'farm_member_model.dart';

/// أنواع العمليات الفنية المدعومة.
enum FarmActivityType {
  irrigation('ري', '💧'),
  fertilizing('تسميد', '🌾'),
  spraying('رش', '🧴'),
  inspection('فحص آفات وأمراض', '🔍'),
  pruning('تقليم', '✂️'),
  harvesting('حصاد', '🚜');

  const FarmActivityType(this.label, this.emoji);

  final String label;
  final String emoji;

  static FarmActivityType fromName(Object? value) {
    final name = value?.toString().trim() ?? '';
    for (final type in FarmActivityType.values) {
      if (type.name == name) return type;
    }
    return FarmActivityType.inspection;
  }

  /// العمليات اللي بتظهر كأزرار كبيرة سريعة للعامل.
  static const List<FarmActivityType> quickActions = [
    FarmActivityType.irrigation,
    FarmActivityType.fertilizing,
    FarmActivityType.spraying,
    FarmActivityType.harvesting,
  ];
}

/// حالة المراجعة.
enum FarmActivityStatus {
  pendingReview('pending_review', 'بانتظار المراجعة'),
  reviewed('reviewed', 'تمت المراجعة');

  const FarmActivityStatus(this.wireName, this.label);

  final String wireName;
  final String label;

  static FarmActivityStatus fromWire(Object? value) {
    final wire = value?.toString().trim() ?? '';
    for (final status in FarmActivityStatus.values) {
      if (status.wireName == wire) return status;
    }
    return FarmActivityStatus.pendingReview;
  }
}

String _text(Object? value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

DateTime? _date(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value
      .map((item) => item?.toString().trim() ?? '')
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

class FarmActivity {
  const FarmActivity({
    required this.activityId,
    required this.farmId,
    this.sectorName = '',
    required this.createdById,
    required this.creatorName,
    this.creatorRole = FarmMemberRole.worker,
    required this.activityType,
    this.description = '',
    this.imageUrls = const [],
    this.status = FarmActivityStatus.pendingReview,
    this.reviewedBy,
    this.engineerNotes = '',
    this.aiDiagnosisHint,
    required this.createdAt,
    this.isSynced = true,
    this.pendingImages = 0,
  });

  final String activityId;
  final String farmId;
  final String sectorName;
  final String createdById;
  final String creatorName;
  final FarmMemberRole creatorRole;
  final FarmActivityType activityType;
  final String description;
  final List<String> imageUrls;
  final FarmActivityStatus status;
  final String? reviewedBy;
  final String engineerNotes;
  final String? aiDiagnosisHint;
  final DateTime createdAt;

  /// هل العملية (مع صورها) اتزامنت مع السحابة؟
  final bool isSynced;

  /// عدد الصور اللي لسه في طابور الرفع.
  final int pendingImages;

  /// أقصى عدد صور لكل عملية (يوفّر التكلفة ويخلي الرفع أسرع على 3G).
  static const int maxImages = 6;

  factory FarmActivity.fromMap(String id, Map<String, dynamic> data) {
    final hasPending = _text(data['pending_images']);
    return FarmActivity(
      activityId: _text(data['activity_id'], id),
      farmId: _text(data['farm_id']),
      sectorName: _text(data['sector_name']),
      createdById: _text(data['created_by_id']),
      creatorName: _text(data['creator_name'], 'عضو'),
      creatorRole: FarmMemberRole.fromName(data['creator_role']),
      activityType: FarmActivityType.fromName(data['activity_type']),
      description: _text(data['description']),
      imageUrls: _stringList(data['image_urls']),
      status: FarmActivityStatus.fromWire(data['status']),
      reviewedBy: _text(data['reviewed_by']).isEmpty
          ? null
          : _text(data['reviewed_by']),
      engineerNotes: _text(data['engineer_notes']),
      aiDiagnosisHint: _text(data['ai_diagnosis_hint']).isEmpty
          ? null
          : _text(data['ai_diagnosis_hint']),
      createdAt: _date(data['created_at']) ?? DateTime.now(),
      isSynced: data['is_synced'] != false,
      pendingImages: int.tryParse(hasPending) ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {
        'activity_id': activityId,
        'farm_id': farmId,
        'sector_name': sectorName,
        'created_by_id': createdById,
        'creator_name': creatorName,
        'creator_role': creatorRole.name,
        'activity_type': activityType.name,
        'description': description,
        'image_urls': imageUrls,
        'status': status.wireName,
        'reviewed_by': reviewedBy,
        'engineer_notes': engineerNotes,
        'ai_diagnosis_hint': aiDiagnosisHint,
        'created_at': createdAt.toIso8601String(),
        'is_synced': isSynced,
        'pending_images': pendingImages,
      };

  FarmActivity copyWith({
    String? sectorName,
    String? description,
    List<String>? imageUrls,
    FarmActivityStatus? status,
    String? reviewedBy,
    String? engineerNotes,
    String? aiDiagnosisHint,
    bool? isSynced,
    int? pendingImages,
  }) =>
      FarmActivity(
        activityId: activityId,
        farmId: farmId,
        sectorName: sectorName ?? this.sectorName,
        createdById: createdById,
        creatorName: creatorName,
        creatorRole: creatorRole,
        activityType: activityType,
        description: description ?? this.description,
        imageUrls: imageUrls ?? this.imageUrls,
        status: status ?? this.status,
        reviewedBy: reviewedBy ?? this.reviewedBy,
        engineerNotes: engineerNotes ?? this.engineerNotes,
        aiDiagnosisHint: aiDiagnosisHint ?? this.aiDiagnosisHint,
        createdAt: createdAt,
        isSynced: isSynced ?? this.isSynced,
        pendingImages: pendingImages ?? this.pendingImages,
      );

  bool get isReviewed => status == FarmActivityStatus.reviewed;

  /// ملاحظة الفحص إن وُجدت، وإلا وصف العملية.
  String get displayText =>
      description.isNotEmpty ? description : (aiDiagnosisHint ?? '');

  String get sectorLabel => sectorName.isEmpty ? 'كل المزرعة' : sectorName;

  String get imagesLabel => pendingImages > 0
      ? '${imageUrls.length} صورة ($pendingImages في الانتظار)'
      : '${imageUrls.length} صورة';
}

/// فلتر السجل: النوع/القطاع/حالة المراجعة، كله اختياري.
class FarmActivityFilter {
  const FarmActivityFilter({
    this.type,
    this.sector,
    this.status,
    this.onlyPendingMine = false,
  });

  final FarmActivityType? type;
  final String? sector;
  final FarmActivityStatus? status;

  /// للعمال: عملياتي اللي لسه بانتظار المراجعة.
  final bool onlyPendingMine;

  bool get isEmpty =>
      type == null && sector == null && status == null && !onlyPendingMine;

  FarmActivityFilter copyWith({
    FarmActivityType? type,
    String? sector,
    FarmActivityStatus? status,
    bool? onlyPendingMine,
    bool clearType = false,
    bool clearSector = false,
    bool clearStatus = false,
  }) =>
      FarmActivityFilter(
        type: clearType ? null : (type ?? this.type),
        sector: clearSector ? null : (sector ?? this.sector),
        status: clearStatus ? null : (status ?? this.status),
        onlyPendingMine: onlyPendingMine ?? this.onlyPendingMine,
      );

  bool matches(FarmActivity activity, {String? viewerId}) {
    if (type != null && activity.activityType != type) return false;
    if (sector != null && sector!.isNotEmpty && activity.sectorName != sector) {
      return false;
    }
    if (status != null && activity.status != status) return false;
    if (onlyPendingMine &&
        (viewerId == null ||
            activity.createdById != viewerId ||
            activity.status != FarmActivityStatus.pendingReview)) {
      return false;
    }
    return true;
  }

  List<FarmActivity> apply(Iterable<FarmActivity> activities, {String? viewerId}) =>
      activities
          .where((activity) => matches(activity, viewerId: viewerId))
          .toList(growable: false);
}
