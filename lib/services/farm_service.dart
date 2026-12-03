import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/farm_activity_model.dart';
import '../models/farm_member_model.dart';
import '../models/farm_model.dart';
import 'offline_farm_store.dart';
import 'offline_outbox.dart';

/// أسباب فشل عملية على مساحة عمل المزرعة.
enum FarmFailure {
  notSignedIn,
  noSubscription,
  offline,
  invalidCode,
  alreadyMember,
  farmNotFound,
  notAllowed,
  unknown,
}

extension FarmFailureMessage on FarmFailure {
  String get message => switch (this) {
        FarmFailure.notSignedIn => 'سجّل الدخول أولًا.',
        FarmFailure.noSubscription =>
          'إدارة المزارع خدمة بالمشترك لأصحاب المزارع. فعّل الاشتراك من حسابك الأول.',
        FarmFailure.offline =>
          'الإجراء ده محتاج إنترنت. سجّل العمليات العادية عادي—بتتحفظ وترفع لوحدها.',
        FarmFailure.invalidCode => 'كود الدعوة غير صحيح. راجع الكود مع صاحب المزرعة.',
        FarmFailure.alreadyMember => 'أنت عضو في المزرعة بالفعل.',
        FarmFailure.farmNotFound => 'المزرعة غير موجودة أو اتشالت.',
        FarmFailure.notAllowed => 'مش من صلاحيتك تعمل الخطوة دي.',
        FarmFailure.unknown => 'تعذر تنفيذ العملية. حاول مرة أخرى.',
      };
}

/// نتيجة إنشاء/انضمام مزرعة.
class FarmActionResult {
  const FarmActionResult._({this.farm, this.member, this.failure});

  const FarmActionResult.success({Farm? farm, FarmMember? member})
      : this._(farm: farm, member: member);

  const FarmActionResult.failure(FarmFailure failure) : this._(failure: failure);

  final Farm? farm;
  final FarmMember? member;
  final FarmFailure? failure;

  bool get ok => failure == null;
  String get message => failure?.message ?? 'تم بنجاح.';
}

/// نتيجة تسجيل عملية فنية (أونلاين أو مؤجلة للرفع).
class FarmSubmissionResult {
  const FarmSubmissionResult({required this.activity, required this.queued});

  final FarmActivity activity;

  /// `true` لو الصور لسه في طابور الرفع (بدون إنترنت).
  final bool queued;

  String get message => queued
      ? 'اتسجلت العملية واتحفظت على الجهاز — الصور هترفع لوحدها لما النت يرجع.'
      : 'تم تسجيل العملية وإرسال الإشعار لصاحب المزرعة.';
}

/// طبقة الخدمات لمساحة عمل المزرعة (Firestore + Storage + طابور محلي).
///
/// - المزرعة والفرع بشتراك: إنشاء مزرعة يحتاج استحقاق `farm_workspace` نشط في
///   `service_entitlements/{uid}/services/farm_workspace`.
/// - التشغيل بدون إنترنت: الكتابات بتعدّي على [OfflineFarmStore] فتتحفظ في
///   الطابور المحلي وتتزامن تلقائيًا، والصور بتتحفظ على الجهاز وتترفع لاحقًا.
class FarmService {
  FarmService._();

  static const String farmsCollection = 'farms';
  static const String membersCollection = 'farm_members';
  static const String activitiesCollection = 'farm_activities';

  /// معرّف خدمة الاشتراك في `service_entitlements`.
  static const String subscriptionServiceId = 'farm_workspace';

  static const String _pendingUploadsKey = 'farm_pending_uploads_v1';
  static final Map<String, bool> _subscriptionCache = {};

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static String? get uid => FirebaseAuth.instance.currentUser?.uid;

  static String get currentUserName {
    final user = FirebaseAuth.instance.currentUser;
    final display = user?.displayName?.trim() ?? '';
    if (display.isNotEmpty) return display;
    final email = user?.email ?? '';
    if (email.contains('@')) return email.split('@').first;
    return 'عضو نباتي';
  }

