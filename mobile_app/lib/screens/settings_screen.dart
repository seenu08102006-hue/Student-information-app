import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Connection check. The server is built into the app, so there is nothing
/// to type: this only explains why the app cannot connect, when it cannot.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _testing = false;
  String? _result;
  bool _ok = false;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final problem = await ApiClient().diagnose();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _ok = problem == null;
      _result = problem ?? 'Connected. The server answered.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(ApiClient.defaultBaseUrl)?.host ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Connection')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SectionLabel('Server'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              host.isEmpty ? 'Not set in this build' : host,
              style: const TextStyle(
                  color: AppColors.textPrimary, fontFamily: 'monospace', fontSize: 12.5),
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.wifi_tethering_rounded, size: 18),
            label: const Text('Test connection'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              side: const BorderSide(color: AppColors.border),
              minimumSize: const Size.fromHeight(48),
              shape:
                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          if (_result != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  _ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                  size: 17,
                  color: _ok ? AppColors.success : AppColors.danger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _result!,
                    style: TextStyle(
                      color: _ok ? AppColors.success : AppColors.danger,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
