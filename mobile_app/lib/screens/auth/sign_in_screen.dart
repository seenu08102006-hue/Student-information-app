import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'verify_email_screen.dart';

/// Good enough to catch typos; Supabase has the final say.
final emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$');

/// Sign in with email and password. An account that never entered its
/// sign-up code is sent a fresh one and taken to the code screen.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final email = _email.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // On success the session changes and the router leaves this screen.
      await ref.read(sessionProvider.notifier).signIn(email, _password.text);
    } on ApiException catch (e) {
      if (e.code == 'email_not_confirmed') {
        await _confirmFirst(email);
        return;
      }
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Signed up earlier but never entered the code: send a new one.
  Future<void> _confirmFirst(String email) async {
    try {
      await ref.read(apiProvider).resendSignupCode(email);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await context.push('/verify', extra: VerifyArgs(email: email));
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      footer: TextButton(
        // Pushed, so the phone's back button returns here.
        onPressed: _busy ? null : () => context.push('/register'),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: 'New to StudentSphere? ', style: AppText.label.copyWith(color: AppColors.textSecondary)),
          const TextSpan(text: 'Create an account'),
        ])),
      ),
      children: [
        const SizedBox(height: AppSpace.lg),
        const AuthBrandHeader(),
        const SizedBox(height: AppSpace.xxl),
        const FormTitle(
          title: 'Welcome back',
          subtitle: 'Sign in to see opportunities matched to your interests.',
        ),
        const SizedBox(height: AppSpace.xl),
        AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
                  onChanged: (_) => _clearError(),
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.mail_outline_rounded),
                  ),
                  validator: (v) {
                    final value = (v ?? '').trim();
                    if (value.isEmpty) return 'Enter your email';
                    if (!emailPattern.hasMatch(value)) return 'That does not look like an email address';
                    return null;
                  },
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) => _submit(),
                  onChanged: (_) => _clearError(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
                ),
              ],
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _busy ? null : () => context.push('/forgot', extra: _email.text.trim()),
            child: const Text('Forgot password?'),
          ),
        ),
        if (_error != null) ...[
          InlineAlert(message: _error!),
          const SizedBox(height: AppSpace.md),
        ],
        const SizedBox(height: AppSpace.xs),
        LoadingButton(label: 'Sign in', loading: _busy, onPressed: _submit),
      ],
    );
  }
}