  static String get currentUserPhone =>
      FirebaseAuth.instance.currentUser?.phoneNumber?.trim() ?? '';

  // ───────────────────── الاشتراك ─────────────────────
  /// هل صاحب الحساب عنده استحقاق نشط لإدارة المزارع؟
  static Future<bool> hasActiveSubscription([String? userId]) async {
    final id = userId ?? uid;
    if (id == null) return false;
    try {
      final doc = await _db
          .collection('service_entitlements')
          .doc(id)
          .collection('services')
          .doc(subscriptionServiceId)
          .get();
      final active = _entitlementActive(doc.data());
      _subscriptionCache[id] = active;
      return active;
    } catch (error) {
      debugPrint('تعذر قراءة استحقاق إدارة المزارع: $error');
      // بدون إنترنت نرجع بآخر حالة معروفة بدل ما نقفل الميزة بالغلط.
      return _subscriptionCache[id] ?? false;
    }
  }

  /// الاشتراك بالمدة: لازم الحالة `active` ومدة الانتهاء لسه ما عدّتش.
  static bool _entitlementActive(Map<String, dynamic>? data) {
    if (data == null || data['status']?.toString() != 'active') return false;
    final expires = data['expires_at'];
    final expiry = expires is Timestamp
        ? expires.toDate()
        : DateTime.tryParse(expires?.toString() ?? '');
    return expiry == null || expiry.isAfter(DateTime.now());
  }

  static Stream<bool> watchSubscription([String? userId]) async* {
    final id = userId ?? uid;
    if (id == null) {
      yield false;
      return;
    }
    try {
      yield* _db
          .collection('service_entitlements')
          .doc(id)
          .collection('services')
          .doc(subscriptionServiceId)
          .snapshots()
          .map((doc) {
        final active = _entitlementActive(doc.data());
        _subscriptionCache[id] = active;
        return active;
      });
    } catch (error) {
      yield await hasActiveSubscription(id);
    }
  }

  // ───────────────────── المزرعة ─────────────────────
  static CollectionReference<Map<String, dynamic>> get _farms =>
      _db.collection(farmsCollection);

  static CollectionReference<Map<String, dynamic>> get _members =>
      _db.collection(membersCollection);

  static CollectionReference<Map<String, dynamic>> get _activities =>
      _db.collection(activitiesCollection);

  static Map<String, dynamic> _farmInvitePayload(Farm farm) => {
        'code': farm.inviteCode,
        'farm_id': farm.farmId,
        'owner_id': farm.ownerId,
        'farm_name': farm.name,
        'location': farm.location,
        'farm_created_at': farm.createdAt.toIso8601String(),
        'active': true,
        'created_at': FieldValue.serverTimestamp(),
      };

