import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../models/satellite_monitoring_model.dart';

class SatelliteMonitoringService {
  SatelliteMonitoringService._();

  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  static final FirebaseFunctions _functions =
      FirebaseFunctions.instanceFor(region: 'europe-west1');

  static String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  static CollectionReference<Map<String, dynamic>> _fields(String uid) =>
      _firestore.collection('users').doc(uid).collection('satellite_fields');

  static CollectionReference<Map<String, dynamic>> _fieldNotes(
    String uid,
    String fieldId,
  ) =>
      _fields(uid).doc(fieldId).collection('field_notes');

  static CollectionReference<Map<String, dynamic>> _runs(
    String uid,
    String fieldId,
  ) =>
      _fields(uid).doc(fieldId).collection('analysis_runs');

  static CollectionReference<Map<String, dynamic>> _observations(
    String uid,
    String fieldId,
    String runId,
  ) =>
      _runs(uid, fieldId).doc(runId).collection('observations');

  static Future<String> uploadScoutingPhoto({
    required String fieldId,
    required String routeId,
    required String sampleId,
    required File image,
  }) async {
    final uid = _uid;
    if (uid == null) throw StateError('سجّل الدخول لرفع صورة المعاينة.');
    final bytes = await image.length();
    if (bytes == 0 || bytes > 5 * 1024 * 1024) {
      throw ArgumentError('حجم الصورة يجب أن يكون أقل من 5 ميجابايت.');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(fieldId) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(routeId)) {
      throw ArgumentError('معرّف الحقل أو جولة التفقد غير صالح.');
    }
    final safeSampleId = sampleId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (safeSampleId.isEmpty || safeSampleId.length > 80) {
      throw ArgumentError('معرّف نقطة المعاينة غير صالح.');
    }
    final reference = FirebaseStorage.instance.ref(
      'users/$uid/satellite_fields/$fieldId/scouting_routes/$routeId/'
      'checkpoints/$safeSampleId/${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await reference.putFile(
      image,
      SettableMetadata(
        contentType: 'image/jpeg',
        cacheControl: 'private,max-age=3600',
      ),
    );
    return reference.fullPath;
  }

  static Future<String> scoutingPhotoDownloadUrl(String storagePath) async {
    final uid = _uid;
    if (uid == null) throw StateError('سجّل الدخول لعرض صورة المعاينة.');
    if (!_isOwnedScoutingPhotoPath(uid, storagePath)) {
      throw ArgumentError('مسار الصورة لا يتبع حقلًا تملكه.');
    }
    return FirebaseStorage.instance.ref(storagePath).getDownloadURL();
  }

  static Future<void> deleteScoutingPhoto(String storagePath) async {
    final uid = _uid;
    if (uid == null) return;
    if (!_isOwnedScoutingPhotoPath(uid, storagePath)) {
      throw ArgumentError('مسار الصورة لا يتبع حقلًا تملكه.');
    }
    await FirebaseStorage.instance.ref(storagePath).delete();
  }

  static bool _isOwnedScoutingPhotoPath(String uid, String storagePath) {
    final parts = storagePath.split('/');
    return parts.length == 9 &&
        parts[0] == 'users' &&
        parts[1] == uid &&
        parts[2] == 'satellite_fields' &&
        parts[3].isNotEmpty &&
        parts[4] == 'scouting_routes' &&
        parts[5].isNotEmpty &&
        parts[6] == 'checkpoints' &&
        parts[7].isNotEmpty &&
        parts[8].endsWith('.jpg');
  }

  static Stream<List<HlsField>> watchFields() {
    final uid = _uid;
    if (uid == null) return Stream.value(const []);
    return _fields(uid).snapshots().map((snapshot) {
      final fields = <HlsField>[];
      for (final document in snapshot.docs) {
        try {
          fields.add(HlsField.fromFirestore(document));
        } catch (error) {
          debugPrint('تجاوز حقل متابعة غير صالح: $error');
        }
      }
      fields.sort((a, b) => a.name.compareTo(b.name));
      return fields;
    });
  }

  static Future<String> saveField(HlsField field) async {
    final uid = _uid;
    if (uid == null) throw StateError('سجّل الدخول لحفظ الحقل.');
    _validateField(field);
    final fieldId = field.id.isEmpty ? _fields(uid).doc().id : field.id;
    final payload = <String, dynamic>{
      'name': field.name.trim(),
      'crop': field.crop.trim(),
      'linked_program_id': field.linkedProgramId,
      'planting_date': field.plantingDate.toIso8601String(),
      'polygon': field.polygon.map((point) => point.toMap()).toList(),
    };
    await _functions.httpsCallable('saveSatelliteField').call({
      'fieldId': fieldId,
      'field': payload,
    });
    return fieldId;
  }

