/// عضوية الفريق في مزرعة (Firestore: `farm_members/{farmId}_{uid}`).
///
/// الأدوار كلها اختيارية: ممكن المزرعة يكون فيها مالك وعامل فقط، أو الهرم
/// كامل. معرّف المستند ثابت `farmId_uid` عشان قواعد الأمان تقدر تتحقق من
/// العضوية بـ `exists()` بدون استعلام.
library;

enum FarmMemberRole {
  owner('المالك', 0),
  manager('المدير', 1),
  engineer('المهندس', 2),
  worker('العامل', 3);

  const FarmMemberRole(this.label, this.rank);

  /// الاسم العربي المعروض في الواجهة.
  final String label;

  /// ترتيب الصلاحية: الأصغر أعلى.
  final int rank;

  /// قيمة الدور في Firestore.
  String get wireName => name;

  static FarmMemberRole fromName(Object? value) {
    final name = value?.toString().trim() ?? '';
    for (final role in FarmMemberRole.values) {
      if (role.name == name) return role;
    }
    return FarmMemberRole.worker;
  }

  bool get isOwner => this == FarmMemberRole.owner;

  /// يعدّل الأدوار ويدير الكود والدعوات.
  bool get canManageTeam => rank <= FarmMemberRole.manager.rank;

  /// يراجع سجلات العمال ويضيف ملاحظات فنية.
  bool get canReviewActivities => rank <= FarmMemberRole.engineer.rank;

  /// يسجّل تقارير فنية مفصّلة (ري/تسميد/رش/فحص/تقليم/حصاد).
  bool get canSubmitTechnicalReport => rank <= FarmMemberRole.engineer.rank;

  /// يحذف المزرعة (المالك فقط).
  bool get canDeleteFarm => this == FarmMemberRole.owner;

  /// يوزّع القطاعات والمهام على المهندسين والعمال.
  bool get canAssignSectors => rank <= FarmMemberRole.manager.rank;

  /// واجهة مبسّطة عالية التباين للعمال.
  bool get isWorker => this == FarmMemberRole.worker;

  /// الأدوار التي يقدر [this] يمنحها لغيره. لا يُمنح دور المالك أبدًا،
  /// والمدير لا يرقّي أحدًا إلى مدير آخر.
  List<FarmMemberRole> get assignableRoles {
    switch (this) {
      case FarmMemberRole.owner:
        return const [
          FarmMemberRole.manager,
          FarmMemberRole.engineer,
          FarmMemberRole.worker,
        ];
      case FarmMemberRole.manager:
        return const [FarmMemberRole.engineer, FarmMemberRole.worker];
      case FarmMemberRole.engineer:
      case FarmMemberRole.worker:
        return const [];
    }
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

class FarmMember {
  const FarmMember({
    required this.memberId,
    required this.farmId,
    required this.userId,
    required this.userName,
    this.userPhone = '',
    this.role = FarmMemberRole.worker,
    this.assignedSector = '',
    required this.joinedAt,
    this.active = true,
  });

  final String memberId;
  final String farmId;
  final String userId;
  final String userName;
  final String userPhone;
  final FarmMemberRole role;

  /// القطاع أو المساحة المسؤول عنها العضو (فاضي = كل المزرعة).
  final String assignedSector;
  final DateTime joinedAt;
  final bool active;

  /// معرّف المستند الثابت الذي تستخدمه قواعد الأمان.
  static String docId(String farmId, String userId) => '${farmId}_$userId';

  factory FarmMember.fromMap(String id, Map<String, dynamic> data) => FarmMember(
        memberId: _text(data['member_id'], id),
        farmId: _text(data['farm_id']),
        userId: _text(data['user_id']),
        userName: _text(data['user_name'], 'عضو'),
        userPhone: _text(data['user_phone']),
        role: FarmMemberRole.fromName(data['role']),
        assignedSector: _text(data['assigned_sector']),
        joinedAt: _date(data['joined_at']) ?? DateTime.now(),
        active: data['active'] != false,
      );

  Map<String, dynamic> toMap() => {
        'member_id': memberId,
        'farm_id': farmId,
        'user_id': userId,
        'user_name': userName,
        'user_phone': userPhone,
        'role': role.name,
        'assigned_sector': assignedSector,
        'joined_at': joinedAt.toIso8601String(),
        'active': active,
      };

  FarmMember copyWith({
    String? userName,
    String? userPhone,
    FarmMemberRole? role,
    String? assignedSector,
    bool? active,
  }) =>
      FarmMember(
        memberId: memberId,
        farmId: farmId,
        userId: userId,
        userName: userName ?? this.userName,
        userPhone: userPhone ?? this.userPhone,
        role: role ?? this.role,
        assignedSector: assignedSector ?? this.assignedSector,
        joinedAt: joinedAt,
        active: active ?? this.active,
      );

  bool get isOwner => role.isOwner;

  String get sectorLabel =>
      assignedSector.isEmpty ? 'كل المزرعة' : assignedSector;

  /// نص مختصر لبطاقة العضو.
  String get summary => '$userName — ${role.label}';
}

/// فلتر توزيع القطاعات: كل عضو نشط في قطاع معيّن.
List<FarmMember> membersInSector(List<FarmMember> members, String sector) {
  final normalized = sector.trim();
  if (normalized.isEmpty) return members.where((m) => m.active).toList();
  return members
      .where((m) => m.active && m.assignedSector == normalized)
      .toList(growable: false);
}

/// ترتيب الفريق: المالك ثم المدير ثم المهندس ثم العامل، ثم بالاسم.
void sortFarmMembers(List<FarmMember> members) {
  members.sort((a, b) {
    final byRole = a.role.rank.compareTo(b.role.rank);
    if (byRole != 0) return byRole;
    return a.userName.compareTo(b.userName);
  });
}