  /// إنشاء مزرعة جديدة + عضوية المالك. يحتاج إنترنت واستحقاق نشط.
  static Future<FarmActionResult> createFarm({
    required String name,
    String location = '',
  }) async {
    final userId = uid;
    if (userId == null) {
      return const FarmActionResult.failure(FarmFailure.notSignedIn);
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty) return const FarmActionResult.failure(FarmFailure.unknown);
    if (!await OfflineFarmStore.hasInternet()) {
      return const FarmActionResult.failure(FarmFailure.offline);
    }
    if (!await hasActiveSubscription(userId)) {
      return const FarmActionResult.failure(FarmFailure.noSubscription);
    }

    try {
      final farmRef = _farms.doc();
      // يحتفظ الرمز بسرّيته في سجل منفصل لا يسمح باستعراض جميع الدعوات.
      final code = Farm.generateInviteCode();

      final now = DateTime.now();
      final farm = Farm(
        farmId: farmRef.id,
        name: trimmed,
        location: location.trim(),
        ownerId: userId,
        inviteCode: code,
        createdAt: now,
      );
      final member = FarmMember(
        memberId: FarmMember.docId(farm.farmId, userId),
        farmId: farm.farmId,
        userId: userId,
        userName: currentUserName,
        userPhone: currentUserPhone,
        role: FarmMemberRole.owner,
        joinedAt: now,
      );

      final batch = _db.batch()
        ..set(farmRef, farm.toMap())
        ..set(_members.doc(member.memberId), member.toMap())
        ..set(_db.collection('farm_invites').doc(code), _farmInvitePayload(farm));
      await batch.commit();
      await registerForFarmNotifications();
      return FarmActionResult.success(farm: farm, member: member);
    } on FirebaseException catch (error) {
      debugPrint('تعذر إنشاء المزرعة: ${error.code}');
      return FarmActionResult.failure(
        error.code == 'permission-denied'
            ? FarmFailure.noSubscription
            : FarmFailure.unknown,
      );
    } catch (error) {
      debugPrint('تعذر إنشاء المزرعة: $error');
      return const FarmActionResult.failure(FarmFailure.unknown);
    }
  }

  /// كل المزارع اللي المستخدم عضو فيها (بيقرأ عضوياته ثم المزارع).
  static Future<List<Farm>> loadMyFarms([String? userId]) async {
    final id = userId ?? uid;
    if (id == null) return const [];
    try {
      await OfflineFarmStore.flush();
      final memberships =
          await _members.where('user_id', isEqualTo: id).get();
      final farms = <Farm>[];
      for (final membership in memberships.docs) {
        final farmId = membership.data()['farm_id']?.toString() ?? '';
        if (farmId.isEmpty) continue;
        final farmDoc = await _farms.doc(farmId).get();
        final data = farmDoc.data();
        if (data == null) continue;
        farms.add(Farm.fromMap(farmDoc.id, data));
      }
      farms.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      await OfflineFarmStore.writeCache(
        'farms_$id',
        farms.map((farm) => farm.toMap()).toList(growable: false),
      );
      return farms;
    } catch (error) {
      debugPrint('تعذر تحميل المزارع، بنستخدم النسخة المحلية: $error');
      try {
        return await OfflineFarmStore.cachedList<Farm>(
          key: 'farms_$id',
          fetch: () async => throw StateError('offline'),
          toJson: (farm) => farm.toMap(),
          fromJson: (json) =>
              Farm.fromMap(json['farm_id']?.toString() ?? '', json),
        );
      } catch (_) {
        return const [];
      }
    }
  }

  static Stream<Farm?> watchFarm(String farmId) => _farms
      .doc(farmId)
      .snapshots()
      .map((doc) => doc.data() == null ? null : Farm.fromMap(doc.id, doc.data()!));

  /// عضوية المستخدم الحالي في مزرعة معيّنة.
  static Future<FarmMember?> myMembership(String farmId, [String? userId]) async {
    final id = userId ?? uid;
    if (id == null) return null;
    try {
      final doc = await _members.doc(FarmMember.docId(farmId, id)).get();
      final data = doc.data();
      return data == null ? null : FarmMember.fromMap(doc.id, data);
    } catch (error) {
      debugPrint('تعذر قراءة العضوية: $error');
      return null;
    }
  }

  static Stream<FarmMember?> watchMyMembership(String farmId, [String? userId]) {
    final id = userId ?? uid;
    if (id == null) return Stream.value(null);
    return _members
        .doc(FarmMember.docId(farmId, id))
        .snapshots()
        .map((doc) => doc.data() == null
            ? null
            : FarmMember.fromMap(doc.id, doc.data()!));
  }

  /// فريق المزرعة مرتّب بالأدوار.
  static Stream<List<FarmMember>> watchMembers(String farmId) => _members
      .where('farm_id', isEqualTo: farmId)
      .snapshots()
      .map((snapshot) {
        final members = snapshot.docs
            .map((doc) => FarmMember.fromMap(doc.id, doc.data()))
            .where((member) => member.active)
            .toList();
        sortFarmMembers(members);
        return members;
      });

