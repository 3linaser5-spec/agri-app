import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/farm_activity_model.dart';
import '../../models/farm_member_model.dart';
import '../../models/farm_model.dart';
import '../../services/farm_service.dart';

/// تسجيل عملية فنية جديدة.
///
/// الشاشة بتتغيّر حسب الدور:
/// - العامل: أزرار كبيرة عالية التباين + كاميرا سريعة، وأقل كتابة ممكنة.
/// - المهندس/المدير/المالك: حقول تفصيلية (النوع، القطاع، الوصف، الصور).
class AddActivityScreen extends StatefulWidget {
  const AddActivityScreen({
    super.key,
    required this.farm,
    required this.member,
  });

  final Farm farm;
  final FarmMember member;

  @override
  State<AddActivityScreen> createState() => _AddActivityScreenState();
}

class _AddActivityScreenState extends State<AddActivityScreen> {
  static const Color _green = Color(0xFF047857);
  static const Color _earth = Color(0xFF8B5E34);

  final _description = TextEditingController();
  final _sector = TextEditingController();
  final _picker = ImagePicker();

  FarmActivityType? _type;
  final List<File> _images = [];
  bool _saving = false;
  String? _error;

  bool get _isWorker => widget.member.role.isWorker;

  @override
  void initState() {
    super.initState();
    _sector.text = widget.member.assignedSector;
  }

  @override
  void dispose() {
    _description.dispose();
    _sector.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    final remaining = FarmActivity.maxImages - _images.length;
    if (remaining <= 0) return;
    try {
      final picked = await _picker.pickMultiImage(limit: remaining);
      if (picked.isEmpty) return;
      setState(() {
        for (final file in picked) {
          if (_images.length >= FarmActivity.maxImages) break;
          _images.add(File(file.path));
        }
      });
    } catch (error) {
      setState(() => _error = 'تعذر فتح الصور. جرّب الكاميرا.');
    }
  }

  Future<void> _pickFromCamera() async {
    if (_images.length >= FarmActivity.maxImages) return;
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1080,
        imageQuality: 85,
      );
      if (photo == null) return;
      setState(() => _images.add(File(photo.path)));
    } catch (error) {
      setState(() => _error = 'تعذر فتح الكاميرا. تأكد من إذن الكاميرا.');
    }
  }

  Future<void> _submit() async {
    final type = _type;
    if (type == null) {
      setState(() => _error = 'اختر نوع العملية الأول.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await FarmService.submitActivity(
        farm: widget.farm,
        member: widget.member,
        type: type,
        description: _description.text,
        sectorName: _sector.text,
        images: List<File>.from(_images),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: Icon(
            result.queued ? Icons.cloud_off : Icons.check_circle,
            color: result.queued ? const Color(0xFFB45309) : _green,
            size: 40,
          ),
          title: Text(result.queued ? 'اتسجلت محليًا' : 'تم التسجيل'),
          content: Text(result.message,
              style: const TextStyle(height: 1.5, fontSize: 13)),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('تم'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'تعذر تسجيل العملية. حاول تاني.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isWorker ? 'تسجيل عملية سريعة' : 'تقرير فني جديد',
            style: const TextStyle(color: Colors.white)),
        backgroundColor: _isWorker ? _earth : _green,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
        children: [
          if (!_isWorker) ...[
            const Text('نوع العملية',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
          ],
          _buildTypeGrid(),
          if (!_isWorker) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _sector,
              decoration: const InputDecoration(
                labelText: 'القطاع / المساحة',
                hintText: 'مثال: القطاع الشمالي — 5 فدان',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            _isWorker ? 'اكتب ملاحظة قصيرة (اختياري)' : 'وصف تفصيلي',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _description,
            minLines: _isWorker ? 2 : 4,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            style: TextStyle(fontSize: _isWorker ? 16 : 14),
            decoration: InputDecoration(
              hintText: _isWorker
                  ? 'مثال: ريّيت 3 ساعات، الأرض كانت ناشفة'
                  : 'اكتب: المعدل، الكمية، الملاحظات الفنية، وأي أعراض ظاهرة',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'الصور (${_images.length}/${FarmActivity.maxImages})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              const Text(
                'بتتضغط تلقائيًا قبل الرفع',
                style: TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildPhotoButtons(),
          if (_images.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _images.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) => Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        _images[index],
                        width: 84,
                        height: 84,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: InkWell(
                        onTap: () => setState(() => _images.removeAt(index)),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(3),
                          child: const Icon(Icons.close,
                              size: 14, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style: const TextStyle(color: Colors.red, fontSize: 13)),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _saving ? null : _submit,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send),
            label: Text(_saving ? 'جاري الحفظ...' : 'حفظ وإرسال للمالك',
                style: const TextStyle(fontSize: 16)),
            style: FilledButton.styleFrom(
              backgroundColor: _isWorker ? _earth : _green,
              minimumSize: Size.fromHeight(_isWorker ? 60 : 52),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _isWorker
                ? 'لو مفيش نت، العملية والصور بتتحفظ على الموبايل وترتفع لوحدها.'
                : 'الصور بتتضغط (أقصى عرض 1080 بكسل وجودة 75%) لتقليل الاستهلاك.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeGrid() {
    final types = _isWorker ? FarmActivityType.quickActions : FarmActivityType.values;
    final columns = _isWorker ? 2 : 3;
    return GridView.count(
      crossAxisCount: columns,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: _isWorker ? 2.1 : 1.5,
      children: [
        for (final type in types)
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _type = type),
            child: Container(
              decoration: BoxDecoration(
                color: _type == type
                    ? (_isWorker ? _earth : _green)
                    : (_isWorker ? _earth : _green).withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_isWorker ? _earth : _green)
                      .withValues(alpha: _type == type ? 1 : 0.25),
                  width: _type == type ? 2 : 1,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(type.emoji,
                      style: TextStyle(fontSize: _isWorker ? 26 : 20)),
                  const SizedBox(height: 4),
                  Text(
                    type.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: _isWorker ? 15 : 11,
                      fontWeight:
                          _isWorker ? FontWeight.bold : FontWeight.normal,
                      color: _type == type ? Colors.white : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPhotoButtons() {
    final height = _isWorker ? 64.0 : 48.0;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _pickFromCamera,
            icon: Icon(Icons.photo_camera, size: _isWorker ? 26 : 20),
            label: Text('كاميرا', style: TextStyle(fontSize: _isWorker ? 16 : 13)),
            style: OutlinedButton.styleFrom(
              minimumSize: Size.fromHeight(height),
              foregroundColor: _isWorker ? _earth : _green,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _pickFromGallery,
            icon: Icon(Icons.photo_library, size: _isWorker ? 26 : 20),
            label: Text('من الجهاز',
                style: TextStyle(fontSize: _isWorker ? 16 : 13)),
            style: OutlinedButton.styleFrom(
              minimumSize: Size.fromHeight(height),
              foregroundColor: _isWorker ? _earth : _green,
            ),
          ),
        ),
      ],
    );
  }
}
