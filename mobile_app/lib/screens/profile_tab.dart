import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/notifications.dart';
import '../core/store.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'interests_screen.dart';
import 'settings_screen.dart';

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key, required this.state});

  final AppState state;

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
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
      await Notifications.instance.setEnabled(on, widget.state.api);
      if (on && !await Notifications.instance.requestPermission()) {
        _toast('Notifications are blocked. Allow them in Android Settings > Apps > StudentPulse.');
      }
    } catch (e) {
      _toast('Could not change notifications: $e');
    }
  }

  Future<void> _sendTest() async {
    setState(() => _sendingTest = true);
    try {
      if (!await Notifications.instance.requestPermission()) {
        _toast('Notifications are blocked. Allow them in Android Settings > Apps > StudentPulse.');
        return;
      }
      final feed = await widget.state.api.feed(pageSize: 1);
      if (feed.items.isEmpty) {
        _toast('Nothing in your feed yet to use as a sample.');
        return;
      }
      await Notifications.instance.showTest(feed.items.first);
      _toast('Sent. Pull down the notification shade; tapping it opens the event.');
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

  Future<void> _editInterests() async {
    final user = widget.state.user;
    if (user == null) return;
    setState(() => _busy = true);
    Taxonomy taxonomy;
    try {
      taxonomy = await widget.state.api.taxonomy();
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    final picked = await Navigator.of(context)
        .push<({List<String> domains, List<String> categories})>(
      MaterialPageRoute(
        builder: (_) => InterestsScreen(
          taxonomy: taxonomy,
          initialDomains: user.domains,
          initialCategories: user.categories,
          actionLabel: 'Save interests',
          title: 'Edit interests',
          subtitle:
              'Your feed re-ranks immediately after you save. Nothing is deleted.',
        ),
      ),
    );
    if (picked == null) return;

    try {
      await widget.state.updateInterests(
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
            'Your saved items stay on the server. You can sign back in any time.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.state.signOut();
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
          'It happens immediately and cannot be undone.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep my account')),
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
      await widget.state.deleteAccount();
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.state.user;
    if (user == null) return const LoadingView();

    return Scaffold(
      appBar: AppBar(title: const Text('Profile'), titleSpacing: 20),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
        children: [
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.4)),
                ),
                alignment: Alignment.center,
                child: Text(
                  user.initials,
                  style: const TextStyle(
                      color: AppColors.accent,
                      fontSize: 20,
                      fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.displayName,
                      style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(user.email,
                        style: const TextStyle(
                            color: AppColors.textMuted, fontSize: 13)),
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
                            color: AppColors.textSecondary, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 30),

          const SectionLabel('Study domains'),
          if (user.domains.isEmpty)
            const Text('None chosen yet.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13))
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
            const Text('Everything.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13))
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final key in user.categories) _ReadOnlyChip(label: key),
              ],
            ),
          const SizedBox(height: 22),

          OutlinedButton.icon(
            onPressed: _busy ? null : _editInterests,
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('Edit interests'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              side: const BorderSide(color: AppColors.border),
              minimumSize: const Size.fromHeight(50),
              shape:
                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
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
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              secondary: const Icon(Icons.notifications_active_outlined,
                  size: 19, color: AppColors.textPrimary),
              title: const Text('Notify me about new matches',
                  style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500)),
              subtitle: Text(
                Notifications.instance.usesInstantPush
                    ? 'Instantly, as soon as the server finds one'
                    : 'Checked about every 15 minutes, even when the app is closed',
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: 12, height: 1.4),
              ),
            ),
          ),
          _Tile(
            icon: Icons.send_outlined,
            label: _sendingTest ? 'Sending…' : 'Send a test notification',
            onTap: _sendingTest ? null : _sendTest,
          ),
          const SizedBox(height: 26),
          const SectionLabel('App'),
          _Tile(
            icon: Icons.dns_outlined,
            label: 'Server settings',
            trailing: widget.state.baseUrl,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SettingsScreen(state: widget.state),
              ),
            ),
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
          const Center(
            child: Text(
              'StudentPulse 1.0.0',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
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
      child: Text(pretty,
          style: const TextStyle(
              color: AppColors.textSecondary, fontSize: 12.5)),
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
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500)),
                const Spacer(),
                if (trailing != null)
                  Flexible(
                    child: Text(
                      trailing!,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppColors.textMuted, fontSize: 12),
                    ),
                  ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right_rounded,
                    size: 18, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
