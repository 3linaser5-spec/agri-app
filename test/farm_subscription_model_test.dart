import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agri_app/services/farm_subscription_service.dart';

void main() {
  group('طلب اشتراك إدارة المزارع (بالمدة فقط)', () {
    test('قراءة الطلب من البيانات مع الحقول الأساسية', () {
      final request = FarmSubscriptionRequest.fromData('u1', {
        'uid': 'u1',
        'name': ' أحمد ',
        'phone': '01012345678',
        'service': 'farm_workspace',
        'status': 'pending',
        'months': 0,
        'created_at': Timestamp.fromDate(DateTime(2026, 1, 5)),
      });

      expect(request.uid, 'u1');
      expect(request.name, 'أحمد');
      expect(request.phone, '01012345678');
      expect(request.isPending, isTrue);
      expect(request.isActive, isFalse);
      expect(request.months, 0);
      expect(request.requestedAt, DateTime(2026, 1, 5));
      expect(request.expiresAt, isNull);
      expect(request.remainingMonths, 0);
    });

    test('الاشتراك المعتمد والساري يظهر بالمتبقي', () {
      final request = FarmSubscriptionRequest.fromData('u2', {
        'uid': 'u2',
        'status': 'approved',
        'months': 3,
        'expires_at': Timestamp.fromDate(
          DateTime.now().add(const Duration(days: 62)),
        ),
      });

      expect(request.isApproved, isTrue);
      expect(request.isExpired, isFalse);
      expect(request.isActive, isTrue);
      expect(request.remainingMonths, 3);
    });

    test('الاشتراك المنتهي يعتبر غير نشط', () {
      final request = FarmSubscriptionRequest.fromData('u3', {
        'uid': 'u3',
        'status': 'approved',
        'months': 1,
        'expires_at': Timestamp.fromDate(
          DateTime.now().subtract(const Duration(days: 2)),
        ),
      });

      expect(request.isApproved, isTrue);
      expect(request.isExpired, isTrue);
      expect(request.isActive, isFalse);
      expect(request.remainingDays, 0);
      expect(request.remainingMonths, 0);
    });

    test('الحقول الناقصة تتقرأ بقيم آمنة', () {
      final request = FarmSubscriptionRequest.fromData('u4', const {});

      expect(request.uid, 'u4');
      expect(request.name, 'مستخدم');
      expect(request.status, 'pending');
      expect(request.months, 0);
      expect(request.requestedAt, isNull);
    });

    test('إضافة الشهور بتراعي آخر يوم في الشهر', () {
      expect(
        FarmSubscriptionService.addMonths(DateTime(2026, 1, 31), 1),
        DateTime(2026, 2, 28),
      );
      expect(
        FarmSubscriptionService.addMonths(DateTime(2026, 1, 15), 3),
        DateTime(2026, 4, 15),
      );
      expect(
        FarmSubscriptionService.addMonths(DateTime(2026, 11, 30), 3),
        DateTime(2027, 2, 28),
      );
      expect(
        FarmSubscriptionService.addMonths(DateTime(2028, 1, 31), 1),
        DateTime(2028, 2, 29),
      );
      expect(
        FarmSubscriptionService.addMonths(DateTime(2026, 6, 1, 9, 30), 12),
        DateTime(2027, 6, 1, 9, 30),
      );
    });
  });
}
