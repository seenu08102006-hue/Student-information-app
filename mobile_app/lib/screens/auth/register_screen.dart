import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../interests_screen.dart';
import '../profile_setup_screen.dart';
import 'sign_in_screen.dart' show emailPattern;
import 'verify_email_screen.dart';

/// Registration in three steps: the account, a little about the student
/// (optional), then study domains. Nothing is sent until the last step, so
/// going back and forth never loses what was typed.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  static const _steps = 3;

  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  int _step = 1;
  ProfileDetails _details = const ProfileDetails();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  /// The account exists but its email code was not entered yet.
  String? _awaitingCode;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toStep(int step) => setState(() {
        _step = step;
        _error = null;
      });

  void _continueFromAccount() {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    _toStep(2);
  }

  /// Step 3: domains on their own page, then the account is created.
  Future<void> _chooseDomainsAndCreate() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    Taxonomy taxonomy;
    try {
      taxonomy = await ref.read(apiProvider).taxonomy();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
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
        domainLimit: taxonomy.freeDomainLimit, // a new account starts on the free plan
        step: 3,
        totalSteps: _steps,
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
            institution: _details.institution,
            domains: picked.domains,
            categories: picked.categories,
            details: _details,
          );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // A problem with the email or password belongs on the first step.
        if (e.statusCode == 409 || e.code == 'weak_password' || e.code == 'email_address_invalid') {
          _step = 1;
        }
        _error = e.message;
      });
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (needsCode) {
      setState(() => _awaitingCode = email);
      await context.push('/verify', extra: VerifyArgs(email: email));
    }
    // Signed in (directly or by the code): the router has already moved on.
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 1 && !_busy) _toStep(_step - 1);
      },
      child: AuthScaffold(
        showBack: _step > 1,
        onBack: _busy ? null : () => _toStep(_step - 1),
        footer: _step == 1
            ? TextButton(
                onPressed: () => context.canPop() ? context.pop() : context.go('/login'),
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: 'Already have an account? ',
                      style: AppText.label.copyWith(color: AppColors.textSecondary)),
                  const TextSpan(text: 'Sign in'),
                ])),
              )
            : null,
        children: [
          if (_step == 1) const SizedBox(height: AppSpace.md),
          StepHeader(step: _step, total: _steps),
          const SizedBox(height: AppSpace.lg),
          AnimatedSwitcher(
            duration: AppMotion.normal,
            switchInCurve: AppMotion.curve,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(animation),
                child: child,
              ),
            ),
            child: _step == 1 ? _accountStep() : _aboutStep(),
          ),
        ],
      ),
    );
  }

  Widget _messages() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[InlineAlert(message: _error!), const SizedBox(height: AppSpace.md)],
          if (_awaitingCode != null && _error == null) ...[
            InlineAlert(
              kind: AlertKind.info,
              message: 'Your account is created. Enter the code we emailed to $_awaitingCode to '
                  'finish, or sign in later and we will send a new one.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => context.push('/verify', extra: VerifyArgs(email: _awaitingCode!, justSent: false)),
                child: const Text('Enter the code'),
              ),
            ),
            const SizedBox(height: AppSpace.xs),
          ],
        ],
      );

  Widget _accountStep() {
    return Column(
      key: const ValueKey('account'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FormTitle(
          title: 'Create your account',
          subtitle: 'It takes about a minute. You can change everything later.',
        ),
        const SizedBox(height: AppSpace.xl),
        AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.name],
                  decoration: const InputDecoration(
                    labelText: 'Full name',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name' : null,
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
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
                  autofillHints: const [AutofillHints.newPassword],
                  onChanged: (_) => setState(() {}),
                  onFieldSubmitted: (_) => _continueFromAccount(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) {
                    final value = v ?? '';
                    if (value.isEmpty) return 'Choose a password';
                    if (value.length < 8) return 'Use at least 8 characters';
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        PasswordChecklist(password: _password.text),
        const SizedBox(height: AppSpace.lg),
        _messages(),
        FilledButton(onPressed: _continueFromAccount, child: const Text('Continue')),
      ],
    );
  }

  Widget _aboutStep() {
    return Column(
      key: const ValueKey('about'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FormTitle(
          title: 'Tell us about you',
          subtitle: 'Your college, course and skills make up your student profile. '
              'Everything here is optional.',
        ),
        const SizedBox(height: AppSpace.xl),
        ProfileForm(details: _details, onChanged: (d) => setState(() => _details = d)),
        const SizedBox(height: AppSpace.xl),
        _messages(),
        LoadingButton(label: 'Continue', loading: _busy, onPressed: _chooseDomainsAndCreate),
        if (_details.isEmpty)
          TextButton(
            onPressed: _busy ? null : _chooseDomainsAndCreate,
            child: Text('Skip for now', style: AppText.label.copyWith(color: AppColors.textSecondary)),
          ),
      ],
    );
  }
}
