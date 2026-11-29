import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/farm_member_model.dart';
import '../../models/farm_model.dart';
import '../../services/farm_service.dart';

/// إدارة فريق المزرعة:
/// - مشاركة كود الدعوة (نسخ + واتساب) وتجديده.
/// - تغيير أدوار الأعضاء وتوزيع القطاعات (المالك/المدير).
/// - إزالة عضو أو تركه للمزرعة.
class TeamManagementScreen extends StatefulWidget {
  const TeamManagementScreen({
    super.key,
    required this.farm,
    required this.myRole,
  });

  final Farm farm;
  final FarmMemberRole myRole;

  @override
  State<TeamManagementScreen> createState() => _TeamManagementScreenState();
}

class _TeamManagementScreenState extends State<TeamManagementScreen> {
  static const Color _green = Color(0xFF047857);

  Farm? _farm;
  String? _error;

  @override
  void initState() {
    super.initState();
    _farm = widget.farm;
  }

  Future<void> _copyCode(Farm farm) async {
    await Clipboard.setData(ClipboardData(text: farm.inviteCode));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ كود الدعوة'), duration: Duration(seconds: 2)),
    );
  }

  Future<void> _shareWhatsApp(Farm farm) async {
    final text = Uri.encodeComponent(farm.inviteMessage());
    final uri = Uri.parse('https://wa.me/?text=$text');
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) throw StateError('launch failed');
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'تعذر فتح واتساب. انسخ الكود وابعته يدويًا.');
    }
  }

  Future<void> _rotateCode() async {
    final farm = _farm;
    if (farm == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تجديد كود الدعوة؟'),
        content: const Text(
            'الكود القديم هيبقى غير صالح، وأي حد لسه ما انضمش هيحتاج الكود الجديد.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('تجديد'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    final result = await FarmService.rotateInviteCode(farm);
    if (!mounted) return;
    if (!result.ok) {
      setState(() => _error = result.message);
      return;
    }
    setState(() => _farm = result.farm);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('الكود الجديد: ${result.farm?.inviteCode}')),
    );
  }

  Future<void> _changeRole(FarmMember member, FarmMemberRole role) async {
    await FarmService.updateMemberRole(member, role);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تم تحديث دور ${member.userName} إلى ${role.label}')),
    );
  }

  Future<void> _editSector(FarmMember member) async {
    final controller = TextEditingController(text: member.assignedSector);
    final sector = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('قطاع ${member.userName}'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'مثال: القطاع الشمالي (سيبها فاضية = كل المزرعة)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (sector == null) return;
    await FarmService.updateMemberSector(member, sector);
  }

  Future<void> _removeMember(FarmMember member) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إزالة العضو؟'),
        content: Text('${member.userName} هيتشال من فريق المزرعة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إزالة'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await FarmService.removeMember(member);
  }

  @override
  Widget build(BuildContext context) {
    final farm = _farm;
    return Scaffold(
      appBar: AppBar(
        title: const Text('فريق المزرعة', style: TextStyle(color: Colors.white)),
        backgroundColor: _green,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: farm == null
          ? const Center(child: Text('المزرعة غير متاحة'))
          : StreamBuilder<List<FarmMember>>(
              stream: FarmService.watchMembers(farm.farmId),
              builder: (context, snapshot) {
                final members = snapshot.data ?? const <FarmMember>[];
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (widget.myRole.canManageTeam) ...[
                      _InviteCard(
                        farm: farm,
                        canRotate: widget.myRole.canDeleteFarm,
                        onCopy: () => _copyCode(farm),
                        onWhatsApp: () => _shareWhatsApp(farm),
                        onRotate: _rotateCode,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_error != null) ...[
                      Text(_error!,
                          style:
                              const TextStyle(color: Colors.red, fontSize: 12)),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        const Expanded(
                          child: Text('الأعضاء',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                        Text('${members.length} عضو',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        members.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (members.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('مفيش أعضاء لسه. شارك كود الدعوة.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey)),
                      )
                    else
                      for (final member in members)
                        _MemberTile(
                          member: member,
                          myRole: widget.myRole,
                          onChangeRole: (role) => _changeRole(member, role),
                          onEditSector: () => _editSector(member),
                          onRemove: () => _removeMember(member),
                        ),
                    const SizedBox(height: 20),
                    const _RoleLegend(),
                  ],
                );
              },
            ),
    );
  }
}

class _InviteCard extends StatelessWidget {
  const _InviteCard({
    required this.farm,
    required this.canRotate,
    required this.onCopy,
    required this.onWhatsApp,
    required this.onRotate,
  });

  final Farm farm;
  final bool canRotate;
  final VoidCallback onCopy;
  final VoidCallback onWhatsApp;
  final VoidCallback onRotate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF047857).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF047857).withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('كود دعوة المزرعة',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Center(
            child: SelectableText(
              farm.inviteCode,
              style: const TextStyle(
                fontSize: 30,
                letterSpacing: 6,
                fontWeight: FontWeight.bold,
                color: Color(0xFF047857),
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'أي حد عنده الكود بينضم كعامل، وبعدها تقدر تغيّر دوره.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('نسخ'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF047857)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onWhatsApp,
                  icon: const Icon(Icons.chat, size: 18),
                  label: const Text('واتساب'),
                  style:
                      FilledButton.styleFrom(backgroundColor: const Color(0xFF047857)),
                ),
              ),
              if (canRotate) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'تجديد الكود',
                  onPressed: onRotate,
                  icon: const Icon(Icons.autorenew),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.myRole,
    required this.onChangeRole,
    required this.onEditSector,
    required this.onRemove,
  });

  final FarmMember member;
  final FarmMemberRole myRole;
  final ValueChanged<FarmMemberRole> onChangeRole;
  final VoidCallback onEditSector;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final assignable = myRole.assignableRoles
        .where((role) => role.rank > myRole.rank || !role.isOwner)
        .toList();
    final canEditRole =
        myRole.canManageTeam && !member.isOwner && myRole != FarmMemberRole.manager;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: _roleColor(member.role).withValues(alpha: 0.15),
                  child: Text(
                    member.userName.isEmpty
                        ? '؟'
                        : member.userName.characters.first,
                    style: TextStyle(
                        color: _roleColor(member.role),
                        fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(member.userName,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(
                        '${member.role.label} • ${member.sectorLabel}',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                if (canEditRole)
                  PopupMenuButton<FarmMemberRole>(
                    tooltip: 'تغيير الدور',
                    onSelected: onChangeRole,
                    itemBuilder: (_) => [
                      for (final role in assignable)
                        PopupMenuItem(value: role, child: Text(role.label)),
                    ],
                  ),
                if (myRole.canAssignSectors && !member.isOwner)
                  IconButton(
                    tooltip: 'توزيع قطاع',
                    onPressed: onEditSector,
                    icon: const Icon(Icons.place_outlined, size: 20),
                  ),
                if (myRole.canManageTeam && !member.isOwner)
                  IconButton(
                    tooltip: 'إزالة',
                    onPressed: onRemove,
                    icon: const Icon(Icons.person_remove_outlined, size: 20),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleLegend extends StatelessWidget {
  const _RoleLegend();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('الأدوار اختيارية',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          for (final role in FarmMemberRole.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(Icons.circle, size: 8, color: _roleColor(role)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      switch (role) {
                        FarmMemberRole.owner =>
                          'المالك: ينشئ المزرعة، يدير الأدوار، يستلم كل الإشعارات.',
                        FarmMemberRole.manager =>
                          'المدير (اختياري): يتابع السجل، يوزّع قطاعات ومهام.',
                        FarmMemberRole.engineer =>
                          'المهندس (اختياري): تقارير فنية ومراجعة سجل العمال.',
                        FarmMemberRole.worker =>
                          'العامل (اختياري): واجهة مبسّطة بالصور لتسجيل العمل اليومي.',
                      },
                      style: const TextStyle(fontSize: 11, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Color _roleColor(FarmMemberRole role) => switch (role) {
      FarmMemberRole.owner => const Color(0xFF047857),
      FarmMemberRole.manager => const Color(0xFF0E7490),
      FarmMemberRole.engineer => const Color(0xFF7C3AED),
      FarmMemberRole.worker => const Color(0xFFB45309),
    };
