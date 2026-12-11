import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Which email is waiting for its code. Passed as the route's `extra`.
class VerifyArgs {
  const VerifyArgs({required this.email, this.justSent = true});

  final String email;

  /// A code was sent a moment ago, so "send a new code" waits a minute.
  final bool justSent;
}

/// Confirms a new account with the emailed code.
///
/// States: waiting for the code, checking it, wrong or expired code (the
/// screen stays, with the server's reason), a new code sent, confirmed. Once
/// the code is accepted the student is signed in and the router moves on.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, required this.args});

  final VerifyArgs args;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _confirmed = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// An old message is misleading once the student types again.
  void _clearMessages() {
    if (_error != null || _info != null) {
      setState(() {
        _error = null;
        _info = null;
      });
    }
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length < minCodeLength || code.length > maxCodeLength) {
      setState(() => _error = 'Enter the whole code from the email.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await ref.read(sessionProvider.notifier).verifySignupCode(widget.args.email, code);
      if (mounted) setState(() => _confirmed = true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  Future<bool> _resend() async {
    _clearMessages();
    try {
      await ref.read(apiProvider).resendSignupCode(widget.args.email);
      if (mounted) {
        setState(() {
          _info = 'A new code is on its way.';
          _code.clear();
        });
      }
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.args.email;
    return AuthScaffold(
      showBack: true,
      onBack: () => context.pop(),
      children: [
        const SizedBox(height: AppSpace.xs),
        Center(
          child: AnimatedSwitcher(
            duration: AppMotion.normal,
            child: Container(
              key: ValueKey(_confirmed),
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: _confirmed ? const Color(0xFFECFDF3) : AppColors.lightPurple,
                shape: BoxShape.circle,
              ),
              child: Icon(
                _confirmed ? Icons.verified_rounded : Icons.mark_email_unread_rounded,
                size: 44,
                color: _confirmed ? AppColors.success : AppColors.purple,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        FormTitle(
          center: true,
          title: _confirmed ? 'Email confirmed' : 'Check your email',
          subtitle: _confirmed
              ? 'Your account is ready. Taking you in…'
              : 'We sent a code to $email. Enter it below to confirm the address is yours.',
        ),
        const SizedBox(height: AppSpace.xl),
        CodeField(
          controller: _code,
          enabled: !_busy && !_confirmed,
          hasError: _error != null,
          onChanged: (_) => _clearMessages(),
          onSubmitted: (_) => _verify(),
        ),
        const SizedBox(height: AppSpace.sm),
        if (_error != null) InlineAlert(message: _error!),
        if (_info != null) InlineAlert(message: _info!, kind: AlertKind.info),
        if (_error == null && _info == null)
          Text(
            'Not in your inbox within a minute? Check spam or promotions.',
            textAlign: TextAlign.center,
            style: AppText.caption,
          ),
        const SizedBox(height: AppSpace.lg),
        LoadingButton(label: 'Verify email', loading: _busy || _confirmed, onPressed: _verify),
        const SizedBox(height: AppSpace.xs),
        Center(child: ResendButton(onResend: _resend, startCoolingDown: widget.args.justSent)),
        Center(
          child: TextButton(
            onPressed: _busy ? null : () => context.pop(),
            child: Text('Wrong email? Go back', style: AppText.label.copyWith(color: AppColors.textSecondary)),
          ),
        ),
      ],
    );
  }
}