  /// الانضمام بكود الدعوة (بينشئ عضوية بدور «عامل»، والمالك يرقّي بعدها).
  static Future<FarmActionResult> joinFarmByCode(String rawCode) async {
    final userId = uid;
    if (userId == null) {
      return const FarmActionResult.failure(FarmFailure.notSignedIn);
    }
    final code = Farm.normalizeInviteCode(rawCode);
    if (!Farm.isWellFormedInviteCode(code)) {
      return const FarmActionResult.failure(FarmFailure.invalidCode);
    }

    Farm? farm;
    try {
      final result = await _db.collection('farm_invites').doc(code).get();
      final invite = result.data();
      if (!result.exists || invite == null || invite['active'] != true ||
          invite['code'] != code) {
        return const FarmActionResult.failure(FarmFailure.invalidCode);
      }
      final farmId = invite['farm_id']?.toString() ?? '';
      final ownerId = invite['owner_id']?.toString() ?? '';
      if (farmId.isEmpty || ownerId.isEmpty) {
        return const FarmActionResult.failure(FarmFailure.invalidCode);
      }
      farm = Farm(
        farmId: farmId,
        name: invite['farm_name']?.toString() ?? 'مزرعة بدون اسم',
        location: invite['location']?.toString() ?? '',
        ownerId: ownerId,
        inviteCode: code,
        createdAt: DateTime.tryParse(
              invite['farm_created_at']?.toString() ?? '',
            ) ??
            DateTime.now(),
      );
    } catch (error) {
      debugPrint('تعذر قراءة المزرعة بالكود: $error');
      return const FarmActionResult.failure(FarmFailure.offline);
    }

    final docId = FarmMember.docId(farm.farmId, userId);
    try {
      final existing = await _members.doc(docId).get();
      if (existing.exists && existing.data()?['active'] != false) {
        return const FarmActionResult.failure(FarmFailure.alreadyMember);
      }
    } catch (_) {
      // لو فشل الفحص بسبب الشبكة نكمل؛ الكتابة هتكشف المشكلة.
    }

    final member = FarmMember(
      memberId: docId,
      farmId: farm.farmId,
      userId: userId,
      userName: currentUserName,
      userPhone: currentUserPhone,
      role: FarmMemberRole.worker,
      joinedAt: DateTime.now(),
    );
    try {
      // الانضمام قرار صلاحيات؛ لا نضعه في طابور محلي كي لا يظهر كعضوية
      // مؤكدة قبل أن يتحقق Firestore من رمز الدعوة.
      await _members.doc(docId).set({
        ...member.toMap(),
        'invite_code': code,
      });
      await registerForFarmNotifications();
    } catch (error) {
      debugPrint('تعذر حفظ العضوية: $error');
      return const FarmActionResult.failure(FarmFailure.unknown);
    }
    return FarmActionResult.success(farm: farm, member: member);
  }

  /// تغيير دور عضو (المالك/المدير حسب الهرم).
  static Future<void> updateMemberRole(
    FarmMember member,
    FarmMemberRole role,
  ) async {
    if (member.isOwner || role.isOwner) return;
    await OfflineFarmStore.write(
      collection: membersCollection,
      docId: member.memberId,
      type: OfflineOperationType.update,
      data: {'role': role.name},
    );
  }

  /// توزيع قطاع على عضو.
  static Future<void> updateMemberSector(FarmMember member, String sector) async {
    if (member.isOwner) return;
    await OfflineFarmStore.write(
      collection: membersCollection,
      docId: member.memberId,
      type: OfflineOperationType.update,
      data: {'assigned_sector': sector.trim()},
    );
  }

