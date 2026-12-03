import 'dart:convert';

import 'package:flutter_map/flutter_map.dart';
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

  @override
  void initState() {
    super.initState();
    _routeSaved = widget.routeAlreadySaved;
  }

  Future<void> _saveAndCreateTask() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!_routeSaved) {
        await SatelliteMonitoringService.addNote(
          fieldId: widget.field.id,
          text: jsonEncode(widget.route.toMap()),
          category: SatelliteScoutingRoute.noteCategory,
        );
        _routeSaved = true;
      }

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
              Card(
                elevation: 0,
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                    child: Text('${index + 1}'),
                  ),
                  title: Text('نقطة ${index + 1} · NDVI ${widget.route.checkpoints[index].ndvi.toStringAsFixed(2)}'),
                  subtitle: Text(
                    '${widget.route.checkpoints[index].latitude.toStringAsFixed(6)}, ${widget.route.checkpoints[index].longitude.toStringAsFixed(6)}',
                  ),
                ),
              ),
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
}
