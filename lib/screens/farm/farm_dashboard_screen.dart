import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/farm_activity_model.dart';
import '../../models/farm_member_model.dart';
import '../../models/farm_model.dart';
import '../../services/farm_service.dart';
import '../../services/farm_subscription_service.dart';
import 'add_activity_screen.dart';
import 'team_management_screen.dart';

/// لوحة إدارة المزرعة: ملخص المزرعة، الفريق بأدواره، وسجل العمليات الفنية.
///
/// الشاشة دي بوابة ميزة «إدارة المزارع» المدفوعة: لو الحساب مش مشترك بتظهر
/// بطاقة الاشتراك، ولو مشترك بيعرض مزارعه أو ينشئ/ينضم لمزرعة.
class FarmDashboardScreen extends StatefulWidget {
  const FarmDashboardScreen({super.key, this.initialFarmId});

  /// اختياري: فتح مزرعة محددة مباشرة.
  final String? initialFarmId;

  @override
  State<FarmDashboardScreen> createState() => _FarmDashboardScreenState();
}

class _FarmDashboardScreenState extends State<FarmDashboardScreen> {
  static const Color _green = Color(0xFF047857);

  bool _loading = true;
  bool _subscribed = false;
  List<Farm> _farms = const [];
  String? _selectedFarmId;
  FarmActivityFilter _filter = const FarmActivityFilter();
  int _pendingUploads = 0;
  StreamSubscription<Farm?>? _farmSub;
  StreamSubscription<FarmSubscriptionRequest?>? _requestSub;
  FarmSubscriptionRequest? _myRequest;
  bool _requestingSubscription = false;
  Farm? _farm;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedFarmId = widget.initialFarmId;
    _bootstrap();
    _requestSub = FarmSubscriptionService.watchMyRequest().listen((request) {
      if (!mounted) return;
      setState(() => _myRequest = request);
      // لو الأدمن فعّل الاشتراك والسكرينة مفتوحة، الميزة تفتح على طول.
      if (request != null && request.isActive && !_subscribed) _bootstrap();
    });
  }

  @override
  void dispose() {
    _farmSub?.cancel();
    _requestSub?.cancel();
    super.dispose();
  }

  Future<void> _requestSubscription() async {
    setState(() => _requestingSubscription = true);
    try {
      await FarmSubscriptionService.requestSubscription();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم إرسال طلب الاشتراك. هنبلغك أول ما يتم تفعيله.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error
                .toString()
                .replaceFirst('Bad state: ', '')
                .replaceFirst('StateError: ', ''),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _requestingSubscription = false);
    }
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subscribed = await FarmService.hasActiveSubscription();
      final farms = subscribed ? await FarmService.loadMyFarms() : <Farm>[];
      final pending = await FarmService.pendingUploadsCount();
      if (!mounted) return;
      setState(() {
        _subscribed = subscribed;
        _farms = farms;
        _pendingUploads = pending;
        _selectedFarmId = farms.any((farm) => farm.farmId == _selectedFarmId)
            ? _selectedFarmId
            : (farms.isEmpty ? null : farms.first.farmId);
        _loading = false;
      });
      final selected = _selectedFarmId;
      if (selected != null) _listenFarm(selected);
      if (subscribed) {
        // محاولة رفع أي صور مؤجلة من جلسة سابقة.
        unawaited(FarmService.flushPendingUploads().then((_) async {
          final count = await FarmService.pendingUploadsCount();
          if (mounted) setState(() => _pendingUploads = count);
        }));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل بيانات المزرعة. تحقق من الاتصال وحاول تاني.';
      });
    }
  }

  void _listenFarm(String farmId) {
    _farmSub?.cancel();
    _farmSub = FarmService.watchFarm(farmId).listen((farm) {
      if (!mounted) return;
      setState(() => _farm = farm);
    });
  }

  void _selectFarm(String farmId) {
    setState(() => _selectedFarmId = farmId);
    _listenFarm(farmId);
  }

  Future<void> _openAddActivity(Farm farm, FarmMember member) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AddActivityScreen(farm: farm, member: member),
      ),
    );
    if (saved == true) {
      final pending = await FarmService.pendingUploadsCount();
      if (mounted) setState(() => _pendingUploads = pending);
    }
  }

  Future<void> _openTeam(Farm farm, FarmMember member) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TeamManagementScreen(farm: farm, myRole: member.role),
      ),
    );
    _bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة المزارع', style: TextStyle(color: Colors.white)),
        backgroundColor: _green,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: _bootstrap,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _bootstrap,
              child: _buildBody(),
            ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return _MessageState(
        icon: Icons.wifi_off,
        title: 'مفيش تحميل',
        body: _error!,
        actionLabel: 'إعادة المحاولة',
        onAction: _bootstrap,
      );
    }
    if (!_subscribed) return _buildPaywall();
    if (_farms.isEmpty) return _buildSetup();
    final farm = _farm ?? _farms.firstWhere(
      (item) => item.farmId == _selectedFarmId,
      orElse: () => _farms.first,
    );
    return _buildFarmBody(farm);
  }

  Widget _buildPaywall() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 30),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _green.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _green.withValues(alpha: 0.25)),
          ),
          child: Column(
            children: [
              const Icon(Icons.workspace_premium, size: 54, color: _green),
              const SizedBox(height: 14),
              const Text(
                'إدارة المزارع للمشتركين',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: _green),
              ),
              const SizedBox(height: 10),
              const Text(
                'الميزة دي بتخليك تدير مزرعتك وفريقك: المالك والمهندس والعامل، '
                'سجل عمليات بالصور، وإشعار فوري لكل عملية فنية.',
                textAlign: TextAlign.center,
                style: TextStyle(height: 1.6),
              ),
              const SizedBox(height: 16),
              const Text(
                'لو حسابك مش مفعّل، كلّم فريق نباتي لتفعيل باقة «إدارة المزارع» '
                'لحسابك، وبعدها الميزة هتفتح على طول.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.6),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _FeatureRow(icon: Icons.groups, text: 'فريق بأدوار اختيارية: مدير، مهندس، عامل'),
        _FeatureRow(icon: Icons.photo_camera, text: 'تسجيل العمليات بالصور من المزرعة'),
        _FeatureRow(icon: Icons.notifications_active, text: 'إشعار فوري للمالك والمدير'),
        _FeatureRow(icon: Icons.cloud_off, text: 'يعمل بدون إنترنت ويزامن لوحده'),
        const SizedBox(height: 22),
        _paywallStatus(),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _requestingSubscription ? null : _requestSubscription,
          icon: _requestingSubscription
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.send),
          label: Text(
            _myRequest != null && !_myRequest!.isPending
                ? 'إرسال طلب اشتراك جديد'
                : 'اطلب تفعيل الاشتراك',
          ),
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            minimumSize: const Size.fromHeight(50),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _bootstrap,
          icon: const Icon(Icons.refresh),
          label: const Text('تحققت من الاشتراك بالفعل'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            foregroundColor: _green,
          ),
        ),
      ],
    );
  }

  Widget _paywallStatus() {
    final request = _myRequest;
    if (request == null) {
      return const Text(
        'ابعت طلب اشتراك من هنا، والأدمن هيحدد عدد الشهور ويفعّله لك.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.6),
      );
    }
    late final String message;
    late final Color color;
    if (request.isPending) {
      message = 'طلبك قيد المراجعة عند الإدارة. سيتم تفعيل الميزة تلقائيًا بعد '
          'الموافقة بدون ما تعيد فتح الشاشة.';
      color = const Color(0xFFB45309);
    } else if (request.isApproved && request.isExpired) {
      message = 'اشتراكك انتهى. اطلب تجديد وهيتفعّل بمجرد موافقة الإدارة.';
      color = const Color(0xFFB91C1C);
    } else if (request.isRejected) {
      message = 'طلبك السابق لم يتم اعتماده. ينفع تبعت طلب جديد.';
      color = const Color(0xFF6B7280);
    } else {
      message = 'الاشتراك مفعّل. حدّث الصفحة لو لسه الميزة مقفولة.';
      color = _green;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(
            request.isPending
                ? Icons.hourglass_top
                : request.isApproved
                    ? Icons.verified
                    : Icons.info_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, height: 1.6, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSetup() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('ابدأ مزرعتك الأولى',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text(
          'أنشئ مزرعة جديدة وشارك كود الدعوة مع فريقك، أو انضم لمزرعة صاحبها '
          'بعتهالك بالكود.',
          style: TextStyle(color: Colors.grey, height: 1.5),
        ),
        const SizedBox(height: 18),
        _CreateFarmCard(onCreated: _bootstrap),
        const SizedBox(height: 16),
        _JoinFarmCard(onJoined: _bootstrap),
      ],
    );
  }

  Widget _buildFarmBody(Farm farm) {
    return StreamBuilder<FarmMember?>(
      stream: FarmService.watchMyMembership(farm.farmId),
      builder: (context, membershipSnapshot) {
        final member = membershipSnapshot.data;
        if (membershipSnapshot.connectionState == ConnectionState.waiting &&
            member == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (member == null) {
          return _MessageState(
            icon: Icons.lock_outline,
            title: 'مش عضو في المزرعة',
            body: 'العضوية بتتأكد من السحابة. لو بتشوف الرسالة دي باستمرار، '
                'اطلب من المالك كود دعوة جديد.',
            actionLabel: 'تحديث',
            onAction: _bootstrap,
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            _FarmHeaderCard(
              farm: farm,
              farms: _farms,
              role: member.role,
              onFarmSelected: _selectFarm,
              onOpenTeam: () => _openTeam(farm, member),
            ),
            if (_pendingUploads > 0) ...[
              const SizedBox(height: 10),
              _OfflineBanner(pending: _pendingUploads),
            ],
            const SizedBox(height: 14),
            _TeamStrip(farmId: farm.farmId),
            const SizedBox(height: 18),
            Row(
              children: [
                const Expanded(
                  child: Text('سجل العمليات الفنية',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ),
                TextButton.icon(
                  onPressed: () => _openAddActivity(farm, member),
                  icon: const Icon(Icons.add_a_photo, size: 18),
                  label: const Text('تسجيل عملية'),
                ),
              ],
            ),
            _FilterBar(
              filter: _filter,
              onChanged: (filter) => setState(() => _filter = filter),
            ),
            const SizedBox(height: 8),
            _ActivityFeed(
              farm: farm,
              member: member,
              filter: _filter,
            ),
          ],
        );
      },
    );
  }
}

class _FarmHeaderCard extends StatelessWidget {
  const _FarmHeaderCard({
    required this.farm,
    required this.farms,
    required this.role,
    required this.onFarmSelected,
    required this.onOpenTeam,
  });

  final Farm farm;
  final List<Farm> farms;
  final FarmMemberRole role;
  final ValueChanged<String> onFarmSelected;
  final VoidCallback onOpenTeam;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF047857), Color(0xFF065F46)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.agriculture, color: Colors.white, size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(farm.name,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                    if (farm.location.isNotEmpty)
                      Text(farm.location,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
              if (farms.length > 1)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.swap_horiz, color: Colors.white),
                  onSelected: onFarmSelected,
                  itemBuilder: (_) => farms
                      .map((item) => PopupMenuItem(
                            value: item.farmId,
                            child: Text(item.name),
                          ))
                      .toList(growable: false),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _Pill(
                icon: Icons.badge,
                label: role.label,
                color: Colors.white,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Pill(
                  icon: Icons.key,
                  label: 'كود الدعوة: ${farm.inviteCode}',
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onOpenTeam,
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.16),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('الفريق', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: TextStyle(color: color, fontSize: 11),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _TeamStrip extends StatelessWidget {
  const _TeamStrip({required this.farmId});

  final String farmId;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<FarmMember>>(
      stream: FarmService.watchMembers(farmId),
      builder: (context, snapshot) {
        final members = snapshot.data ?? const <FarmMember>[];
        if (snapshot.connectionState == ConnectionState.waiting &&
            members.isEmpty) {
          return const SizedBox(
            height: 70,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (members.isEmpty) {
          return const Text('مفيش أعضاء غيرك لسه.',
              style: TextStyle(color: Colors.grey, fontSize: 12));
        }
        return SizedBox(
          height: 86,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: members.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final member = members[index];
              return SizedBox(
                width: 92,
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor:
                          _roleColor(member.role).withValues(alpha: 0.15),
                      child: Text(
                        member.userName.isEmpty
                            ? '؟'
                            : member.userName.characters.first,
                        style: TextStyle(
                            color: _roleColor(member.role),
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(member.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11)),
                    Text(member.role.label,
                        style: TextStyle(
                            fontSize: 10, color: _roleColor(member.role))),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

Color _roleColor(FarmMemberRole role) => switch (role) {
      FarmMemberRole.owner => const Color(0xFF047857),
      FarmMemberRole.manager => const Color(0xFF0E7490),
      FarmMemberRole.engineer => const Color(0xFF7C3AED),
      FarmMemberRole.worker => const Color(0xFFB45309),
    };

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.filter, required this.onChanged});

  final FarmActivityFilter filter;
  final ValueChanged<FarmActivityFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilterChip(
              label: const Text('الكل', style: TextStyle(fontSize: 12)),
              selected: filter.type == null,
              onSelected: (_) => onChanged(filter.copyWith(clearType: true)),
            ),
            for (final type in FarmActivityType.values)
              FilterChip(
                label: Text('${type.emoji} ${type.label}',
                    style: const TextStyle(fontSize: 12)),
                selected: filter.type == type,
                onSelected: (selected) => onChanged(
                  selected
                      ? filter.copyWith(type: type)
                      : filter.copyWith(clearType: true),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('الكل', style: TextStyle(fontSize: 11)),
              selected: filter.status == null,
              onSelected: (_) => onChanged(filter.copyWith(clearStatus: true)),
            ),
            for (final status in FarmActivityStatus.values)
              ChoiceChip(
                label: Text(status.label, style: const TextStyle(fontSize: 11)),
                selected: filter.status == status,
                onSelected: (selected) => onChanged(
                  selected
                      ? filter.copyWith(status: status)
                      : filter.copyWith(clearStatus: true),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ActivityFeed extends StatelessWidget {
  const _ActivityFeed({
    required this.farm,
    required this.member,
    required this.filter,
  });

  final Farm farm;
  final FarmMember member;
  final FarmActivityFilter filter;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<FarmActivity>>(
      stream: FarmService.watchActivities(
        farm.farmId,
        filter: filter,
        viewerId: member.userId,
      ),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return _MessageState(
            icon: Icons.cloud_off,
            title: 'السجل مش متاح دلوقتي',
            body: 'اتأكد من الاتصال أو جرّب تحديث الشاشة.',
            actionLabel: null,
            onAction: null,
          );
        }
        final activities = snapshot.data ?? const <FarmActivity>[];
        if (activities.isEmpty) {
          return _MessageState(
            icon: Icons.assignment_outlined,
            title: 'مفيش عمليات مسجلة',
            body: filter.isEmpty
                ? 'أول ما الفريق يسجل عملية (ري/تسميد/رش) هتظهر هنا فورًا.'
                : 'مفيش نتائج للفلتر المختار. جرّب فلتر تاني.',
            actionLabel: null,
            onAction: null,
          );
        }
        return Column(
          children: [
            for (final activity in activities)
              _ActivityCard(activity: activity, viewer: member),
          ],
        );
      },
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.activity, required this.viewer});

  final FarmActivity activity;
  final FarmMember viewer;

  @override
  Widget build(BuildContext context) {
    final canReview = viewer.role.canReviewActivities;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(activity.activityType.emoji,
                    style: const TextStyle(fontSize: 20)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${activity.activityType.label} — ${activity.sectorLabel}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${activity.creatorName} (${activity.creatorRole.label})',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                _StatusBadge(activity: activity),
              ],
            ),
            if (activity.displayText.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(activity.displayText,
                  style: const TextStyle(fontSize: 13, height: 1.4)),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.photo_library_outlined,
                    size: 14, color: Colors.grey),
                const SizedBox(width: 4),
                Text(activity.imagesLabel,
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                const Spacer(),
                Text(_timeAgo(activity.createdAt),
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ],
            ),
            if (activity.engineerNotes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF047857).withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('ملاحظة المهندس: ${activity.engineerNotes}',
                    style: const TextStyle(fontSize: 12)),
              ),
            ],
            if (canReview && !activity.isReviewed)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => _reviewActivity(context),
                  icon: const Icon(Icons.check_circle_outline, size: 16),
                  label: const Text('مراجعة',
                      style: TextStyle(fontSize: 12)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _reviewActivity(BuildContext context) async {
    final controller = TextEditingController();
    final notes = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('ملاحظات المراجعة الفنية'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'مثال: كمية الرش مناسبة، راجع الرطوبة بعد 3 أيام.',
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
            child: const Text('حفظ المراجعة'),
          ),
        ],
      ),
    );
    if (notes == null) return;
    await FarmService.reviewActivity(
      activity: activity,
      reviewer: viewer,
      notes: notes,
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.activity});

  final FarmActivity activity;

  @override
  Widget build(BuildContext context) {
    final reviewed = activity.isReviewed;
    final color = reviewed ? const Color(0xFF047857) : const Color(0xFFB45309);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(activity.status.label,
              style: TextStyle(fontSize: 10, color: color)),
        ),
        if (!activity.isSynced)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Icon(Icons.cloud_upload_outlined, size: 14),
          ),
      ],
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.pending});

  final int pending;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFB45309).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 16, color: Color(0xFFB45309)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$pending عملية صورها بانتظار الرفع — هتترفع لوحدها لما النت يرجع.',
              style: const TextStyle(fontSize: 11, color: Color(0xFFB45309)),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
      child: Column(
        children: [
          Icon(icon, size: 42, color: Colors.grey),
          const SizedBox(height: 10),
          Text(title,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.grey, height: 1.5)),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}

class _CreateFarmCard extends StatefulWidget {
  const _CreateFarmCard({required this.onCreated});

  final VoidCallback onCreated;

  @override
  State<_CreateFarmCard> createState() => _CreateFarmCardState();
}

class _CreateFarmCardState extends State<_CreateFarmCard> {
  final _name = TextEditingController();
  final _location = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await FarmService.createFarm(
      name: _name.text,
      location: _location.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.message);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم إنشاء مزرعة «${result.farm?.name}» — كود الدعوة: '
            '${result.farm?.inviteCode}'),
        backgroundColor: const Color(0xFF047857),
      ),
    );
    widget.onCreated();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('إنشاء مزرعة',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 10),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'اسم المزرعة',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _location,
              decoration: const InputDecoration(
                labelText: 'الموقع (اختياري)',
                hintText: 'مثال: النوبارية — قطعة 12',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _create,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add),
              label: const Text('إنشاء المزرعة'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF047857),
                minimumSize: const Size.fromHeight(46),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _JoinFarmCard extends StatefulWidget {
  const _JoinFarmCard({required this.onJoined});

  final VoidCallback onJoined;

  @override
  State<_JoinFarmCard> createState() => _JoinFarmCardState();
}

class _JoinFarmCardState extends State<_JoinFarmCard> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await FarmService.joinFarmByCode(_code.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.message);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('انضممت لمزرعة «${result.farm?.name}» كعامل. '
            'المالك يقدر يرقّيك لمهندس أو مدير.'),
        backgroundColor: const Color(0xFF047857),
      ),
    );
    widget.onJoined();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('الانضمام بكود دعوة',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 10),
            TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'كود الدعوة (6 حروف/أرقام)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _join,
              icon: const Icon(Icons.login),
              label: const Text('انضمام'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                foregroundColor: const Color(0xFF047857),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF047857)),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}

String _timeAgo(DateTime date) {
  final diff = DateTime.now().difference(date);
  if (diff.inMinutes < 1) return 'الآن';
  if (diff.inMinutes < 60) return 'قبل ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) return 'قبل ${diff.inHours} ساعة';
  if (diff.inDays < 30) return 'قبل ${diff.inDays} يوم';
  return '${date.year}/${date.month}/${date.day}';
}