  static Future<void> addNote({
    required String fieldId,
    required String text,
    String? category,
  }) async {
    final uid = _uid;
    final trimmed = text.trim();
    if (uid == null) throw StateError('سجّل الدخول لحفظ الملاحظة.');
    if (trimmed.isEmpty || trimmed.length > 2000) {
      throw ArgumentError('اكتب ملاحظة من 1 إلى 2000 حرف.');
    }
    final normalizedCategory = category?.trim();
    if (normalizedCategory != null && normalizedCategory.length > 64) {
      throw ArgumentError('تصنيف الملاحظة يجب ألا يتجاوز 64 حرفًا.');
    }
    await _fieldNotes(uid, fieldId).add({
      'text': trimmed,
      'category': normalizedCategory?.isNotEmpty == true
          ? normalizedCategory
          : 'عام',
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  static Stream<List<HlsFieldNote>> watchNotes(String fieldId) {
    final uid = _uid;
    if (uid == null) return Stream.value(const []);
    return _fieldNotes(uid, fieldId).snapshots().map((snapshot) {
      final result = snapshot.docs.map(HlsFieldNote.fromFirestore).toList();
      result.sort((a, b) =>
          (b.createdAt ?? DateTime(1970)).compareTo(a.createdAt ?? DateTime(1970)));
      return result;
    });
  }

  static Stream<List<HlsAnalysisRun>> watchRuns(String fieldId) {
    final uid = _uid;
    if (uid == null) return Stream.value(const []);
    return _runs(uid, fieldId).snapshots().map((snapshot) {
      final result = snapshot.docs.map(HlsAnalysisRun.fromFirestore).toList();
      result.sort((a, b) =>
          (b.requestedAt ?? DateTime(1970)).compareTo(a.requestedAt ?? DateTime(1970)));
      return result;
    });
  }

  static Stream<List<HlsObservation>> watchObservations({
    required String fieldId,
    required String runId,
  }) {
    final uid = _uid;
    if (uid == null) return Stream.value(const []);
    return _observations(uid, fieldId, runId).snapshots().map((snapshot) {
      final result = snapshot.docs.map(HlsObservation.fromFirestore).toList();
      result.sort((a, b) => a.date.compareTo(b.date));
      return result;
    });
  }

  static Future<Map<String, dynamic>> requestAnalysis({
    required String fieldId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final result = await _functions.httpsCallable('requestHlsCropAnalysis').call({
      'fieldId': fieldId,
      'startDate': _isoDate(startDate),
      'endDate': _isoDate(endDate),
    });
    return Map<String, dynamic>.from(result.data as Map);
  }

  static Future<Map<String, dynamic>> refreshAnalysis({
    required String fieldId,
    required String runId,
  }) async {
    final result = await _functions
        .httpsCallable(
          'getHlsCropAnalysisStatus',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 540)),
        )
        .call({'fieldId': fieldId, 'runId': runId});
    return Map<String, dynamic>.from(result.data as Map);
  }

  static Future<void> deleteField(String fieldId) async {
    final uid = _uid;
    if (uid == null) throw StateError('سجّل الدخول أولاً.');
    await _functions.httpsCallable(
      'deleteSatelliteField',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 540)),
    ).call({'fieldId': fieldId});
  }

  static void _validateField(HlsField field) {
    if (field.name.trim().isEmpty || field.name.trim().length > 100) {
      throw ArgumentError('اسم الحقل مطلوب، وبحد أقصى 100 حرف.');
    }
    if (field.crop.trim().isEmpty || field.crop.trim().length > 100) {
      throw ArgumentError('اكتب اسم المحصول.');
    }
    if (field.polygon.length < 3 || field.polygon.length > 25) {
      throw ArgumentError('ارسم حدودًا من 3 إلى 25 نقطة.');
    }
    for (final point in field.polygon) {
      if (!point.latitude.isFinite ||
          !point.longitude.isFinite ||
          point.latitude < -90 ||
          point.latitude > 90 ||
          point.longitude < -180 ||
          point.longitude > 180) {
        throw ArgumentError('إحداثيات حدود الحقل غير صالحة.');
      }
    }
    if (field.areaSquareMeters < 100 || field.areaSquareMeters > 500000000) {
      throw ArgumentError('مساحة أو شكل الحقل غير منطقي؛ راجع حدود المضلع.');
    }
  }

  static String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
