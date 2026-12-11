import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import 'code_dialog.dart';
import 'interests_screen.dart';

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$');

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _institution = TextEditingController();
  final _gradYear = TextEditingController();

  bool _signUp = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    _institution.dispose();
    _gradYear.dispose();
    super.dispose();
  }

  void _setError(String? message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    _setError(null);

    if (_signUp) {
      await _completeSignUp();
      return;
    }
    final email = _email.text.trim();
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).signIn(email, _password.text);
    } on ApiException catch (e) {
      if (e.code == 'email_not_confirmed') {
        // Signed up earlier but never entered the code: finish that now.
        if (mounted) setState(() => _busy = false);
        await _finishConfirmation(email, resend: true);
        return;
      }
      _setError(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sign-up is: details here, then interests, then the emailed code.
  /// Interests come before the account is created, so a failed sign-up does
  /// not throw the student's choices away.
  Future<void> _completeSignUp() async {
    setState(() => _busy = true);
    Taxonomy taxonomy;
    try {
      taxonomy = await ref.read(apiProvider).taxonomy();
    } on ApiException catch (e) {
      _setError(e.message);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    final picked = await context.push<InterestsResult>(
      '/interests',
      extra: InterestsArgs(
        taxonomy: taxonomy,
        initialDomains: const [],
        initialCategories: const [],
        actionLabel: 'Create account',
        title: 'Almost there',
        // A new account starts on the free plan.
        domainLimit: taxonomy.freeDomainLimit,
      ),
    );
    if (picked == null || !mounted) return;

    final email = _email.text.trim();
    setState(() => _busy = true);
    bool needsCode;
    try {
      needsCode = await ref.read(sessionProvider.notifier).register(
            email: email,
            password: _password.text,
            name: _name.text.trim(),
            institution: _institution.text.trim(),
            graduationYear: int.tryParse(_gradYear.text.trim()),
            domains: picked.domains,
            categories: picked.categories,
          );
    } on ApiException catch (e) {
      _setError(e.message);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (needsCode) await _finishConfirmation(email);
  }

  /// Asks for the emailed sign-up code. The code is checked by the server
  /// before the dialog closes; on success the student is signed in and the
  /// router leaves this screen.
  Future<void> _finishConfirmation(String email, {bool resend = false}) async {
    final api = ref.read(apiProvider);
    final session = ref.read(sessionProvider.notifier);
    if (resend) {
      final problem = await _attempt(() => api.resendSignupCode(email));
      if (problem != null) {
        _setError(problem);
        return;
      }
    }
    if (!mounted) return;
    final code = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CodeDialog(
        title: 'Check your email',
        message: 'We sent a 6-digit code to $email to confirm it is yours. '
            'If it is not in your inbox within a minute, check spam.',
        onSubmit: (code, _) => _attempt(() => session.verifySignupCode(email, code)),
        onResend: () => _attempt(() => api.resendSignupCode(email)),
      ),
    );
    if (code == null && mounted) {
      setState(() {
        _signUp = false;
        _error = 'Your account is created but not confirmed yet. Sign in with '
            'your email and password to enter the code.';
      });
    }
  }

  /// Runs [call] and turns an [ApiException] into its message (null = ok).
  Future<String?> _attempt(Future<void> Function() call) async {
    try {
      await call();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      _setError('Enter your account email above, then tap "Forgot password?".');
      return;
    }
    FocusScope.of(context).unfocus();
    _setError(null);
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    String sent;
    try {
      sent = await api.forgotPassword(email);
    } on ApiException catch (e) {
      _setError(e.message);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final session = ref.read(sessionProvider.notifier);
    // On success the session changes and the router leaves this screen.
    await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CodeDialog(
        title: 'Reset your password',
        message: sent,
        askNewPassword: true,
        submitLabel: 'Reset',
        onSubmit: (code, password) =>
            _attempt(() => session.resetPassword(email, code, password)),
        onResend: () => _attempt(() => api.forgotPassword(email)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: AppColors.accent,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Icon(Icons.graphic_eq_rounded,
                              color: Colors.white, size: 24),
                        ),
                        const SizedBox(width: 13),
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('StudentPulse',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                )),
                            Text('Opportunities, the moment they open',
                                style: TextStyle(
                                    color: AppColors.textMuted, fontSize: 12.5)),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 34),
                    Text(
                      _signUp ? 'Create your account' : 'Welcome back',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 22),

                    if (_signUp) ...[
                      TextFormField(
                        controller: _name,
                        textInputAction: TextInputAction.next,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Full name',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter your name'
                            : null,
                      ),
                      const SizedBox(height: 14),
                    ],

                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.mail_outline_rounded),
                      ),
                      validator: (v) {
                        final value = (v ?? '').trim();
                        if (value.isEmpty) return 'Enter your email';
                        if (!_emailPattern.hasMatch(value)) {
                          return 'That does not look like an email address';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),

                    TextFormField(
                      controller: _password,
                      obscureText: _obscure,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          icon: Icon(_obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                        helperText: _signUp ? 'At least 8 characters' : null,
                        helperStyle: const TextStyle(
                            color: AppColors.textMuted, fontSize: 12),
                      ),
                      validator: (v) {
                        final value = v ?? '';
                        if (value.isEmpty) return 'Enter your password';
                        if (_signUp && value.length < 8) {
                          return 'Use at least 8 characters';
                        }
                        return null;
                      },
                    ),

                    if (!_signUp)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _busy ? null : _forgotPassword,
                          child: const Text('Forgot password?'),
                        ),
                      ),

                    if (_signUp) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: _institution,
                              textCapitalization: TextCapitalization.words,
                              decoration: const InputDecoration(
                                labelText: 'College (optional)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _gradYear,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Grad year',
                              ),
                              validator: (v) {
                                final raw = (v ?? '').trim();
                                if (raw.isEmpty) return null;
                                final year = int.tryParse(raw);
                                if (year == null || year < 1950 || year > 2100) {
                                  return 'Invalid';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                    ],

                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: AppColors.danger.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.error_outline_rounded,
                                color: AppColors.danger, size: 18),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                _error!,
                                style: const TextStyle(
                                    color: AppColors.danger,
                                    fontSize: 13,
                                    height: 1.4),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 22),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.2, color: Colors.white),
                            )
                          : Text(_signUp ? 'Continue' : 'Sign in'),
                    ),
                    const SizedBox(height: 14),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _signUp = !_signUp;
                                _error = null;
                                _formKey.currentState?.reset();
                              }),
                      child: Text(
                        _signUp
                            ? 'Already have an account? Sign in'
                            : 'New here? Create an account',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
