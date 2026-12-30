import 'dart:convert';

/// نوع عملية مكتوبة في طابور المزامنة.
enum OfflineOperationType { set, update, delete }

/// عملية كتابة مؤجلة تُنفَّذ عند رجوع الإنترنت.
class OfflineOperation {
  final String? userId;
  final String collection;
  final String docId;
  final OfflineOperationType type;
  final Map<String, dynamic>? data;
  final DateTime createdAt;

  const OfflineOperation({
    this.userId,
    required this.collection,
    required this.docId,
    required this.type,
    this.data,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
    'user_id': userId,
    'collection': collection,
    'doc_id': docId,
    'type': type.name,
    'data': data,
    'created_at': createdAt.toIso8601String(),
  };

  static OfflineOperation? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final collection = raw['collection']?.toString() ?? '';
    final docId = raw['doc_id']?.toString() ?? '';
    if (collection.isEmpty || docId.isEmpty) return null;
    final type = OfflineOperationType.values.firstWhere(
      (value) => value.name == raw['type']?.toString(),
      orElse: () => OfflineOperationType.set,
    );
    final data = raw['data'];
    return OfflineOperation(
      userId: raw['user_id']?.toString(),
      collection: collection,
      docId: docId,
      type: type,
      data: data is Map ? Map<String, dynamic>.from(data) : null,
      createdAt:
          DateTime.tryParse(raw['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

/// طابور كتابات محلي نقي (بدون Firebase) حتى يمكن اختباره مباشرة.
class OfflineOutbox {
  final List<OfflineOperation> operations;

  OfflineOutbox([Iterable<OfflineOperation> initial = const []])
    : operations = List.of(initial);

  int get length => operations.length;

  bool get isEmpty => operations.isEmpty;

  /// إضافة عملية مع الحفاظ على ترتيب الحذف والكتابة لكل مستند. يحاكي set
  /// استبدال المستند، بينما يدمج update حقوله كما يفعل Firestore.
  void add(OfflineOperation operation) {
    bool matches(OfflineOperation item) =>
        item.userId == operation.userId &&
        item.collection == operation.collection &&
        item.docId == operation.docId;
    if (operation.type == OfflineOperationType.delete) {
      operations.removeWhere(matches);
      operations.add(operation);
      return;
    }

    if (operation.type == OfflineOperationType.set) {
      final lastDeleteIndex = operations.lastIndexWhere(
        (item) => matches(item) && item.type == OfflineOperationType.delete,
      );
      if (lastDeleteIndex >= 0) {
        for (
          var index = operations.length - 1;
          index > lastDeleteIndex;
          index--
        ) {
          if (matches(operations[index])) operations.removeAt(index);
        }
      } else {
        operations.removeWhere(matches);
      }
      operations.add(operation);
      return;
    }

    final previousIndex = operations.lastIndexWhere(matches);
    if (previousIndex >= 0 &&
        operations[previousIndex].type != OfflineOperationType.delete) {
      final previous = operations[previousIndex];
      operations[previousIndex] = OfflineOperation(
        userId: operation.userId,
        collection: operation.collection,
        docId: operation.docId,
        type: previous.type,
        data: {...?previous.data, ...?operation.data},
        createdAt: operation.createdAt,
      );
      return;
    }
    operations.add(operation);
  }

  void removeAt(int index) {
    if (index >= 0 && index < operations.length) operations.removeAt(index);
  }

  void clear() => operations.clear();

  String encode() => jsonEncode(
    operations.map((item) => item.toMap()).toList(growable: false),
  );

  static OfflineOutbox decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return OfflineOutbox();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return OfflineOutbox();
      return OfflineOutbox(
        decoded.map(OfflineOperation.fromMap).whereType<OfflineOperation>(),
      );
    } catch (_) {
      return OfflineOutbox();
    }
  }
}