  /// إزالة عضو (أو خروج العضو نفسه).
  static Future<void> removeMember(FarmMember member) async {
    if (member.isOwner) return;
    await OfflineFarmStore.write(
      collection: membersCollection,
      docId: member.memberId,
      type: OfflineOperationType.delete,
    );
  }

  /// الاشتراك بمزرعة بكود، مع مساحة العمل بتاعة الاشتراك.
  static Future<FarmActionResult> rotateInviteCode(Farm farm) async {
    final userId = uid;
    if (userId == null) {
      return const FarmActionResult.failure(FarmFailure.notSignedIn);
    }
    if (farm.ownerId != userId) {
      return const FarmActionResult.failure(FarmFailure.notAllowed);
    }
    try {
      if (!await OfflineFarmStore.hasInternet()) {
        return const FarmActionResult.failure(FarmFailure.offline);
      }
      final code = Farm.generateInviteCode();
      final farmRef = _farms.doc(farm.farmId);
      final batch = _db.batch()
        ..update(farmRef, {'invite_code': code})
        ..set(_db.collection('farm_invites').doc(code),
            _farmInvitePayload(farm.copyWith(inviteCode: code)));

      // حذف الرمز السابق عند وجوده، مع إبقاء المزارع التي أُنشئت قبل سجل
      // farm_invites سليمة؛ تدوير الرمز ينشئ لها سجل دعوة جديدًا.
      try {
        final oldInvite = await _db
            .collection('farm_invites')
            .doc(farm.inviteCode)
            .get();
        if (oldInvite.exists && oldInvite.data()?['farm_id'] == farm.farmId) {
          batch.delete(oldInvite.reference);
        }
      } catch (_) {
        // الرمز القديم قد يكون من إصدار سابق ولم يكن له مستند منفصل.
      }
      await batch.commit();
      return FarmActionResult.success(farm: farm.copyWith(inviteCode: code));
    } catch (error) {
      debugPrint('تعذر تجديد كود الدعوة: $error');
      return const FarmActionResult.failure(FarmFailure.unknown);
    }
  }

