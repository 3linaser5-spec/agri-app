import 'package:flutter_test/flutter_test.dart';

import 'package:agri_app/services/offline_outbox.dart';

void main() {
  OfflineOperation operation({
    String userId = 'user-1',
    String docId = 'doc-1',
    OfflineOperationType type = OfflineOperationType.set,
    Map<String, dynamic>? data,
  }) =>
      OfflineOperation(
        userId: userId,
        collection: 'farmTasks',
        docId: docId,
        type: type,
        data: data,
        createdAt: DateTime(2026, 11, 26, 10),
      );

  test('a later set replaces the earlier document payload', () {
    final outbox = OfflineOutbox()
      ..add(operation(data: {'title': 'قديم', 'notes': 'ملاحظة'}))
      ..add(operation(data: {'title': 'جديد'}));
    expect(outbox.length, 1);
    expect(outbox.operations.single.data!['title'], 'جديد');
    expect(outbox.operations.single.data!.containsKey('notes'), isFalse);
  });

  test('updates merge into a queued set without losing earlier set fields', () {
    final outbox = OfflineOutbox()
      ..add(operation(data: {'title': 'ري', 'notes': 'ملاحظة'}))
      ..add(operation(type: OfflineOperationType.update, data: {'done': true}));
    expect(outbox.length, 1);
    expect(outbox.operations.single.type, OfflineOperationType.set);
    expect(outbox.operations.single.data, {
      'title': 'ري',
      'notes': 'ملاحظة',
      'done': true,
    });
  });

  test('delete remains queued after superseding pending writes for that document', () {
    final outbox = OfflineOutbox()
      ..add(operation())
      ..add(operation(type: OfflineOperationType.delete));
    expect(outbox.length, 1);
    expect(outbox.operations.single.type, OfflineOperationType.delete);
  });

  test('a write after a queued delete stays after the tombstone', () {
    final outbox = OfflineOutbox()
      ..add(operation(type: OfflineOperationType.delete))
      ..add(operation(data: {'title': 'بعد الحذف'}));
    expect(outbox.length, 2);
    expect(outbox.operations.first.type, OfflineOperationType.delete);
    expect(outbox.operations.last.type, OfflineOperationType.set);
  });

  test('a newer set replaces later writes but keeps the prior delete ordered', () {
    final outbox = OfflineOutbox()
      ..add(operation(type: OfflineOperationType.delete))
      ..add(operation(data: {'title': 'نسخة أقدم بعد الحذف'}))
      ..add(operation(data: {'title': 'أحدث نسخة بعد الحذف'}));

    expect(outbox.length, 2);
    expect(outbox.operations.first.type, OfflineOperationType.delete);
    expect(outbox.operations.last.type, OfflineOperationType.set);
    expect(outbox.operations.last.data!['title'], 'أحدث نسخة بعد الحذف');
  });

  test('operations for separate account queues never coalesce', () {
    final outbox = OfflineOutbox()
      ..add(operation(userId: 'user-1', data: {'title': 'خاص بالأول'}))
      ..add(operation(userId: 'user-2', data: {'title': 'خاص بالثاني'}));
    expect(outbox.length, 2);
    expect(outbox.operations.first.userId, 'user-1');
    expect(outbox.operations.last.userId, 'user-2');
  });

  test('operations on different documents are all kept', () {
    final outbox = OfflineOutbox()
      ..add(operation(docId: 'a'))
      ..add(operation(docId: 'b'));
    expect(outbox.length, 2);
  });

  test('removeAt ignores out-of-range indexes', () {
    final outbox = OfflineOutbox()..add(operation());
    outbox.removeAt(5);
    expect(outbox.length, 1);
    outbox.removeAt(0);
    expect(outbox.isEmpty, isTrue);
  });

  test('encodes and decodes the queue, skipping corrupt entries', () {
    final outbox = OfflineOutbox()
      ..add(operation(data: {'title': 'ري'}))
      ..add(operation(
        docId: 'doc-2',
        type: OfflineOperationType.delete,
      ))
      ..add(operation(
        docId: 'doc-2',
        type: OfflineOperationType.update,
        data: {'done': true},
      ));
    final restored = OfflineOutbox.decode(outbox.encode());
    expect(restored.length, 3);
    expect(restored.operations.first.data!['title'], 'ري');
    expect(restored.operations[1].type, OfflineOperationType.delete);
    expect(restored.operations.last.type, OfflineOperationType.update);
    expect(restored.operations.last.data!['done'], true);

    expect(OfflineOutbox.decode(null).isEmpty, isTrue);
    expect(OfflineOutbox.decode('not json').isEmpty, isTrue);
    expect(OfflineOutbox.decode('[{"doc_id":"x"}]').isEmpty, isTrue);
  });

  test('unknown operation types fall back to set', () {
    final restored = OfflineOutbox.decode(
      '[{"collection":"farmTasks","doc_id":"d","type":"weird"}]',
    );
    expect(restored.operations.single.type, OfflineOperationType.set);
  });
}
