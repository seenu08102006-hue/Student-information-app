import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'brand.dart';
import 'chips.dart';

/// Shortest and longest emailed code accepted: Supabase sends the project's
/// "Email OTP length" (6 to 10 digits; 8 by default on new projects).
const minCodeLength = 6;
const maxCodeLength = 10;

/// The frame of every sign-in and sign-up screen: white, centred, at most
/// 440 wide, scrolling when the keyboard is up.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.children,
    this.showBack = false,
    this.onBack,
    this.footer,
  });

  final List<Widget> children;
  final bool showBack;
  final VoidCallback? onBack;

  /// Pinned under the scrolling content (e.g. "New here? Create an account").
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        appBar: showBack
            ? AppBar(
                backgroundColor: AppColors.surface,
                leading: BackButton(onPressed: onBack),
              )
            : null,
        body: SafeArea(
          top: !showBack,
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.md, AppSpace.xl, AppSpace.xl),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children,
                      ),
                    ),
                  ),
                ),
              ),
              if (footer != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.xs),
                  child: footer,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Emblem, wordmark and tagline above a sign-in form.
class AuthBrandHeader extends StatelessWidget {
  const AuthBrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const AppLogo(size: 84, framed: false),
        const SizedBox(height: AppSpace.sm),
        const BrandWordmark(fontSize: 26),
        const SizedBox(height: 4),
        Text('Your all-in-one student opportunity hub',
            textAlign: TextAlign.center, style: AppText.caption),
      ],
    );
  }
}

/// Big title and supporting line at the top of a form.
class FormTitle extends StatelessWidget {
  const FormTitle({super.key, required this.title, this.subtitle, this.center = false});

  final String title;
  final String? subtitle;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final align = center ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, textAlign: align, style: AppText.headline)),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(subtitle!, textAlign: align, style: AppText.bodySecondary),
        ],
      ],
    );
  }
}

/// "Step 2 of 3" and a segmented bar.
class StepHeader extends StatelessWidget {
  const StepHeader({super.key, required this.step, required this.total});

  final int step;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step $step of $total',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('STEP $step OF $total', style: AppText.overline.copyWith(color: AppColors.purple)),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 1; i <= total; i++) ...[
                if (i > 1) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: AppMotion.normal,
                    height: 5,
                    decoration: BoxDecoration(
                      color: i <= step ? AppColors.purple : AppColors.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

enum AlertKind { error, info, success }

/// A message inside a form: what went wrong, or what happened.
class InlineAlert extends StatelessWidget {
  const InlineAlert({super.key, required this.message, this.kind = AlertKind.error});

  final String message;
  final AlertKind kind;

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg, IconData icon) = switch (kind) {
      AlertKind.error => (AppColors.dangerText, const Color(0xFFFEF3F2), Icons.error_outline_rounded),
      AlertKind.info => (AppColors.purple, AppColors.lightPurple, Icons.info_outline_rounded),
      AlertKind.success => (AppColors.successText, const Color(0xFFECFDF3), Icons.check_circle_outline_rounded),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: AppRadii.tile,
          border: Border.all(color: fg.withValues(alpha: 0.25)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 19, color: fg),
            const SizedBox(width: 10),
            Expanded(child: Text(message, style: AppText.label.copyWith(color: fg, height: 1.4))),
          ],
        ),
      ),
    );
  }
}

/// The main action of a form, with a spinner while it works.
class LoadingButton extends StatelessWidget {
  const LoadingButton({super.key, required this.label, required this.loading, this.onPressed});

  final String label;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: loading ? null : onPressed,
      style: FilledButton.styleFrom(
        disabledBackgroundColor: loading ? AppColors.navy.withValues(alpha: 0.75) : null,
      ),
      child: loading
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
            )
          : Text(label),
    );
  }
}

/// Live checks under a new password. Only the length is required.
class PasswordChecklist extends StatelessWidget {
  const PasswordChecklist({super.key, required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    final longEnough = password.length >= 8;
    final mixed = RegExp(r'[a-z]').hasMatch(password) &&
        RegExp(r'[A-Z]').hasMatch(password) &&
        RegExp(r'\d').hasMatch(password) &&
        RegExp(r'[^A-Za-z0-9]').hasMatch(password);
    Widget row(bool ok, String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: AppMotion.fast,
                child: Icon(
                  ok ? Icons.check_circle_rounded : Icons.circle_outlined,
                  key: ValueKey(ok),
                  size: 16,
                  color: ok ? AppColors.success : AppColors.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text,
                    style: AppText.caption.copyWith(color: ok ? AppColors.successText : AppColors.textSecondary)),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row(longEnough, 'At least 8 characters'),
        row(mixed, 'Upper and lower case letters, a number and a symbol'),
      ],
    );
  }
}

/// Pick one of a few options; tap the chosen one again to clear it.
class ChoiceChipGroup extends StatelessWidget {
  const ChoiceChipGroup({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<String> options;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          CategoryChip(
            label: option,
            selected: option == selected,
            showCheck: true,
            onTap: () => onChanged(option == selected ? '' : option),
          ),
      ],
    );
  }
}

