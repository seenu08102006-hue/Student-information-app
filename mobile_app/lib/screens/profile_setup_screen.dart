import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/profile_options.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// College, degree, year, department and skills. Every field is optional.
///
/// Used as step 2 of registration and on the "Edit profile" page. Reports
/// each change through [onChanged]; the parent keeps the value.
class ProfileForm extends StatefulWidget {
  const ProfileForm({super.key, required this.details, required this.onChanged});

  final ProfileDetails details;
  final ValueChanged<ProfileDetails> onChanged;

  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm> {
  late final _college = TextEditingController(text: widget.details.institution);
  late final _department = TextEditingController(text: widget.details.department);

  @override
  void dispose() {
    _college.dispose();
    _department.dispose();
    super.dispose();
  }

  ProfileDetails get _details => widget.details;

  @override
  Widget build(BuildContext context) {
    final typed = _department.text.trim().toLowerCase();
    final departments = departmentSuggestions
        .where((d) => d.toLowerCase() != typed && (typed.isEmpty || d.toLowerCase().contains(typed)))
        .take(6)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _college,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          maxLength: 200,
          buildCounter: _noCounter,
          onChanged: (v) => widget.onChanged(_details.copyWith(institution: v.trim())),
          decoration: const InputDecoration(
            labelText: 'College or university',
            prefixIcon: Icon(Icons.account_balance_outlined),
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        const _FieldLabel('Degree'),
        ChoiceChipGroup(
          options: degreeOptions,
          selected: _details.degree,
          onChanged: (v) => widget.onChanged(_details.copyWith(degree: v)),
        ),
        const SizedBox(height: AppSpace.lg),
        const _FieldLabel('Academic year'),
        ChoiceChipGroup(
          options: academicYearOptions,
          selected: _details.academicYear,
          onChanged: (v) => widget.onChanged(_details.copyWith(academicYear: v)),
        ),
        const SizedBox(height: AppSpace.lg),
        TextField(
          controller: _department,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          maxLength: 120,
          buildCounter: _noCounter,
          onChanged: (v) {
            widget.onChanged(_details.copyWith(department: v.trim()));
            setState(() {});
          },
          decoration: const InputDecoration(
            labelText: 'Department or branch',
            prefixIcon: Icon(Icons.category_outlined),
          ),
        ),
        if (departments.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in departments)
                CategoryChip(
                  label: d,
                  selected: false,
                  onTap: () {
                    _department.text = d;
                    widget.onChanged(_details.copyWith(department: d));
                    setState(() {});
                  },
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpace.lg),
        SkillInput(
          skills: _details.skills,
          suggestions: skillSuggestions,
          maxSkills: maxSkills,
          maxLength: maxSkillLength,
          onChanged: (skills) => widget.onChanged(_details.copyWith(skills: skills)),
        ),
      ],
    );
  }

  static Widget? _noCounter(BuildContext context,
          {required int currentLength, required bool isFocused, required int? maxLength}) =>
      null;
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: AppText.label.copyWith(fontSize: 14)),
      );
}

/// "Edit profile": the name and the profile form, saved together.
class ProfileEditScreen extends ConsumerStatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  ConsumerState<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends ConsumerState<ProfileEditScreen> {
  late final User _user = ref.read(sessionProvider).user!;
  late final _name = TextEditingController(text: _user.name);
  late ProfileDetails _details = ProfileDetails.of(_user);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter your name.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).updateDetails(name: name, details: _details);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved.')));
      context.pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: appSystemUi,
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit profile'), titleTextStyle: AppText.title),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpace.screen, AppSpace.xs, AppSpace.screen, AppSpace.xxl),
          children: [
            Text('Tell us about your studies. Everything except your name is optional.',
                style: AppText.bodySecondary),
            const SizedBox(height: AppSpace.lg),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Full name',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            ProfileForm(details: _details, onChanged: (d) => setState(() => _details = d)),
          ],
        ),
        bottomNavigationBar: Container(
          padding: EdgeInsets.fromLTRB(
              AppSpace.screen, AppSpace.sm, AppSpace.screen, AppSpace.sm + MediaQuery.paddingOf(context).bottom),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null) ...[
                InlineAlert(message: _error!),
                const SizedBox(height: AppSpace.sm),
              ],
              LoadingButton(label: 'Save profile', loading: _busy, onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }
}
