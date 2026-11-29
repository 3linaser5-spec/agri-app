/// نموذج المزرعة في «مساحة عمل المزرعة» (Firestore: `farms/{farmId}`).
///
/// الطبقة دي نقيّة: لا تعتمد على Flutter ولا Firebase، والتواريخ بتُخزَّن
/// كنصوص ISO-8601 عشان تقدر تتخزن في الطابور المحلي (بدون إنترنت) وفي
/// Firestore بنفس الشكل.
library;

import 'dart:math';

String _text(Object? value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

DateTime? _date(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}

/// مزرعة واحدة يملكها مشترك.
class Farm {
  const Farm({
    required this.farmId,
    required this.name,
    this.location = '',
    required this.ownerId,
    required this.inviteCode,
    required this.createdAt,
  });

  /// معرّف المستند في `farms`.
  final String farmId;
  final String name;

  /// العنوان أو الإحداثيات المختصرة (نص حر).
  final String location;

  /// uid مالك المزرعة (صاحب الاشتراك).
  final String ownerId;

  /// كود دعوة فريد للمزرعة يشاركه المالك مع فريقه.
  final String inviteCode;
  final DateTime createdAt;

  factory Farm.fromMap(String id, Map<String, dynamic> data) => Farm(
        farmId: _text(data['farm_id'], id),
        name: _text(data['name'], 'مزرعة بدون اسم'),
        location: _text(data['location']),
        ownerId: _text(data['owner_id']),
        inviteCode: normalizeInviteCode(_text(data['invite_code'])),
        createdAt: _date(data['created_at']) ?? DateTime.now(),
      );

  /// خريطة Firestore. `id` يُحفظ داخل المستند أيضًا لتسهيل الاستعلام المحلي.
  Map<String, dynamic> toMap() => {
        'farm_id': farmId,
        'name': name,
        'location': location,
        'owner_id': ownerId,
        'invite_code': inviteCode,
        'created_at': createdAt.toIso8601String(),
      };

  Farm copyWith({String? name, String? location, String? inviteCode}) => Farm(
        farmId: farmId,
        name: name ?? this.name,
        location: location ?? this.location,
        ownerId: ownerId,
        inviteCode: inviteCode ?? this.inviteCode,
        createdAt: createdAt,
      );

  bool get isValid => farmId.isNotEmpty && ownerId.isNotEmpty;

  /// رسالة مشاركة الدعوة عبر واتساب.
  String inviteMessage() =>
      'انضم لفريق مزرعة «$name» على تطبيق نباتي 🌱\n'
      'كود الدعوة: $inviteCode\n'
      'افتح التطبيق ← إدارة المزارع ← الانضمام بكود.';

  // ── كود الدعوة ──────────────────────────────────────────────
  static const int inviteCodeLength = 6;

  /// حروف وأرقام بدون المتشابهة (0/O و1/I/L) لتقليل أخطاء الكتابة.
  static const String inviteCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String normalizeInviteCode(String raw) => raw
      .toUpperCase()
      .replaceAll(RegExp(r'[\s\-_]'), '')
      .trim();

  static bool isWellFormedInviteCode(String raw) {
    final code = normalizeInviteCode(raw);
    if (code.length != inviteCodeLength) return false;
    for (final rune in code.runes) {
      if (!inviteCodeAlphabet.contains(String.fromCharCode(rune))) return false;
    }
    return true;
  }

  static String generateInviteCode({Random? random, int length = inviteCodeLength}) {
    final rng = random ?? Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(inviteCodeAlphabet[rng.nextInt(inviteCodeAlphabet.length)]);
    }
    return buffer.toString();
  }
}
