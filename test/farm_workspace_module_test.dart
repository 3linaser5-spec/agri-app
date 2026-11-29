import 'dart:math';

import 'package:agri_app/models/farm_activity_model.dart';
import 'package:agri_app/models/farm_member_model.dart';
import 'package:agri_app/models/farm_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('نموذج المزرعة', () {
    test('كود الدعوة صالح وفريد وبحروف من غير المتشابهة', () {
      final rng = Random(7);
      final codes = <String>{};
      for (var i = 0; i < 50; i++) {
        final code = Farm.generateInviteCode(random: rng);
        expect(code.length, Farm.inviteCodeLength);
        expect(Farm.isWellFormedInviteCode(code), isTrue, reason: code);
        expect(code.contains('0'), isFalse);
        expect(code.contains('O'), isFalse);
        expect(code.contains('1'), isFalse);
        codes.add(code);
      }
      expect(codes.length, greaterThan(45));
    });

    test('تطبيع الكود يتجاهل المسافات والشرطات وحالة الحروف', () {
      expect(Farm.normalizeInviteCode(' ab-c2 34 '), 'ABC234');
      expect(Farm.isWellFormedInviteCode('ab-c234'), isTrue);
      // الأرقام المتشابهة (1/0) مش داخلة في الأبجدية أصلًا.
      expect(Farm.isWellFormedInviteCode('AB123C'), isFalse);
      expect(Farm.isWellFormedInviteCode('AB12'), isFalse);
      expect(Farm.isWellFormedInviteCode('ABI234'), isFalse);
      expect(Farm.isWellFormedInviteCode(''), isFalse);
    });

    test('fromMap/toMap بيمشي رايح جاي من غير فقد', () {
      final farm = Farm(
        farmId: 'farm1',
        name: 'مزرعة النخيل',
        location: 'النوبارية',
        ownerId: 'uid1',
        inviteCode: 'ABC234',
        createdAt: DateTime.utc(2026, 1, 2, 3, 4),
      );
      final restored = Farm.fromMap(farm.farmId, farm.toMap());
      expect(restored.name, farm.name);
      expect(restored.location, farm.location);
      expect(restored.ownerId, farm.ownerId);
      expect(restored.inviteCode, farm.inviteCode);
      expect(restored.createdAt, farm.createdAt);
      expect(restored.isValid, isTrue);
      expect(restored.inviteMessage(), contains(farm.inviteCode));
      expect(restored.copyWith(name: 'تانية').name, 'تانية');
    });

    test('بيانات ناقصة بتقع على قيم آمنة', () {
      final farm = Farm.fromMap('x', const {});
      expect(farm.farmId, 'x');
      expect(farm.name, 'مزرعة بدون اسم');
      expect(farm.inviteCode, '');
      expect(farm.isValid, isFalse);
    });
  });

  group('أدوار الفريق', () {
    test('ترتيب الصلاحيات من المالك للعامل', () {
      expect(FarmMemberRole.owner.rank, lessThan(FarmMemberRole.manager.rank));
      expect(FarmMemberRole.manager.rank, lessThan(FarmMemberRole.engineer.rank));
      expect(FarmMemberRole.engineer.rank, lessThan(FarmMemberRole.worker.rank));
    });

    test('صلاحيات كل دور', () {
      expect(FarmMemberRole.owner.canDeleteFarm, isTrue);
      expect(FarmMemberRole.manager.canDeleteFarm, isFalse);
      expect(FarmMemberRole.manager.canManageTeam, isTrue);
      expect(FarmMemberRole.engineer.canManageTeam, isFalse);
      expect(FarmMemberRole.engineer.canReviewActivities, isTrue);
      expect(FarmMemberRole.worker.canReviewActivities, isFalse);
      expect(FarmMemberRole.worker.isWorker, isTrue);
      expect(FarmMemberRole.manager.canSubmitTechnicalReport, isTrue);
    });

    test('الأدوار القابلة للمنح حسب الهرم', () {
      expect(FarmMemberRole.owner.assignableRoles, contains(FarmMemberRole.manager));
      expect(FarmMemberRole.manager.assignableRoles, isNot(contains(FarmMemberRole.manager)));
      expect(FarmMemberRole.owner.assignableRoles, isNot(contains(FarmMemberRole.owner)));
      expect(FarmMemberRole.engineer.assignableRoles, isEmpty);
      expect(FarmMemberRole.worker.assignableRoles, isEmpty);
    });

    test('fromName بترجع عامل لأي قيمة غير معروفة', () {
      expect(FarmMemberRole.fromName('manager'), FarmMemberRole.manager);
      expect(FarmMemberRole.fromName('sultan'), FarmMemberRole.worker);
      expect(FarmMemberRole.fromName(null), FarmMemberRole.worker);
    });
  });

  group('نموذج العضو', () {
    FarmMember member(String id, FarmMemberRole role, {String sector = ''}) =>
        FarmMember(
          memberId: FarmMember.docId('f1', id),
          farmId: 'f1',
          userId: id,
          userName: 'عضو $id',
          role: role,
          assignedSector: sector,
          joinedAt: DateTime.utc(2026, 3, 1),
        );

    test('معرّف المستند ثابت ومطابق لقواعد الأمان', () {
      expect(FarmMember.docId('farm9', 'user7'), 'farm9_user7');
    });

    test('fromMap/toMap بيمشي رايح جاي', () {
      final source = member('u1', FarmMemberRole.engineer, sector: 'شمالي');
      final restored = FarmMember.fromMap(source.memberId, source.toMap());
      expect(restored.userId, 'u1');
      expect(restored.role, FarmMemberRole.engineer);
      expect(restored.assignedSector, 'شمالي');
      expect(restored.active, isTrue);
      expect(restored.sectorLabel, 'شمالي');
      expect(restored.summary, contains('المهندس'));
      expect(restored.isOwner, isFalse);
    });

    test('القطاع الفاضي معناه كل المزرعة', () {
      expect(member('u2', FarmMemberRole.worker).sectorLabel, 'كل المزرعة');
    });

    test('ترتيب الفريق بالأدوار ثم الاسم', () {
      final list = [
        member('w', FarmMemberRole.worker),
        member('o', FarmMemberRole.owner),
        member('e', FarmMemberRole.engineer),
        member('m', FarmMemberRole.manager),
      ];
      sortFarmMembers(list);
      expect(list.map((m) => m.role),
          [FarmMemberRole.owner, FarmMemberRole.manager, FarmMemberRole.engineer, FarmMemberRole.worker]);
    });

    test('توزيع القطاعات', () {
      final members = [
        member('a', FarmMemberRole.worker, sector: 'شمالي'),
        member('b', FarmMemberRole.worker, sector: 'جنوبي'),
        member('c', FarmMemberRole.engineer),
      ];
      expect(membersInSector(members, 'شمالي').map((m) => m.userId), ['a']);
      expect(membersInSector(members, '').length, 3);
      expect(membersInSector(members, 'غير موجود'), isEmpty);
      expect(member('x', FarmMemberRole.worker).copyWith(active: false).active,
          isFalse);
    });
  });

  group('نموذج العملية الفنية', () {
    FarmActivity activity({
      String id = 'a1',
      FarmActivityType type = FarmActivityType.irrigation,
      FarmActivityStatus status = FarmActivityStatus.pendingReview,
      String creator = 'u1',
      List<String> images = const [],
    }) =>
        FarmActivity(
          activityId: id,
          farmId: 'f1',
          sectorName: 'شمالي',
          createdById: creator,
          creatorName: 'أحمد',
          creatorRole: FarmMemberRole.worker,
          activityType: type,
          description: 'ري 3 ساعات',
          imageUrls: images,
          status: status,
          createdAt: DateTime.utc(2026, 4, 5, 10),
        );

    test('أنواع العمليات وحالات المراجعة', () {
      expect(FarmActivityType.quickActions, isNotEmpty);
      expect(FarmActivityType.fromName('spraying'), FarmActivityType.spraying);
      expect(FarmActivityType.fromName('غير معروف'), FarmActivityType.inspection);
      expect(FarmActivityStatus.fromWire('reviewed'), FarmActivityStatus.reviewed);
      expect(FarmActivityStatus.fromWire('x'), FarmActivityStatus.pendingReview);
      expect(FarmActivityType.irrigation.label, 'ري');
    });

    test('fromMap/toMap بيمشي رايح جاي', () {
      final source = activity(images: const ['u1', 'u2']);
      final restored = FarmActivity.fromMap(source.activityId, source.toMap());
      expect(restored.farmId, 'f1');
      expect(restored.sectorName, 'شمالي');
      expect(restored.activityType, FarmActivityType.irrigation);
      expect(restored.status, FarmActivityStatus.pendingReview);
      expect(restored.imageUrls.length, 2);
      expect(restored.isReviewed, isFalse);
      expect(restored.displayText, 'ري 3 ساعات');
      expect(restored.sectorLabel, 'شمالي');
      expect(restored.imagesLabel, contains('2 صورة'));
    });

    test('النسخ المعدّل وحالة الصور المؤجلة', () {
      final reviewed = activity(status: FarmActivityStatus.reviewed)
          .copyWith(engineerNotes: 'تمام', pendingImages: 2);
      expect(reviewed.isReviewed, isTrue);
      expect(reviewed.imagesLabel, contains('في الانتظار'));
      expect(activity().copyWith(description: '').displayText, '');
      expect(
          activity().copyWith(aiDiagnosisHint: 'نقص زنك').displayText, 'ري 3 ساعات');
    });

    test('فلتر السجل بالنوع والقطاع والحالة', () {
      final list = [
        activity(id: 'a', type: FarmActivityType.irrigation),
        activity(
            id: 'b',
            type: FarmActivityType.spraying,
            status: FarmActivityStatus.reviewed),
        activity(id: 'c', type: FarmActivityType.irrigation, creator: 'u2'),
      ];
      const empty = FarmActivityFilter();
      expect(empty.isEmpty, isTrue);
      expect(empty.apply(list).length, 3);

      final irrigation =
          empty.copyWith(type: FarmActivityType.irrigation);
      expect(irrigation.apply(list).map((a) => a.activityId), ['a', 'c']);

      final reviewedOnly =
          empty.copyWith(status: FarmActivityStatus.reviewed);
      expect(reviewedOnly.apply(list).map((a) => a.activityId), ['b']);

      final otherSector = empty.copyWith(sector: 'جنوبي');
      expect(otherSector.apply(list), isEmpty);

      final minePending = empty.copyWith(onlyPendingMine: true);
      expect(minePending.apply(list, viewerId: 'u1').map((a) => a.activityId),
          ['a']);
      expect(minePending.copyWith(clearType: true).type, isNull);
      expect(
          otherSector.copyWith(clearSector: true).sector, isNull);
    });
  });
}
