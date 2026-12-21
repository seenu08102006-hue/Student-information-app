import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/update.dart';
import '../ui/theme.dart';

/// Offers [update]. "Update" opens the APK link in the browser; Android then
/// downloads it and asks to install it over the current app (same signing
/// key, so saved sign-in and settings stay).
Future<void> showUpdateDialog(BuildContext context, AppUpdate update) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Update available'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              update.label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (update.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(update.notes),
            ],
            const SizedBox(height: 12),
            const Text(
              'Download the signed update from the official StudentSphere GitHub release. '
              'Open the downloaded APK and approve Android’s Update prompt. '
              'Your existing app and saved settings should remain. If Android reports '
              'a conflicting signature, cancel the installation and contact support.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.pop(dialogContext);
            final opened = await launchUrl(
              update.apk,
              mode: LaunchMode.externalApplication,
            );
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Could not open the download. Try again.'),
                ),
              );
            }
          },
          child: const Text('Update now'),
        ),
      ],
    ),
  );
}