/// Free-form skills: type and press enter (or a comma) to add; tap a
/// suggestion to add it; tap x on a chip to remove it. No repeats, in any case.
class SkillInput extends StatefulWidget {
  const SkillInput({
    super.key,
    required this.skills,
    required this.onChanged,
    this.suggestions = const [],
    this.maxSkills = 20,
    this.maxLength = 40,
  });

  final List<String> skills;
  final ValueChanged<List<String>> onChanged;
  final List<String> suggestions;
  final int maxSkills;
  final int maxLength;

  /// [skills] plus [entry], unless it is blank, a repeat, or over the limit.
  static List<String> added(List<String> skills, String entry, {int maxSkills = 20, int maxLength = 40}) {
    final value = entry.trim();
    if (value.isEmpty || skills.length >= maxSkills) return skills;
    final clipped = value.length > maxLength ? value.substring(0, maxLength) : value;
    if (skills.any((s) => s.toLowerCase() == clipped.toLowerCase())) return skills;
    return [...skills, clipped];
  }

  @override
  State<SkillInput> createState() => _SkillInputState();
}

class _SkillInputState extends State<SkillInput> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _add(String entry) {
    final next = SkillInput.added(widget.skills, entry,
        maxSkills: widget.maxSkills, maxLength: widget.maxLength);
    _controller.clear();
    if (!identical(next, widget.skills)) widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final full = widget.skills.length >= widget.maxSkills;
    final lower = widget.skills.map((s) => s.toLowerCase()).toSet();
    final remaining = widget.suggestions.where((s) => !lower.contains(s.toLowerCase())).take(10).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          enabled: !full,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(widget.maxLength + 1)],
          onChanged: (value) {
            if (value.endsWith(',')) _add(value.substring(0, value.length - 1));
          },
          onSubmitted: _add,
          decoration: InputDecoration(
            labelText: 'Skills',
            hintText: full ? 'That is the most you can add' : 'Type a skill and press enter',
            prefixIcon: const Icon(Icons.bolt_rounded),
            suffixIcon: IconButton(
              tooltip: 'Add skill',
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: full ? null : () => _add(_controller.text),
            ),
          ),
        ),
        if (widget.skills.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final skill in widget.skills)
                InputChip(
                  label: Text(skill),
                  labelStyle: AppText.label.copyWith(color: AppColors.purple),
                  backgroundColor: AppColors.lightPurple,
                  side: const BorderSide(color: AppColors.lightPurple),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.pill)),
                  deleteIcon: const Icon(Icons.close_rounded, size: 16),
                  deleteIconColor: AppColors.purple,
                  deleteButtonTooltipMessage: 'Remove $skill',
                  onDeleted: () => widget.onChanged([...widget.skills]..remove(skill)),
                ),
            ],
          ),
        ],
        if (remaining.isNotEmpty && !full) ...[
          const SizedBox(height: 12),
          Text('Suggestions', style: AppText.caption),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final suggestion in remaining)
                CategoryChip(
                  label: suggestion,
                  icon: Icons.add_rounded,
                  selected: false,
                  onTap: () => _add(suggestion),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One large, centred field for an emailed code. Digits only.
class CodeField extends StatelessWidget {
  const CodeField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.hasError = false,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = true,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool hasError;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: hasError ? AppColors.danger : AppColors.border, width: hasError ? 1.6 : 1),
    );
    return TextField(
      key: const Key('code-field'),
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(maxCodeLength),
      ],
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: AppText.headline.copyWith(fontSize: 24, letterSpacing: 6, color: AppColors.navy),
      decoration: InputDecoration(
        hintText: '••••••••',
        hintStyle: AppText.headline.copyWith(fontSize: 24, letterSpacing: 6, color: AppColors.border),
        contentPadding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: hasError ? AppColors.danger : AppColors.purple, width: 1.8),
        ),
      ),
    );
  }
}

/// "Send a new code", then a countdown before it can be used again.
class ResendButton extends StatefulWidget {
  const ResendButton({
    super.key,
    required this.onResend,
    this.cooldown = const Duration(seconds: 60),
    this.startCoolingDown = true,
  });

  /// Returns true when a new code was sent (the countdown starts again).
  final Future<bool> Function() onResend;
  final Duration cooldown;

  /// A code was only just sent, so wait before offering another.
  final bool startCoolingDown;

  @override
  State<ResendButton> createState() => _ResendButtonState();
}

class _ResendButtonState extends State<ResendButton> {
  Timer? _timer;
  int _left = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.startCoolingDown) _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start() {
    _timer?.cancel();
    setState(() => _left = widget.cooldown.inSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) timer.cancel();
    });
  }

  Future<void> _resend() async {
    setState(() => _busy = true);
    final sent = await widget.onResend();
    if (!mounted) return;
    setState(() => _busy = false);
    if (sent) _start();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _left > 0;
    final label = waiting
        ? 'Send a new code in ${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')}'
        : 'Send a new code';
    return TextButton.icon(
      onPressed: waiting || _busy ? null : _resend,
      icon: _busy
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.refresh_rounded, size: 18),
      label: Text(label),
    );
  }
}
