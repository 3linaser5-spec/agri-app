import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/farm_workspace_models.dart';
import '../../models/satellite_monitoring_model.dart';
import '../../services/farm_task_service.dart';
import '../../services/satellite_monitoring_service.dart';
import '../../services/satellite_scouting_planner.dart';

class SatelliteScoutingRouteScreen extends StatefulWidget {
  final HlsField field;
  final SatelliteScoutingRoute route;
  final bool routeAlreadySaved;

  const SatelliteScoutingRouteScreen({
    super.key,
    required this.field,
    required this.route,
    this.routeAlreadySaved = false,
  });

  @override
  State<SatelliteScoutingRouteScreen> createState() =>
      _SatelliteScoutingRouteScreenState();
}

class _SatelliteScoutingRouteScreenState
    extends State<SatelliteScoutingRouteScreen> {
  static const _green = Color(0xFF047857);
  bool _busy = false;
  bool _routeSaved = false;
  bool _taskCreated = false;
  bool _useSatelliteImagery = true;
  final Map<String, SatelliteScoutingInspection> _inspections = {};
  final Set<String> _savingSamples = {};
  final Map<String, Future<String>> _photoUrlFutures = {};
  StreamSubscription<List<HlsFieldNote>>? _notesSubscription;
  Future<void>? _routeSaveFuture;

  @override
  void initState() {
    super.initState();
    _routeSaved = widget.routeAlreadySaved;
    _notesSubscription = SatelliteMonitoringService.watchNotes(widget.field.id)
        .listen(_applyInspectionNotes);
  }

  @override
  void dispose() {
    _notesSubscription?.cancel();
    super.dispose();
  }

  void _applyInspectionNotes(List<HlsFieldNote> notes) {
    final latest = <String, SatelliteScoutingInspection>{};
    for (final note in notes) {
      if (note.category != SatelliteScoutingRoute.inspectionCategory) continue;
      try {
        final decoded = jsonDecode(note.text);
        if (decoded is! Map) continue;
        final inspection = SatelliteScoutingInspection.fromMap(
          Map<String, dynamic>.from(decoded),
        );
        if (inspection.routeKey != _routeKey ||
            !widget.route.checkpoints
                .any((checkpoint) => checkpoint.sampleId == inspection.sampleId)) {
          continue;
        }
        final previous = latest[inspection.sampleId];
        if (previous == null || inspection.recordedAt.isAfter(previous.recordedAt)) {
          latest[inspection.sampleId] = inspection;
        }
      } catch (_) {
        // Ignore notes written by old or incompatible clients.
      }
    }
    if (!mounted) return;
    setState(() {
      _inspections
        ..clear()
        ..addAll(latest);
    });
  }

  Future<void> _ensureRouteSaved() async {
    if (_routeSaved) return;
    final pending = _routeSaveFuture;
    if (pending != null) {
      await pending;
      return;
    }
    final save = SatelliteMonitoringService.addNote(
      fieldId: widget.field.id,
      text: jsonEncode(widget.route.toMap()),
      category: SatelliteScoutingRoute.noteCategory,
    );
    _routeSaveFuture = save;
    try {
      await save;
      _routeSaved = true;
    } finally {
      _routeSaveFuture = null;
    }
  }

  Future<void> _recordCheckpoint(int index) async {
    final checkpoint = widget.route.checkpoints[index];
    final existing = _inspections[checkpoint.sampleId];
    final draft = await showModalBottomSheet<_InspectionDraft>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _InspectionEditorSheet(initial: existing),
    );
    if (!mounted || draft == null) return;
    setState(() => _savingSamples.add(checkpoint.sampleId));
    String? uploadedPath;
    try {
      await _ensureRouteSaved();
      if (draft.photo != null) {
        uploadedPath = await SatelliteMonitoringService.uploadScoutingPhoto(
          fieldId: widget.field.id,
          routeId: _routeId,
          sampleId: checkpoint.sampleId,
          image: draft.photo!,
        );
      }
      final inspection = SatelliteScoutingInspection(
        routeKey: _routeKey,
        sampleId: checkpoint.sampleId,
        outcome: draft.outcome,
        note: draft.note,
        photoStoragePath: uploadedPath ?? existing?.photoStoragePath,
        recordedAt: DateTime.now(),
      );
      final data = inspection.toMap(
        latitude: checkpoint.latitude,
        longitude: checkpoint.longitude,
        ndvi: checkpoint.ndvi,
      );
      final text = jsonEncode(data);
      if (text.length > 1900) {
        throw ArgumentError('الملاحظة طويلة جدًا؛ اختصرها وحاول مرة أخرى.');
      }
      await SatelliteMonitoringService.addNote(
        fieldId: widget.field.id,
        text: text,
        category: SatelliteScoutingRoute.inspectionCategory,
      );
      if (!mounted) return;
      setState(() => _inspections[checkpoint.sampleId] = inspection);
      _message('تم حفظ نتيجة النقطة ${index + 1}.');
    } catch (error) {
      if (uploadedPath != null) {
        try {
          await SatelliteMonitoringService.deleteScoutingPhoto(uploadedPath);
        } catch (_) {
          // Cleanup is best-effort if Firestore rejected the inspection note.
        }
      }
      _message('تعذر حفظ المعاينة: ${error.toString().replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _savingSamples.remove(checkpoint.sampleId));
    }
  }

  Future<void> _saveAndCreateTask() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _ensureRouteSaved();

      final key = _routeKey;
      final existingTasks = await FarmTaskService.loadTasks();
      final existing = existingTasks.where((task) => task.notes.contains(key));
      if (existing.isNotEmpty) {
        _taskCreated = true;
        _message('الجولة محفوظة ومهمتها موجودة بالفعل في مهام المزرعة.');
        return;
      }

      final due = DateTime.now().add(const Duration(days: 1));
      final dueMorning = DateTime(due.year, due.month, due.day, 8);
      final coordinates = widget.route.checkpoints.asMap().entries.map((entry) {
        final point = entry.value;
        return '${entry.key + 1}) ${point.latitude.toStringAsFixed(6)}, '
            '${point.longitude.toStringAsFixed(6)} — NDVI ${point.ndvi.toStringAsFixed(2)}';
      }).join('\n');
      final notes = [
        'تحقق ميدانيًا من نقاط المؤشر الأقل نسبيًا داخل الحقل. هذه إشارة للمراجعة وليست تشخيصًا لمرض.',
        'الحقل: ${widget.field.name} · المحصول: ${widget.field.crop}',
        'تاريخ المشهد: ${DateFormat('yyyy/MM/dd').format(widget.route.observationDate)}',
        'NDVI الوسيط: ${widget.route.fieldMedian.toStringAsFixed(2)} · الحد الاسترشادي: ${widget.route.threshold.toStringAsFixed(2)}',
        'مفتاح الجولة: $key',
        'نقاط الجولة بالترتيب:\n$coordinates',
      ].join('\n');
      final task = await FarmTaskService.addTask(FarmTask(
        id: '',
        ownerId: '',
        title: 'جولة تفقد فضائي — ${widget.field.name}',
        notes: notes,
        dueAt: dueMorning,
        kind: TaskKind.general,
        reminderEnabled: true,
      ));
      if (task == null) throw StateError('سجّل الدخول لإنشاء مهمة الجولة.');
      _taskCreated = true;
      _message('تم حفظ الجولة وإضافتها إلى مهام المزرعة مع تذكير.');
    } catch (error) {
      _message('تعذر حفظ الجولة أو إنشاء مهمتها: ${error.toString().replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _routeKey =>
      'sat-scout:${widget.field.id}:${widget.route.observationDate.toUtc().toIso8601String()}';

  String get _routeId =>
      widget.route.observationDate.toUtc().millisecondsSinceEpoch.toString();

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final polygon = widget.field.polygon
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList(growable: false);
    final checkpoints = widget.route.checkpoints
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList(growable: false);
    final center = checkpoints.isEmpty
        ? const LatLng(26.8206, 30.8025)
        : LatLng(
            checkpoints.map((point) => point.latitude).reduce((a, b) => a + b) /
                checkpoints.length,
            checkpoints.map((point) => point.longitude).reduce((a, b) => a + b) /
                checkpoints.length,
          );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('جولة التفقد الميداني'),
          backgroundColor: _green,
          foregroundColor: Colors.white,
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              elevation: 0,
              color: const Color(0xFFEAF6F0),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.field.name,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                    const SizedBox(height: 4),
                    Text('${widget.field.crop} · مشهد ${DateFormat('yyyy/MM/dd').format(widget.route.observationDate)}'),
                    const SizedBox(height: 8),
                    Text(
                      '${widget.route.checkpoints.length} نقاط مقترحة · وسيط NDVI للحقل ${widget.route.fieldMedian.toStringAsFixed(2)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 330,
                child: Stack(
                  children: [
                    FlutterMap(
                      options: MapOptions(initialCenter: center, initialZoom: 16),
                      children: [
                        TileLayer(
                          urlTemplate: _useSatelliteImagery
                              ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                              : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.nabati.agri',
                          maxNativeZoom: _useSatelliteImagery ? 23 : 19,
                        ),
                        if (polygon.length >= 3)
                          PolygonLayer(
                            polygons: [
                              Polygon(
                                points: polygon,
                                color: _green.withValues(alpha: .10),
                                borderColor: _green,
                                borderStrokeWidth: 3,
                              ),
                            ],
                          ),
                        if (checkpoints.length > 1)
                          PolylineLayer(
                            polylines: [
                              Polyline(
                                points: checkpoints,
                                color: Colors.deepOrange,
                                strokeWidth: 4,
                              ),
                            ],
                          ),
                        MarkerLayer(
                          markers: [
                            for (var index = 0;
                                index < widget.route.checkpoints.length;
                                index++)
                              Marker(
                                point: checkpoints[index],
                                width: 46,
                                height: 46,
                                child: Tooltip(
                                  message: 'النقطة ${index + 1} · NDVI ${widget.route.checkpoints[index].ndvi.toStringAsFixed(2)}',
                                  child: CircleAvatar(
                                    backgroundColor: Colors.deepOrange,
                                    foregroundColor: Colors.white,
                                    radius: 21,
                                    child: Text('${index + 1}',
                                        style: const TextStyle(fontWeight: FontWeight.bold)),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        RichAttributionWidget(
                          attributions: [
                            TextSourceAttribution(
                              _useSatelliteImagery
                                  ? 'Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community'
                                  : 'OpenStreetMap contributors',
                              onTap: () => launchUrl(
                                Uri.parse(_useSatelliteImagery
                                    ? 'https://goto.arcgisonline.com/maps/World_Imagery'
                                    : 'https://www.openstreetmap.org/copyright'),
                                mode: LaunchMode.externalApplication,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Material(
                        color: Colors.white.withValues(alpha: .94),
                        borderRadius: BorderRadius.circular(10),
                        child: IconButton(
                          tooltip: _useSatelliteImagery
                              ? 'التبديل إلى خريطة الشوارع'
                              : 'التبديل إلى الصور الفضائية',
                          onPressed: () => setState(
                            () => _useSatelliteImagery = !_useSatelliteImagery,
                          ),
                          icon: Icon(
                            _useSatelliteImagery
                                ? Icons.map_outlined
                                : Icons.satellite_alt,
                            color: _green,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Card(
              elevation: 0,
              color: Color(0xFFFFF7E6),
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'النقاط تعني أن قراءة NDVI أقل من وسيط هذا الحقل بفارق استرشادي 0.10 أو أكثر. هي مواقع للمعاينة فقط، ولا تثبت وجود مرض أو سبب محدد. راجع النبات والري والتربة ميدانيًا قبل أي إجراء.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
            const SizedBox(height: 8),
            for (var index = 0; index < widget.route.checkpoints.length; index++)
              _checkpointCard(index),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy || _taskCreated ? null : _saveAndCreateTask,
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(_taskCreated ? Icons.check_circle_outline : Icons.task_alt),
              label: Text(_taskCreated
                  ? 'تم إنشاء مهمة الجولة'
                  : _routeSaved
                      ? 'إنشاء مهمة وتذكير'
                      : 'حفظ الجولة وإنشاء مهمة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkpointCard(int index) {
    final point = widget.route.checkpoints[index];
    final inspection = _inspections[point.sampleId];
    final isSaving = _savingSamples.contains(point.sampleId);
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: inspection == null ? _green : Colors.teal,
                foregroundColor: Colors.white,
                child: Text('${index + 1}'),
              ),
              title: Text(
                'نقطة ${index + 1} · NDVI ${point.ndvi.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',
              ),
            ),
            if (inspection != null) ...[
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${inspection.outcome.label} · ${DateFormat('yyyy/MM/dd HH:mm').format(inspection.recordedAt)}',
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
              if (inspection.note.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(inspection.note,
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
              if (inspection.photoStoragePath?.isNotEmpty == true) ...[
                const SizedBox(height: 8),
                _inspectionPhoto(inspection.photoStoragePath!),
              ],
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: isSaving ? null : () => _recordCheckpoint(index),
                icon: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(inspection == null
                        ? Icons.camera_alt_outlined
                        : Icons.edit_note_outlined),
                label: Text(isSaving
                    ? 'جارٍ حفظ المعاينة...'
                    : inspection == null
                        ? 'سجّل نتيجة المعاينة وصوّر النقطة'
                        : 'تحديث نتيجة المعاينة'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inspectionPhoto(String storagePath) => FutureBuilder<String>(
        future: _photoUrlFutures.putIfAbsent(
          storagePath,
          () => SatelliteMonitoringService.scoutingPhotoDownloadUrl(storagePath),
        ),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Text('تعذر تحميل صورة المعاينة.');
          }
          if (!snapshot.hasData) {
            return const SizedBox(
              height: 90,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            );
          }
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              snapshot.data!,
              height: 150,
              width: 200,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  const Text('تعذر عرض صورة المعاينة.'),
            ),
          );
        },
      );
}

class _InspectionDraft {
  final SatelliteScoutingOutcome outcome;
  final String note;
  final File? photo;

  const _InspectionDraft({
    required this.outcome,
    required this.note,
    this.photo,
  });
}

class _InspectionEditorSheet extends StatefulWidget {
  final SatelliteScoutingInspection? initial;

  const _InspectionEditorSheet({this.initial});

  @override
  State<_InspectionEditorSheet> createState() => _InspectionEditorSheetState();
}

class _InspectionEditorSheetState extends State<_InspectionEditorSheet> {
  final _picker = ImagePicker();
  late final TextEditingController _noteController;
  late SatelliteScoutingOutcome _outcome;
  File? _photo;
  bool _pickingPhoto = false;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.initial?.note ?? '');
    _outcome = widget.initial?.outcome ?? SatelliteScoutingOutcome.needsFollowUp;
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    setState(() => _pickingPhoto = true);
    try {
      final image = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 80,
      );
      if (image != null && mounted) setState(() => _photo = File(image.path));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح الصورة؛ تحقق من أذونات الكاميرا أو المعرض.')),
      );
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('نتيجة المعاينة الميدانية',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              const SizedBox(height: 12),
              RadioGroup<SatelliteScoutingOutcome>(
                groupValue: _outcome,
                onChanged: (value) {
                  if (value != null) setState(() => _outcome = value);
                },
                child: Column(
                  children: [
                    for (final outcome in SatelliteScoutingOutcome.values)
                      RadioListTile<SatelliteScoutingOutcome>(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(outcome.label),
                        value: outcome,
                      ),
                  ],
                ),
              ),
              TextField(
                controller: _noteController,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'ملاحظة (اختياري)',
                  hintText: 'صف ما لاحظته في النبات أو التربة أو الري',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickingPhoto ? null : () => _pickPhoto(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('التقاط صورة'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickingPhoto ? null : () => _pickPhoto(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('اختيار صورة'),
                    ),
                  ),
                ],
              ),
              if (_photo != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(_photo!, height: 150, fit: BoxFit.cover),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickingPhoto
                      ? null
                      : () => Navigator.pop(
                            context,
                            _InspectionDraft(
                              outcome: _outcome,
                              note: _noteController.text.trim(),
                              photo: _photo,
                            ),
                          ),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('حفظ المعاينة'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
