import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// طلب اشتراك باقة «إدارة المزارع».
///
/// الاشتراك بالمدة فقط: الأدمن هو اللي يحدد عدد الشهور، مفيش مساحة ولا عدد
/// أعضاء. بعد الاعتماد بيتفعّل استحقاق `service_entitlements/{uid}/services/
/// farm_workspace` بتاريخ انتهاء، والعضو المشترك يفضل ظاهر في لوحة الأدمن
/// عشان يتابع المتبقي ويجدّد قبل الانتهاء.
class FarmSubscriptionRequest {
  const FarmSubscriptionRequest({
    required this.uid,
    required this.name,
    required this.phone,
    required this.status,
    required this.months,
    required this.requestedAt,
    required this.expiresAt,
    required this.reviewedAt,
  });

  final String uid;
  final String name;
  final String phone;

  /// `pending` / `approved` / `rejected`.
  final String status;

  /// عدد الشهور المعتمدة من الأدمن (صفر قبل الاعتماد).
  final int months;
  final DateTime? requestedAt;
  final DateTime? expiresAt;
  final DateTime? reviewedAt;

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';

  bool get isExpired {
    final expires = expiresAt;
    return expires != null && !expires.isAfter(DateTime.now());
  }

  /// اشتراك معتمد ولسه ساري.
  bool get isActive => isApproved && !isExpired;

  int get remainingDays {
    final expires = expiresAt;
    if (expires == null) return 0;
    final diff = expires.difference(DateTime.now()).inDays;
    return diff <= 0 ? 0 : diff;
  }

  int get remainingMonths {
    final days = remainingDays;
    if (days <= 0) return 0;
    return (days / 30).ceil();
  }

  factory FarmSubscriptionRequest.fromDocument(
    DocumentSnapshot<Map<String, dynamic>> document,
  ) =>
      FarmSubscriptionRequest.fromData(
        document.id,
        document.data() ?? const <String, dynamic>{},
      );

  factory FarmSubscriptionRequest.fromData(
    String documentId,
    Map<String, dynamic> data,
  ) {
    return FarmSubscriptionRequest(
      uid: data['uid']?.toString() ?? documentId,
      name: data['name']?.toString().trim().isNotEmpty == true
          ? data['name'].toString().trim()
          : 'مستخدم',
      phone: data['phone']?.toString() ?? '',
      status: data['status']?.toString() ?? 'pending',
      months: data['months'] is num ? (data['months'] as num).toInt() : 0,
      requestedAt: _date(data['created_at']),
      expiresAt: _date(data['expires_at']),
      reviewedAt: _date(data['reviewed_at']),
    );
  }

  static DateTime? _date(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.tryParse(value?.toString() ?? '');
  }
}

class FarmSubscriptionService {
  FarmSubscriptionService._();

  static const String serviceId = 'farm_workspace';
  static const String collection = 'farm_subscription_requests';

  /// أقصى مدة يسمح بيها الأدمن في الاعتماد الواحد.
  static const int maxMonths = 24;

  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  static CollectionReference<Map<String, dynamic>> get _requests =>
      _firestore.collection(collection);

  static DocumentReference<Map<String, dynamic>> _request(String uid) =>
      _requests.doc(uid);

  static DocumentReference<Map<String, dynamic>> _entitlement(String uid) =>
      _firestore
          .collection('service_entitlements')
          .doc(uid)
          .collection('services')
          .doc(serviceId);

  static String _takeCharacters(String value, int limit) =>
      String.fromCharCodes(value.runes.take(limit));

  /// حالة طلب المستخدم الحالي (أو `null` لو مفيش طلب).
  static Stream<FarmSubscriptionRequest?> watchMyRequest() {
    final uid = _uid;
    if (uid == null) return Stream.value(null);
    return _request(uid).snapshots().map(
          (snapshot) => snapshot.exists
              ? FarmSubscriptionRequest.fromDocument(snapshot)
              : null,
        );
  }

  /// كل الطلبات للأدمن: المعلّقة الأول، وبعدها المشتركون المعتمدون،
  /// Moment عشان العضو المشترك يفضل ظاهر في اللوحة.
  static Stream<List<FarmSubscriptionRequest>> watchAllRequests() => _requests
      .snapshots()
      .map((snapshot) {
        final items = snapshot.docs
            .map(FarmSubscriptionRequest.fromDocument)
            .toList();
        items.sort((a, b) {
          final rank = _rank(a).compareTo(_rank(b));
          if (rank != 0) return rank;
          return (b.requestedAt ?? DateTime(1970))
              .compareTo(a.requestedAt ?? DateTime(1970));
        });
        return items;
      });

  static int _rank(FarmSubscriptionRequest request) {
    if (request.isPending) return 0;
    if (request.isActive) return 1;
    if (request.isApproved) return 2;
    return 3;
  }

  /// إرسال طلب اشتراك جديد (أو إعادة إرسال بعد الرفض).
  static Future<void> requestSubscription() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('سجّل الدخول الأول.');
    final uid = user.uid;