  // ───────────────────── العمليات الفنية ─────────────────────
  static List<FarmActivity> _mapActivities(QuerySnapshot<Map<String, dynamic>> snapshot) {
    final list = snapshot.docs
        .map((doc) => FarmActivity.fromMap(doc.id, doc.data()))
        .toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  static Query<Map<String, dynamic>> _activitiesQuery(String farmId) => _activities
      .where('farm_id', isEqualTo: farmId)
      .orderBy('created_at', descending: true)
      .limit(50);

  /// سجل سريع (مع نسخة محلية عند انقطاع الشبكة).
  static Future<List<FarmActivity>> loadActivities(
    String farmId, {
    FarmActivityFilter filter = const FarmActivityFilter(),
    String? viewerId,
  }) async {
    await OfflineFarmStore.flush();
    try {
      final list = await OfflineFarmStore.cachedList<FarmActivity>(
        key: 'activities_$farmId',
        fetch: () async => _mapActivities(await _activitiesQuery(farmId).get()),
        toJson: (activity) => {'id': activity.activityId, ...activity.toMap()},
        fromJson: (json) =>
            FarmActivity.fromMap(json['id']?.toString() ?? '', json),
      );
      return filter.apply(list, viewerId: viewerId);
    } catch (_) {
      // لا شبكة ولا نسخة محلية: سجل فاضي بدل رمي استثناء في الواجهة.
      return const [];
    }
  }

  /// بث مباشر للسجل؛ الفلترة على العميل عشان ما تحتاجش فهارس مركّبة.
  static Stream<List<FarmActivity>> watchActivities(
    String farmId, {
    FarmActivityFilter filter = const FarmActivityFilter(),
    String? viewerId,
  }) async* {
    try {
      await for (final snapshot in _activitiesQuery(farmId).snapshots()) {
        final list = _mapActivities(snapshot);
        await OfflineFarmStore.writeCache(
          'activities_$farmId',
          list
              .map((activity) => {'id': activity.activityId, ...activity.toMap()})
              .toList(growable: false),
        );
        yield filter.apply(list, viewerId: viewerId);
      }
    } catch (error) {
      debugPrint('تعذر بث السجل، بنستخدم النسخة المحلية: $error');
      yield await loadActivities(farmId, filter: filter, viewerId: viewerId);
    }
  }

  /// تسجيل عملية فنية: ضغط الصور محليًا ثم الرفع، ولو مفيش إنترنت بيتحفظ
  /// المستند + مسارات الصور في الطابور المحلي ويترفع لوحده بعدين.
  static Future<FarmSubmissionResult> submitActivity({
    required Farm farm,
    required FarmMember member,
    required FarmActivityType type,
    required String description,
    String sectorName = '',
    List<File> images = const [],
  }) async {
    final selected = images.take(FarmActivity.maxImages).toList(growable: false);
    final activityId = _activities.doc().id;
    final online = await OfflineFarmStore.hasInternet();

    final compressed = <File>[];
    for (final image in selected) {
      final result = await compressImage(image);
      if (result != null) compressed.add(result);
    }

    final activity = FarmActivity(
      activityId: activityId,
      farmId: farm.farmId,
      sectorName: sectorName.trim(),
      createdById: member.userId,
      creatorName: member.userName,
      creatorRole: member.role,
      activityType: type,
      description: description.trim(),
      status: FarmActivityStatus.pendingReview,
      createdAt: DateTime.now(),
      isSynced: compressed.isEmpty && online,
      pendingImages: compressed.length,
    );

    await OfflineFarmStore.write(
      collection: activitiesCollection,
      docId: activityId,
      type: OfflineOperationType.set,
      data: activity.toMap(),
    );

    var queued = compressed.isNotEmpty;
    if (compressed.isNotEmpty) {
      await _enqueueUploads(
        farmId: farm.farmId,
        activityId: activityId,
        files: compressed,
      );
      if (online) {
        await flushPendingUploads();
        queued = await pendingUploadsCount() > 0;
      }
    }
    return FarmSubmissionResult(activity: activity, queued: queued);
  }

  /// مراجعة عملية: الحالة + الملاحظات الفنية.
  static Future<void> reviewActivity({
    required FarmActivity activity,
    required FarmMember reviewer,
    String notes = '',
  }) async {
    if (!reviewer.role.canReviewActivities) return;
    await OfflineFarmStore.write(
      collection: activitiesCollection,
      docId: activity.activityId,
      type: OfflineOperationType.update,
      data: {
        'status': FarmActivityStatus.reviewed.wireName,
        'reviewed_by': reviewer.userId,
        'engineer_notes': notes.trim(),
      },
    );
  }

  /// تصحيح وصف عملية (صاحبها أو من له صلاحية المراجعة).
  static Future<void> updateActivityNotes({
    required FarmActivity activity,
    required String description,
  }) async {
    await OfflineFarmStore.write(
      collection: activitiesCollection,
      docId: activity.activityId,
      type: OfflineOperationType.update,
      data: {'description': description.trim()},
    );
  }

  // ───────────────────── ضغط الصور ورفعها ─────────────────────
  /// ضغط الصورة قبل الرفع: أقصى عرض 1080 بكسل وجودة 75% (~200–300 كيلوبايت).
  static Future<File?> compressImage(File source) async {
    try {
      final dir = await getTemporaryDirectory();
      final target =
          '${dir.path}/farm_${DateTime.now().microsecondsSinceEpoch}_${source.uri.pathSegments.last}';
      final result = await FlutterImageCompress.compressAndGetFile(
        source.absolute.path,
        target,
        minWidth: 1080,
        quality: 75,
        format: CompressFormat.jpeg,
      );
      if (result == null) return source;
      return File(result.path);
    } catch (error) {
      debugPrint('تعذر ضغط الصورة، هنرفع الأصل: $error');
      return source.existsSync() ? source : null;
    }
  }

  static Future<void> _enqueueUploads({
    required String farmId,
    required String activityId,
    required List<File> files,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_pendingUploadsKey) ?? const <String>[];
    final entries = raw.map(_decodeEntry).whereType<Map<String, dynamic>>().toList();
    entries.add({
      'farm_id': farmId,
      'activity_id': activityId,
      'paths': files.map((file) => file.path).toList(growable: false),
      'created_at': DateTime.now().toIso8601String(),
    });
    await prefs.setStringList(
      _pendingUploadsKey,
      entries.map((entry) => jsonEncode(entry)).toList(growable: false),
    );
  }

  static Map<String, dynamic>? _decodeEntry(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> _readQueue() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_pendingUploadsKey) ?? const <String>[];
  }

