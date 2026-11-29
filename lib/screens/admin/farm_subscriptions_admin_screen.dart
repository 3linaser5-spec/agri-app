import 'package:material_ui/material_ui.dart';

import '../../services/calculator_service.dart';
import '../../services/farm_subscription_service.dart';

/// طلبات اشتراك باقة «إدارة المزارع».
///
/// الأدمن بيحدد **عدد الشهور فقط** عند الاعتماد؛ مفيش مساحة ولا عدد أعضاء.
/// العضو بعد الاعتماد بيفضل ظاهر في اللوحة بمدة اشتراكه والمتبقي، وينفع
/// يجدّد له قبل ما ينتهي.
class FarmSubscriptionsAdminScreen extends StatefulWidget {
  const FarmSubscriptionsAdminScreen({super.key});

  @override
  State<FarmSubscriptionsAdminScreen> createState() =>
      _FarmSubscriptionsAdminScreenState();
}

class _FarmSubscriptionsAdminScreenState
    extends State<FarmSubscriptionsAdminScreen> {
  static const Color _green = Color(0xFF047857);

  bool _checkingAdmin = true;
  bool _isAdmin = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _checkAdmin();
  }

  Future<void> _checkAdmin() async {
    final allowed = await CalculatorService.isCurrentUserAdmin();
    if (!mounted) return;
    setState(() {
      _isAdmin = allowed;
      _checkingAdmin = false;
    });
  }

  String _date(DateTime? value) {
    if (value == null) return 'غير محدد';
    return '${value.day.toString().padLeft(2, '0')}/'
        '${value.month.toString().padLeft(2, '0')}/${value.year}';
  }

  Future<void> _approve(FarmSubscriptionRequest request) async {
    final months = await _askMonths(request);
    if (months == null || !mounted) return;
    setState(() => _busy.add(request.uid));
    try {
      final expires = await FarmSubscriptionService.approveRequest(
        request,
        months: months,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم تفعيل الاشتراك $months شهر لـ ${request.name} '
            'حتى ${_date(expires)}.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر التفعيل: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(request.uid));
    }
  }

  Future<void> _reject(FarmSubscriptionRequest request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('رفض الطلب؟'),
          content: Text(
            'هيتم رفض طلب ${request.name}، وينفع يبعت طلب جديد بعدها.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('رفض'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy.add(request.uid));
    try {
      await FarmSubscriptionService.rejectRequest(request);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم رفض الطلب.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر الرفض: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(request.uid));
    }
  }

  /// نافذة تحديد المدة: شهور فقط.
  Future<int?> _askMonths(FarmSubscriptionRequest request) {
    final controller = TextEditingController(
      text: request.isActive ? '1' : '3',
    );
    return showDialog<int>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(
              request.isActive ? 'تجديد اشتراك ${request.name}' : 'اعتماد ${request.name}',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'حدد عدد شهور الاشتراك. مفيش حد للمساحة ولا لعدد الأعضاء.',
                  style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: List.generate(12, (index) => index + 1)
                      .map(
                        (value) => ChoiceChip(
                          label: Text('$value شهر'),
                          selected: controller.text == '$value',
                          onSelected: (_) {
                            controller.text = '$value';
                            setDialogState(() {});
                          },
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'عدد الشهور',
                    suffixText: 'شهر',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (request.isActive) ...[
                  const SizedBox(height: 10),
                  Text(
                    'المتبقي حاليًا: ${request.remainingMonths} شهر '
                    '(ينتهي ${_date(request.expiresAt)}). المدة الجديدة '
                    'بتتضاف على المتبقي.',
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final months = int.tryParse(controller.text.trim());
                  if (months == null ||
                      months < 1 ||
                      months > FarmSubscriptionService.maxMonths) {
                    return;
                  }
                  Navigator.pop(dialogContext, months);
                },
                child: Text(request.isActive ? 'تجديد' : 'تفعيل'),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(controller.dispose);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('طلبات اشتراك إدارة المزارع'),
          backgroundColor: _green,
          foregroundColor: Colors.white,
        ),
        body: _checkingAdmin
            ? const Center(child: CircularProgressIndicator())
            : !_isAdmin
                ? const Center(child: Text('هذه الصفحة متاحة للأدمن فقط.'))
                : StreamBuilder<List<FarmSubscriptionRequest>>(
                    stream: FarmSubscriptionService.watchAllRequests(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'تعذر تحميل الطلبات. تحقق من صلاحية الأدمن '
                              'وقواعد Firestore.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final items = snapshot.data!;
                      if (items.isEmpty) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.inbox_outlined,
                                    size: 56, color: Colors.grey),
                                SizedBox(height: 12),
                                Text('لا توجد طلبات اشتراك حتى الآن.'),
                              ],
                            ),
                          ),
                        );
                      }
                      final pending =
                          items.where((item) => item.isPending).length;
                      return ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: items.length + 1,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                pending == 0
                                    ? 'مفيش طلبات معلّقة. المشتركون المعتمدون '
                                        'ظاهرين تحت لمتابعة المدة والتجديد.'
                                    : '$pending طلب قيد المراجعة.',
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.grey),
                              ),
                            );
                          }
                          return _card(items[index - 1]);
                        },
                      );
                    },
                  ),
      ),
    );
  }

  Widget _card(FarmSubscriptionRequest request) {
    final busy = _busy.contains(request.uid);
    final (label, color) = switch (request.status) {
      'approved' => request.isExpired
          ? ('انتهى الاشتراك', const Color(0xFFB91C1C))
          : ('مشترك نشط', _green),
      'rejected' => ('مرفوض', const Color(0xFF6B7280)),
      _ => ('قيد المراجعة', const Color(0xFFB45309)),
    };

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: color.withValues(alpha: 0.12),
                  child: Icon(Icons.agriculture, color: color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    request.name,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                Chip(
                  label: Text(label),
                  labelStyle: TextStyle(color: color, fontSize: 12),
                  backgroundColor: color.withValues(alpha: 0.10),
                  side: BorderSide.none,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              request.phone.isEmpty
                  ? 'رقم الهاتف غير متاح في الحساب'
                  : 'الهاتف: ${request.phone}',
            ),
            SelectableText('UID: ${request.uid}'),
            const SizedBox(height: 3),
            Text('تاريخ الطلب: ${_date(request.requestedAt)}'),
            if (request.isApproved) ...[
              const SizedBox(height: 6),
              Text(
                request.isExpired
                    ? 'انتهى في ${_date(request.expiresAt)} — ينفع تجدده الآن.'
                    : 'المتبقي ${request.remainingMonths} شهر '
                        '(ينتهي ${_date(request.expiresAt)}) — المدة المعتمدة '
                        '${request.months} شهر.',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: request.isExpired ? const Color(0xFFB91C1C) : _green,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                if (request.isPending)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : () => _reject(request),
                      icon: const Icon(Icons.close),
                      label: const Text('رفض'),
                    ),
                  ),
                if (request.isPending) const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : () => _approve(request),
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            request.isApproved
                                ? Icons.autorenew
                                : request.isPending
                                    ? Icons.check
                                    : Icons.add_circle_outline,
                          ),
                    label: Text(
                      request.isApproved
                          ? 'تجديد الشهور'
                          : request.isPending
                              ? 'اعتماد'
                              : 'تفعيل يدوي',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
