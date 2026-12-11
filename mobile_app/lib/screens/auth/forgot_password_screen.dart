import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'sign_in_screen.dart' show emailPattern;

/// Forgot password: the email first, then the emailed code and a new
/// password. The answer never reveals whether an account exists. On success
/// the student is signed in with the new password and other devices are
/// signed out (session.resetPassword).
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _emailForm = GlobalKey<FormState>();

  bool _codeSent = false;
  bool _busy = false;
  bool _done = false;
  bool _obscure = true;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _clearMessages() {
    if (_error != null || _info != null) {
      setState(() {
        _error = null;
        _info = null;
      });
    }
  }

  Future<void> _sendCode() async {
    if (!_emailForm.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final message = await ref.read(apiProvider).forgotPassword(_email.text.trim());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _codeSent = true;
        _info = message;
      });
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
      await ref.read(apiProvider).forgotPassword(_email.text.trim());
      if (mounted) setState(() => _info = 'A new code is on its way.');
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    }
  }

  Future<void> _reset() async {
    final code = _code.text.trim();
    final String? problem = switch (null) {
      _ when code.length < minCodeLength || code.length > maxCodeLength =>
        'Enter the whole code from the email.',
      _ when _password.text.length < 8 => 'Use at least 8 characters for the new password.',
      _ when _password.text != _confirm.text => 'The two passwords do not match.',
      _ => null,
    };
    if (problem != null) {
      setState(() {
        _error = problem;
        _info = null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await ref.read(sessionProvider.notifier).resetPassword(_email.text.trim(), code, _password.text);
      if (mounted) setState(() => _done = true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  Widget _messages() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[const SizedBox(height: AppSpace.sm), InlineAlert(message: _error!)],
          if (_info != null) ...[
            const SizedBox(height: AppSpace.sm),
            InlineAlert(message: _info!, kind: AlertKind.info),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      showBack: true,
      onBack: () {
        if (_codeSent && !_busy) {
          setState(() {
            _codeSent = false;
            _error = null;
            _info = null;
          });
        } else {
          context.pop();
        }
      },
      children: _codeSent ? _codeStep() : _emailStep(),
    );
  }

  List<Widget> _emailStep() => [
        const SizedBox(height: AppSpace.xs),
        const _Badge(icon: Icons.lock_reset_rounded),
        const SizedBox(height: AppSpace.lg),
        const FormTitle(
          center: true,
          title: 'Reset your password',
          subtitle: 'Enter the email you signed up with. We will send you a code to set a new password.',
        ),
        const SizedBox(height: AppSpace.xl),
        Form(
          key: _emailForm,
          child: TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _sendCode(),
            onChanged: (_) => _clearMessages(),
            decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline_rounded)),
            validator: (v) {
              final value = (v ?? '').trim();
              if (value.isEmpty) return 'Enter your email';
              if (!emailPattern.hasMatch(value)) return 'That does not look like an email address';
              return null;
            },
          ),
        ),
        _messages(),
        const SizedBox(height: AppSpace.lg),
        LoadingButton(label: 'Send code', loading: _busy, onPressed: _sendCode),
      ];

  List<Widget> _codeStep() => [
        const SizedBox(height: AppSpace.xs),
        _Badge(icon: _done ? Icons.verified_rounded : Icons.password_rounded, success: _done),
        const SizedBox(height: AppSpace.lg),
        FormTitle(
          center: true,
          title: _done ? 'Password changed' : 'Enter the code',
          subtitle: _done
              ? 'You are signed in with your new password. Taking you in…'
              : 'Check ${_email.text.trim()} for the code, then choose a new password.',
        ),
        const SizedBox(height: AppSpace.xl),
        CodeField(
          controller: _code,
          enabled: !_busy && !_done,
          hasError: _error == 'Enter the whole code from the email.',
          onChanged: (_) => _clearMessages(),
        ),
        const SizedBox(height: AppSpace.md),
        TextField(
          key: const Key('new-password-field'),
          controller: _password,
          enabled: !_busy && !_done,
          obscureText: _obscure,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            _clearMessages();
            setState(() {});
          },
          decoration: InputDecoration(
            labelText: 'New password',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              tooltip: _obscure ? 'Show password' : 'Hide password',
              icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        PasswordChecklist(password: _password.text),
        const SizedBox(height: AppSpace.md),
        TextField(
          key: const Key('confirm-password-field'),
          controller: _confirm,
          enabled: !_busy && !_done,
          obscureText: _obscure,
          textInputAction: TextInputAction.done,
          onChanged: (_) => _clearMessages(),
          onSubmitted: (_) => _reset(),
          decoration: const InputDecoration(
            labelText: 'Confirm new password',
            prefixIcon: Icon(Icons.lock_outline_rounded),
          ),
        ),
        _messages(),
        const SizedBox(height: AppSpace.lg),
        LoadingButton(label: 'Reset password', loading: _busy || _done, onPressed: _reset),
        const SizedBox(height: AppSpace.xs),
        Center(child: ResendButton(onResend: _resend)),
        Center(
          child: TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                      _codeSent = false;
                      _error = null;
                      _info = null;
                    }),
            child: Text('Use a different email', style: AppText.label.copyWith(color: AppColors.textSecondary)),
          ),
        ),
      ];
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, this.success = false});

  final IconData icon;
  final bool success;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            color: success ? const Color(0xFFECFDF3) : AppColors.lightPurple,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 42, color: success ? AppColors.success : AppColors.purple),
        ),
      );
}