  static Future<void> _writeQueue(List<String> entries) async {
    final prefs = await SharedPreferences.getInstance();
    if (entries.isEmpty) {
      await prefs.remove(_pendingUploadsKey);
    } else {
      await prefs.setStringList(_pendingUploadsKey, entries);
    }
  }

  /// عدد العمليات اللي لسه صورها في الانتظار.
  static Future<int> pendingUploadsCount() async => (await _readQueue()).length;

  /// رفع كل الصور المؤجلة. تُعاد عدد العمليات اللي اتزامنت.
  static Future<int> flushPendingUploads() async {
    if (!await OfflineFarmStore.hasInternet()) return 0;
    final entries = await _readQueue();
    if (entries.isEmpty) return 0;

    var completed = 0;
    final remaining = <String>[];
    for (final raw in entries) {
      final entry = _decodeEntry(raw);
      if (entry == null) continue;
      final farmId = entry['farm_id']?.toString() ?? '';
      final activityId = entry['activity_id']?.toString() ?? '';
      final paths = (entry['paths'] as List?)
              ?.map((path) => path?.toString() ?? '')
              .where((path) => path.isNotEmpty)
              .toList(growable: false) ??
          const <String>[];
      if (farmId.isEmpty || activityId.isEmpty || paths.isEmpty) continue;

      try {
        final urls = <String>[];
        for (var index = 0; index < paths.length; index++) {
          final file = File(paths[index]);
          if (!file.existsSync()) continue;
          final ref = FirebaseStorage.instance.ref(
            'farms/$farmId/activities/$activityId/${DateTime.now().millisecondsSinceEpoch}_$index.jpg',
          );
          await ref.putFile(
            file,
            SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public,max-age=86400'),
          );
          urls.add(await ref.getDownloadURL());
        }
        await OfflineFarmStore.write(
          collection: activitiesCollection,
          docId: activityId,
          type: OfflineOperationType.update,
          data: {
            'image_urls': urls,
            'pending_images': 0,
            'is_synced': true,
          },
        );
        completed++;
      } catch (error) {
        debugPrint('تعذر رفع صور العملية $activityId: $error');
        remaining.add(raw);
      }
    }
    await _writeQueue(remaining);
    return completed;
  }

  /// تسجيل جهاز المستخدم لإشعارات المزرعة (FCM).
  ///
  /// التوكن بيتحفظ تحت حساب المستخدم نفسه في `users/{uid}/farm_push_devices`،
  /// والـCloud Function بتقرأه بإذن إداري وقت إنشاء العملية.
  static Future<void> registerForFarmNotifications() async {
    final userId = uid;
    if (userId == null) return;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      await _db
          .collection('users')
          .doc(userId)
          .collection('farm_push_devices')
          .doc(token)
          .set({
        'token': token,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      unawaited(flushPendingUploads());
    } catch (error) {
      debugPrint('تعذر تسجيل جهاز إشعارات المزرعة: $error');
    }
  }
}
