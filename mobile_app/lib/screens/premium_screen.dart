import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/brand.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Plans and subscription management.
///
/// Payment happens on the payment provider's own page. Premium switches on
/// only after the provider confirms the payment to the StudentSphere server;
/// nothing this app reports can unlock it. That is why there is a "Check
/// again" step instead of an instant success screen.
class PremiumScreen extends ConsumerStatefulWidget {
  const PremiumScreen({super.key});

  @override
  ConsumerState<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends ConsumerState<PremiumScreen>
    with WidgetsBindingObserver {
  PlanCatalog? _catalog;
  SubscriptionStatus? _status;
  String? _error;
  String? _busyPlan;
  bool _waitingForPayment = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Coming back from the payment page: look again straight away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingForPayment) {
      _refresh();
    }
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    try {
      final results = await Future.wait([api.plans(), api.billingStatus()]);
      if (!mounted) return;
      setState(() {
        _catalog = results[0] as PlanCatalog;
        _status = results[1] as SubscriptionStatus;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _refresh() async {
    await _load();
    try {
      await ref.read(sessionProvider.notifier).refreshUser();
    } on ApiException {
      // The status above already tells the story; this just updates the badge.
    }
    if (!mounted) return;
    if (ref.read(userProvider).isPremium) {
      setState(() => _waitingForPayment = false);
      _toast('Premium is on. Thank you!');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _subscribe(Plan plan) async {
    setState(() => _busyPlan = plan.code);
    try {
      final url = await ref.read(apiProvider).startCheckout(plan.code);
      if (url.isEmpty) {
        _toast('The payment page could not be created. Try again later.');
        return;
      }
      final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (opened) {
        setState(() => _waitingForPayment = true);
      } else {
        _toast('Could not open the payment page.');
      }
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busyPlan = null);
    }
  }

  Future<void> _cancel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Stop renewing?'),
        content: const Text(
          'You keep Premium until the end of the period you already paid for. '
          'You will not be charged again.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep it')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Stop renewing'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(apiProvider).cancelSubscription();
      _toast('Renewal stopped. Premium stays until the paid period ends.');
      await _load();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  String _date(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider.select((s) => s.user));
    final catalog = _catalog;
    final status = _status;

    return Scaffold(
      appBar: AppBar(title: const Text('$appName Premium')),
      body: catalog == null || status == null
          ? (_error != null
              ? StateMessage(
                  icon: Icons.cloud_off_rounded,
                  title: 'Could not load plans',
                  message: _error!,
                  actionLabel: 'Try again',
                  onAction: _load,
                )
              : const LoadingView())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
                children: [
                  _CurrentPlan(
                    isPremium: user?.isPremium ?? false,
                    until: _date(status.premiumUntil),
                    status: status,
                    renews: _date(status.renewsOrEnds),
                  ),
                  if (_waitingForPayment) ...[
                    const SizedBox(height: 14),
                    _Notice(
                      icon: Icons.hourglass_top_rounded,
                      color: AppColors.accent,
                      text:
                          'Finish paying on the payment page. When you come back, '
                          'Premium turns on once the payment provider confirms it.',
                      actionLabel: 'Check again',
                      onAction: _refresh,
                    ),
                  ],
                  const SizedBox(height: 26),
                  const SectionLabel('Free'),
                  for (final f in catalog.freeFeatures) _Feature(f, muted: true),
                  const SizedBox(height: 22),
                  const SectionLabel('Premium adds'),
                  for (final f in catalog.premiumFeatures) _Feature(f),
                  const SizedBox(height: 26),
                  if (!catalog.paymentsEnabled)
                    const _Notice(
                      icon: Icons.info_outline_rounded,
                      color: AppColors.warning,
                      text:
                          'Payments are not switched on for this server yet, so '
                          'plans cannot be bought. Prices below are what they will cost.',
                    ),
                  if (!(user?.isPremium ?? false) || !status.hasRunningSubscription) ...[
                    const SizedBox(height: 14),
                    const SectionLabel('Choose a plan'),
                    for (final plan in catalog.plans)
                      _PlanTile(
                        plan: plan,
                        busy: _busyPlan == plan.code,
                        enabled: catalog.paymentsEnabled &&
                            _busyPlan == null &&
                            !status.hasRunningSubscription,
                        onTap: () => _subscribe(plan),
                      ),
                  ],
                  if (status.hasRunningSubscription && !status.willCancel) ...[
                    const SizedBox(height: 22),
                    OutlinedButton(
                      onPressed: _cancel,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: const BorderSide(color: AppColors.border),
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Stop renewing'),
                    ),
                  ],
                  const SizedBox(height: 20),
                  const Text(
                    'Subscriptions renew automatically until you stop them here. '
                    'You can also delete your account in Profile, which cancels billing immediately.',
                    style: TextStyle(
                        color: AppColors.textMuted, fontSize: 12, height: 1.5),
                  ),
                ],
              ),
            ),
    );
  }
}

class _CurrentPlan extends StatelessWidget {
  const _CurrentPlan({
    required this.isPremium,
    required this.until,
    required this.status,
    required this.renews,
  });

  final bool isPremium;
  final String until;
  final SubscriptionStatus status;
  final String renews;

  @override
  Widget build(BuildContext context) {
    final color = isPremium ? AppColors.success : AppColors.textSecondary;
    final String detail;
    if (!isPremium) {
      detail = 'You are on the free plan.';
    } else if (status.willCancel) {
      detail = 'Not renewing. Premium ends on $until.';
    } else if (status.hasRunningSubscription && renews.isNotEmpty) {
      detail = 'Renews on $renews.';
    } else {
      detail = until.isEmpty ? 'Premium is on.' : 'Premium until $until.';
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(isPremium ? Icons.workspace_premium_rounded : Icons.person_outline_rounded,
              color: color, size: 28),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(isPremium ? 'Premium' : 'Free plan',
                    style: TextStyle(
                        color: color, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(detail,
                    style: const TextStyle(
                        color: AppColors.textSecondary, fontSize: 13, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature(this.text, {this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.check_rounded,
                size: 17, color: muted ? AppColors.textMuted : AppColors.success),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: TextStyle(
                      color: muted ? AppColors.textSecondary : AppColors.textPrimary,
                      fontSize: 14,
                      height: 1.4)),
            ),
          ],
        ),
      );
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({
    required this.plan,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final Plan plan;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(plan.name,
                          style: TextStyle(
                              color: enabled
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text('${plan.priceLabel} ${plan.periodLabel}',
                          style: const TextStyle(
                              color: AppColors.textMuted, fontSize: 13)),
                    ],
                  ),
                ),
                busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.2))
                    : Icon(Icons.chevron_right_rounded,
                        color: enabled ? AppColors.accent : AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.color,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(text,
                      style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13,
                          height: 1.45)),
                ),
              ],
            ),
            if (actionLabel != null && onAction != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: onAction, child: Text(actionLabel!)),
              ),
          ],
        ),
      );
}