    final entitlement = await _entitlement(uid).get();
    final entitlementData = entitlement.data();
    final activeUntil = FarmSubscriptionRequest._date(entitlementData?['expires_at']);
    final stillActive = entitlementData?['status'] == 'active' &&
        (activeUntil == null || activeUntil.isAfter(DateTime.now()));
    if (stillActive) {
      throw StateError('اشتراك إدارة المزارع مفعّل لحسابك بالفعل.');
    }

    final requestRef = _request(uid);
    final existing = await requestRef.get();
    final existingStatus = existing.data()?['status']?.toString();
    if (existingStatus == 'pending') {
      throw StateError('طلبك قيد المراجعة بالفعل.');
    }

    final profile = await _firestore.collection('users').doc(uid).get();
    final profileData = profile.data() ?? const <String, dynamic>{};
    final rawName = profileData['name']?.toString().trim().isNotEmpty == true
        ? profileData['name'].toString().trim()
        : user.displayName?.trim().isNotEmpty == true
            ? user.displayName!.trim()
            : 'مستخدم التطبيق';
    final rawPhone = profileData['phone']?.toString().trim().isNotEmpty == true
        ? profileData['phone'].toString().trim()
        : user.phoneNumber?.trim() ?? '';

    await requestRef.set({
      'uid': uid,
      'name': _takeCharacters(rawName, 100),
      'phone': _takeCharacters(rawPhone, 32),
      'service': serviceId,
      'status': 'pending',
      'months': 0,
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
      'reviewed_at': null,
      'reviewed_by': null,
      'expires_at': null,
    });
  }

  /// اعتماد الطلب لعدد شهور محدد. لو الطلب معتمد قبل كده ومدة الاشتراك
  /// لسه سارية، المدة الجديدة بتتضاف على المتبقي (تجديد).
  static Future<DateTime> approveRequest(
    FarmSubscriptionRequest request, {
    required int months,
  }) async {
    final adminUid = _uid;
    if (adminUid == null) throw StateError('سجّل الدخول بحساب الأدمن.');
    if (months < 1 || months > maxMonths) {
      throw ArgumentError('عدد الشهور لازم يكون بين 1 و$maxMonths.');
    }

    final requestRef = _request(request.uid);
    final fresh = await requestRef.get();
    if (!fresh.exists) throw StateError('الطلب مش موجود. حدّث القائمة.');

    final now = DateTime.now();
    final currentExpiry = FarmSubscriptionRequest._date(
      fresh.data()?['expires_at'],
    );
    final base = currentExpiry != null && currentExpiry.isAfter(now)
        ? currentExpiry
        : now;
    final expiresAt = addMonths(base, months);

    final batch = _firestore.batch();
    batch.set(requestRef, {
      'uid': request.uid,
      'name': fresh.data()?['name']?.toString() ?? request.name,
      'phone': fresh.data()?['phone']?.toString() ?? request.phone,
      'service': serviceId,
      'status': 'approved',
      'months': months,
      'created_at': fresh.data()?['created_at'] ?? FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
      'reviewed_at': FieldValue.serverTimestamp(),
      'reviewed_by': adminUid,
      'expires_at': Timestamp.fromDate(expiresAt),
    }, SetOptions(merge: false));
    batch.set(_entitlement(request.uid), {
      'service': serviceId,
      'status': 'active',
      'months': months,
      'activated_at': FieldValue.serverTimestamp(),
      'activated_by': adminUid,
      'updated_at': FieldValue.serverTimestamp(),
      'expires_at': Timestamp.fromDate(expiresAt),
    });
    await batch.commit();
    debugPrint('تم اعتماد اشتراك إدارة المزارع لـ ${request.uid} لمدة $months شهر');
    return expiresAt;
  }

  static Future<void> rejectRequest(FarmSubscriptionRequest request) async {
    final adminUid = _uid;
    if (adminUid == null) throw StateError('سجّل الدخول بحساب الأدمن.');
    final requestRef = _request(request.uid);
    final fresh = await requestRef.get();
    if (!fresh.exists) throw StateError('الطلب مش موجود. حدّث القائمة.');
    if (fresh.data()?['status'] != 'pending') {
      throw StateError('الطلب مش قيد المراجعة. حدّث القائمة.');
    }
    await requestRef.update({
      'status': 'rejected',
      'months': 0,
      'reviewed_at': FieldValue.serverTimestamp(),
      'reviewed_by': adminUid,
      'updated_at': FieldValue.serverTimestamp(),
      'expires_at': null,
    });
  }

  /// إضافة شهور لتاريخ مع مراعاة آخر يوم في الشهر (31 يناير + شهر = آخر فبراير).
  static DateTime addMonths(DateTime date, int months) {
    final monthIndex = date.month - 1 + months;
    final year = date.year + monthIndex ~/ 12;
    final month = monthIndex % 12 + 1;
    final lastDay = DateTime(year, month + 1, 0).day;
    final day = date.day > lastDay ? lastDay : date.day;
    return DateTime(year, month, day, date.hour, date.minute);
  }
}
