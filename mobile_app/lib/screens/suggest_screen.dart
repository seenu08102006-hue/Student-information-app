import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'explore_tab.dart' show discoveryCategories;

/// Students suggest an opportunity; organizers ask to publish directly.
/// Nothing here is published: submissions wait for review, and organizers
/// are verified before they can publish.
class SuggestScreen extends ConsumerStatefulWidget {
  const SuggestScreen({super.key, this.organizer = false, this.category});

  /// Open on the "publish as an organization" form.
  final bool organizer;
  final String? category;

  @override
  ConsumerState<SuggestScreen> createState() => _SuggestScreenState();
}

class _SuggestScreenState extends ConsumerState<SuggestScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _url = TextEditingController();
  final _organizer = TextEditingController();
  final _note = TextEditingController();
  final _org = TextEditingController();
  final _website = TextEditingController();
  final _domain = TextEditingController();
  late String _category = widget.category ?? 'hackathon';
  bool _busy = false;
  String? _message;
  bool _success = false;

  @override
  void dispose() {
    for (final c in [_title, _url, _organizer, _note, _org, _website, _domain]) {
      c.dispose();
    }
    super.dispose();
  }

  static String? _https(String? v) {
    final uri = Uri.tryParse((v ?? '').trim());
    return uri != null && uri.scheme == 'https' && uri.host.contains('.') && uri.userInfo.isEmpty
        ? null
        : 'Use the official https:// link';
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final api = ref.read(apiProvider);
    try {
      if (widget.organizer) {
        final matched = await api.requestPublisher(
          _org.text.trim(),
          _website.text.trim(),
          _domain.text.trim().toLowerCase(),
        );
        _message = matched
            ? 'Request sent. Your email is on that domain, which speeds up verification.'
            : 'Request sent. We will verify the organization before you can publish.';
      } else {
        await api.submitOpportunity({
          'title': _title.text.trim(),
          'url': _url.text.trim(),
          'category': _category,
          'organizer': _organizer.text.trim(),
          'note': _note.text.trim(),
        });
        _message = 'Thanks. It will appear after a review.';
      }
      _success = true;
    } on ApiException catch (e) {
      _message = e.message;
      _success = false;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final organizer = widget.organizer;
    return Scaffold(
      appBar: AppBar(title: Text(organizer ? 'Publish as an organization' : 'Suggest an opportunity')),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(AppSpace.screen),
            children: [
              Text(
                organizer
                    ? 'Verified organizations publish directly: students see new listings within seconds. '
                          'Give the official website and its domain; we verify before enabling publishing.'
                    : 'Share an official opportunity StudentSphere is missing. It is reviewed before it appears.',
                style: AppText.body.copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: AppSpace.lg),
              if (organizer) ...[
                TextFormField(
                  controller: _org,
                  decoration: const InputDecoration(labelText: 'Organization name'),
                  validator: (v) => (v ?? '').trim().length < 2 ? 'Enter the organization' : null,
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _website,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Official website (https://)'),
                  validator: _https,
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _domain,
                  decoration: const InputDecoration(labelText: 'Domain, for example college.edu'),
                  validator: (v) => RegExp(r'^[a-z0-9.-]+\.[a-z]{2,}$').hasMatch((v ?? '').trim().toLowerCase())
                      ? null
                      : 'Enter a domain like college.edu',
                ),
              ] else ...[
                TextFormField(
                  controller: _title,
                  decoration: const InputDecoration(labelText: 'Title'),
                  validator: (v) => (v ?? '').trim().length < 5 ? 'At least 5 characters' : null,
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Official link (https://)'),
                  validator: _https,
                ),
                const SizedBox(height: AppSpace.md),
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    for (final c in discoveryCategories.where((c) => c.key != null))
                      DropdownMenuItem(value: c.key, child: Text(c.label)),
                  ],
                  onChanged: (v) => setState(() => _category = v ?? _category),
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _organizer,
                  decoration: const InputDecoration(labelText: 'Organizer (optional)'),
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _note,
                  maxLines: 3,
                  maxLength: 1000,
                  decoration: const InputDecoration(labelText: 'Anything reviewers should know (optional)'),
                ),
              ],
              if (_message != null) ...[
                const SizedBox(height: AppSpace.md),
                InlineAlert(
                  message: _message!,
                  kind: _success ? AlertKind.success : AlertKind.error,
                ),
              ],
              const SizedBox(height: AppSpace.lg),
              LoadingButton(
                label: organizer ? 'Request verification' : 'Send for review',
                loading: _busy,
                onPressed: _success ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
