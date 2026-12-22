import 'package:flutter/material.dart';
import '../features/ai_assistant/assistant_entry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/brand.dart';
import '../features/subscriptions/pro_tools.dart';
import '../core/models.dart';
import '../core/notifications.dart';
import '../core/providers.dart';
import '../core/update.dart';
import '../core/version.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'admin_screen.dart';
import 'interests_screen.dart';
import 'update_dialog.dart';

class ProfileTab extends ConsumerStatefulWidget {
  const ProfileTab({super.key});

  @override
  ConsumerState<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends ConsumerState<ProfileTab> {
  bool _busy = false;
  bool? _notifyOn;
  bool _sendingTest = false;

  @override
  void initState() {
    super.initState();
    Notifications.instance.isEnabled().then((on) {
      if (mounted) setState(() => _notifyOn = on);
    });
  }

  Future<void> _toggleNotifications(bool on) async {
    setState(() => _notifyOn = on);
    try {
      await Notifications.instance.setEnabled(on, ref.read(apiProvider));
      if (on && !await Notifications.instance.requestPermission()) {
        _toast(
          'Notifications are blocked. Allow them in Android Settings > Apps > $appName.',
        );
      }
    } catch (e) {
      _toast('Could not change notifications: $e');
    }
  }

  Future<void> _sendTest() async {
    setState(() => _sendingTest = true);
    try {
      if (!await Notifications.instance.requestPermission()) {
        _toast(
          'Notifications are blocked. Allow them in Android Settings > Apps > $appName.',
        );
        return;
      }
      final feed = await ref.read(apiProvider).feed(pageSize: 1);
      if (feed.items.isEmpty) {
        _toast('Nothing in your feed yet to use as a sample.');
        return;
      }
      await Notifications.instance.showTest(feed.items.first);
      _toast(
        'Sent. Pull down the notification shade; tapping it opens the event.',
      );
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _sendingTest = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _checkForUpdates() async {
    final installed = await ref.read(installedBuildProvider.future);
    final check = await checkUpdateStatus(installedBuild: installed);
    if (!mounted) return;
    final update = check.update;
    if (update == null) {
      _toast(check.message ?? 'No newer update found.');
    } else {
      ref.invalidate(updateProvider);
      await showUpdateDialog(context, update);
    }
  }

  Future<void> _editInterests() async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    setState(() => _busy = true);
    Taxonomy taxonomy;
    try {
      taxonomy = await ref.read(apiProvider).taxonomy();
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    final picked = await context.push<InterestsResult>(
      '/interests',
      extra: InterestsArgs(
        taxonomy: taxonomy,
        initialDomains: user.domains,
        initialCategories: user.categories,
        actionLabel: 'Save interests',
        title: 'Edit interests',
        subtitle: 'Your feed re-ranks immediately after you save. Nothing is deleted.',
        domainLimit: user.domainLimit,
        canUpgrade: false,
      ),
    );
    if (picked == null) return;

    try {
      await ref
          .read(sessionProvider.notifier)
          .updateInterests(
            domains: picked.domains,
            categories: picked.categories,
          );
      _toast('Interests updated. Pull down on Home to re-rank.');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Sign out?'),
        content: const Text(
          'Your saved items stay on the server. You can sign back in any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) await ref.read(sessionProvider.notifier).signOut();
  }

  Future<void> _confirmSignOutEverywhere() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Sign out everywhere?'),
        content: const Text(
          'Every phone signed in to your account, including this one, will be signed out. '
          'Use this if you lost a phone or think someone else has your password.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out everywhere'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).signOutEverywhere();
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Change password'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: current,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Current password',
                ),
                validator: (v) =>
                    (v ?? '').isEmpty ? 'Enter your current password' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: next,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New password',
                  helperText: 'At least 8 characters',
                ),
                validator: (v) =>
                    (v ?? '').length < 8 ? 'Use at least 8 characters' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('Change'),
          ),
        ],
      ),
    );
    final currentText = current.text;
    final nextText = next.text;
    current.dispose();
    next.dispose();
    if (confirmed != true) return;
    try {
      await ref
          .read(sessionProvider.notifier)
          .changePassword(currentText, nextText);
      _toast('Password changed. Your other devices were signed out.');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  /// Account deletion is permanent, so it asks twice and says exactly what
  /// goes: the account, the saved items, the read markers, the device tokens.
  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete your account?'),
        content: const Text(
          'This removes your account, your saved items, your read history and '
          'your notification tokens from the server.\n\n'
          'It happens immediately and cannot be undone. If you have a Google Play subscription, manage or cancel it in Google Play separately; deleting this account does not stop billing.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep my account'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).deleteAccount();
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider.select((s) => s.user));
    if (user == null) return const LoadingView();

    return Scaffold(
      appBar: AppBar(title: const Text('Profile'), titleSpacing: 20),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadii.feature,
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.4),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    user.initials,
                    style: const TextStyle(
                      color: AppColors.accent,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              user.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (user.isPremium) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.success.withValues(
                                  alpha: 0.15,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'PRO',
                                style: TextStyle(
                                  color: AppColors.successText,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        user.email,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                      if (user.studySummary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          user.studySummary,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                      if (user.institution.isNotEmpty ||
                          user.graduationYear != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          [
                            if (user.institution.isNotEmpty) user.institution,
                            if (user.graduationYear != null)
                              'Class of ${user.graduationYear}',
                          ].join(' · '),
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          const SectionLabel('Study domains'),
          if (user.domains.isEmpty)
            const Text(
              'None chosen yet.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final key in user.domains) _ReadOnlyChip(label: key),
              ],
            ),
          const SizedBox(height: 22),

          const SectionLabel('Showing me'),
          if (user.categories.isEmpty)
            const Text(
              'Everything.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final key in user.categories) _ReadOnlyChip(label: key),
              ],
            ),
          const SizedBox(height: 22),

          if (user.skills.isNotEmpty) ...[
            const SectionLabel('Skills'),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final skill in user.skills) _ReadOnlyChip(label: skill),
              ],
            ),
            const SizedBox(height: 22),
          ],

          OutlinedButton.icon(
            onPressed: _busy ? null : () => context.push('/profile/edit'),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Edit profile'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _editInterests,
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('Edit interests'),
          ),

          const SizedBox(height: 34),
          const SectionLabel('Notifications'),
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: SwitchListTile(
              value: _notifyOn ?? true,
              onChanged: _notifyOn == null ? null : _toggleNotifications,
              activeThumbColor: Colors.white,
              activeTrackColor: AppColors.accent,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 2,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              secondary: const Icon(
                Icons.notifications_active_outlined,
                size: 19,
                color: AppColors.textPrimary,
              ),
              title: const Text(
                'Notify me about new matches',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              subtitle: Text(
                Notifications.instance.usesInstantPush
                    ? 'When push delivery is available'
                    : 'Checked periodically, typically every 15 minutes when Android permits',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ),
          _Tile(icon:Icons.tune_outlined,label:'Advanced notification preferences · Pro',onTap:()=>openNotificationPreferences(context,ref)),
          _Tile(
            icon: Icons.send_outlined,
            label: _sendingTest ? 'Sending…' : 'Send a test notification',
            onTap: _sendingTest ? null : _sendTest,
          ),
          const SizedBox(height: 26),
          const SectionLabel('Learning'),
          const AssistantEntry(),
          _Tile(icon: Icons.flag_outlined, label: 'My Goals', onTap: () => context.push('/goals')),
          _Tile(icon: Icons.notifications_active_outlined, label: 'Notification settings', onTap: () => context.push('/notification-settings')),
          if (ref.watch(isAdminProvider).value == true)
            _Tile(icon: Icons.admin_panel_settings_outlined, label: 'Admin', onTap: () => context.push('/admin')),
          _Tile(icon: Icons.add_link_rounded, label: 'Suggest an opportunity', onTap: () => context.push('/suggest')),
          _Tile(icon: Icons.verified_outlined, label: 'Publish as an organization', onTap: () => context.push('/publish')),
          const SizedBox(height: 26),
          const SectionLabel('Account'),
          _Tile(
            icon: user.isPremium
                ? Icons.workspace_premium_rounded
                : Icons.workspace_premium_outlined,
            label: user.isPremium ? 'Student Pro' : 'Student Free · View Pro',
            trailing: user.isPremium ? 'active' : null,
            onTap: () => context.push('/premium'),
          ),
          _Tile(
            icon: Icons.password_rounded,
            label: 'Change password',
            onTap: _busy ? null : _changePassword,
          ),
          _Tile(
            icon: Icons.devices_other_rounded,
            label: 'Sign out on all devices',
            onTap: _busy ? null : _confirmSignOutEverywhere,
          ),
          const SizedBox(height: 26),
          const SectionLabel('App'),
          _Tile(
            icon: Icons.system_update_rounded,
            label: 'Check for updates',
            trailing: ref.watch(updateProvider).value != null ? 'new' : null,
            onTap: _checkForUpdates,
          ),
          _Tile(
            icon: Icons.wifi_tethering_rounded,
            label: 'Connection check',
            onTap: () => context.push('/settings'),
          ),
          _Tile(
            icon: Icons.logout_rounded,
            label: 'Sign out',
            onTap: _busy ? null : _confirmSignOut,
          ),
          _Tile(
            icon: Icons.delete_outline_rounded,
            label: 'Delete account',
            danger: true,
            onTap: _busy ? null : _confirmDelete,
          ),
          const SizedBox(height: 26),
          Center(
            child: Text(
              switch (ref.watch(installedBuildProvider).value) {
                final int build when build > 0 =>
                  '$appName $appVersion (build $build)',
                _ => '$appName $appVersion',
              },
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadOnlyChip extends StatelessWidget {
  const _ReadOnlyChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    // Keys arrive as snake_case; show them the way a person would write them.
    final pretty = label
        .split('_')
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
        .join(' ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        pretty,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    this.trailing,
    this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final String? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.danger : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (trailing != null)
                  Flexible(
                    child: Text(
                      trailing!,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
