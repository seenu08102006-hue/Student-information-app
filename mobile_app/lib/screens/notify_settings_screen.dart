import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// How often StudentSphere notifies, and when to stay quiet. Free for all.
class NotifySettingsScreen extends ConsumerStatefulWidget {
  const NotifySettingsScreen({super.key});

  @override
  ConsumerState<NotifySettingsScreen> createState() =>
      _NotifySettingsScreenState();
}

class _NotifySettingsScreenState extends ConsumerState<NotifySettingsScreen> {
  static const _choices = [
    (
      'immediate',
      'As they happen',
      'Matching opportunities as soon as they are found',
    ),
    ('daily', 'Daily digest', 'One summary each morning at 8:00'),
    ('weekly', 'Weekly digest', 'One summary on Monday at 8:00'),
    ('off', 'Off', 'No opportunity notifications'),
  ];

  String _frequency = 'immediate';
  bool _quiet = false;
  int _quietStart = 22;
  int _quietEnd = 7;
  // How and where the student can take part: 'online' / 'offline' (none =
  // both), and up to five places for in-person items (none = anywhere).
  final Set<String> _modes = {};
  final List<String> _places = [];
  final _placeInput = TextEditingController();
  String? _placeError;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await ref.read(apiProvider).notifySettings();
      _frequency = '${s['frequency'] ?? 'immediate'}';
      _quiet = s['quiet_start'] != null;
      _quietStart = (s['quiet_start'] as num?)?.toInt() ?? 22;
      _quietEnd = (s['quiet_end'] as num?)?.toInt() ?? 7;
      _modes
        ..clear()
        ..addAll([for (final m in (s['modes'] as List? ?? const [])) '$m']);
      _places
        ..clear()
        ..addAll([for (final p in (s['places'] as List? ?? const [])) '$p']);
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).setNotifySettings({
        'frequency': _frequency,
        'quiet_start': _quiet ? _quietStart : null,
        'quiet_end': _quiet ? _quietEnd : null,
        'modes': _modes.toList()..sort(),
        'places': _places,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Notification settings saved')),
        );
      }
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  void dispose() {
    _placeInput.dispose();
    super.dispose();
  }

  static final _placePattern = RegExp(r"^\p{L}[\p{L} .'-]{1,59}$", unicode: true);

  void _addPlace() {
    final place = _placeInput.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    String? error;
    if (place.isEmpty) return;
    if (!_placePattern.hasMatch(place)) {
      error = 'Use a city, district or state name (letters only).';
    } else if (_places.any((p) => p.toLowerCase() == place.toLowerCase())) {
      error = 'Already added.';
    } else if (_places.length >= 5) {
      error = 'At most five places.';
    }
    setState(() {
      _placeError = error;
      if (error == null) {
        _places.add(place);
        _placeInput.clear();
      }
    });
  }

  Widget _whereSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Where you can take part', style: AppText.title),
          const SizedBox(height: AppSpace.xs),
          Text(
            'Leave both unselected to hear about both.',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            children: [
              for (final (key, label) in const [('online', 'Online'), ('offline', 'In person')])
                FilterChip(
                  label: Text(label),
                  selected: _modes.contains(key),
                  onSelected: (on) => setState(() => on ? _modes.add(key) : _modes.remove(key)),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Text('Places for in-person items', style: AppText.body),
          if (_places.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.xs,
              children: [
                for (final place in _places)
                  InputChip(
                    label: Text(place),
                    onDeleted: () => setState(() => _places.remove(place)),
                    deleteButtonTooltipMessage: 'Remove $place',
                  ),
              ],
            ),
          ],
          if (_places.length < 5)
            TextField(
              controller: _placeInput,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _addPlace(),
              decoration: InputDecoration(
                hintText: 'Add a city or state, e.g. Hyderabad',
                errorText: _placeError,
                suffixIcon: IconButton(
                  tooltip: 'Add place',
                  icon: const Icon(Icons.add),
                  onPressed: _addPlace,
                ),
              ),
            ),
          const SizedBox(height: AppSpace.xs),
          Text(
            'In-person items are sent only if they are in one of these places; with none, from anywhere. '
            'Online items, and items that do not say how or where they happen, are always sent.',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
        ],
      );

  String _hour(int h) => '${h.toString().padLeft(2, '0')}:00';

  Widget _hourPicker(String label, int value, ValueChanged<int> onChanged) =>
      Row(
        children: [
          Expanded(child: Text(label, style: AppText.body)),
          DropdownButton<int>(
            value: value,
            items: [
              for (var h = 0; h < 24; h++)
                DropdownMenuItem(value: h, child: Text(_hour(h))),
            ],
            onChanged: (v) => setState(() => onChanged(v ?? value)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notification settings')),
      body: _loading
          ? const LoadingView()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpace.screen),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('How often', style: AppText.title),
                  const SizedBox(height: AppSpace.sm),
                  RadioGroup<String>(
                    groupValue: _frequency,
                    onChanged: (v) =>
                        setState(() => _frequency = v ?? _frequency),
                    child: Column(
                      children: [
                        for (final (key, title, subtitle) in _choices)
                          RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            value: key,
                            title: Text(title),
                            subtitle: Text(subtitle),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Quiet hours'),
                    subtitle: const Text(
                      'Hold notifications overnight and send them after',
                    ),
                    value: _quiet,
                    onChanged: _frequency == 'off'
                        ? null
                        : (v) => setState(() => _quiet = v),
                  ),
                  if (_quiet && _frequency != 'off') ...[
                    _hourPicker('From', _quietStart, (v) => _quietStart = v),
                    _hourPicker('Until', _quietEnd, (v) => _quietEnd = v),
                  ],
                  const SizedBox(height: AppSpace.lg),
                  _whereSection(),
                  const SizedBox(height: AppSpace.md),
                  Text(
                    'Android decides exactly when background checks run, so a notification can arrive a '
                    'few minutes late. Deadline extensions and cancellations of saved items are always included.',
                    style: AppText.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: AppSpace.md),
                    InlineAlert(message: _error!),
                  ],
                  const SizedBox(height: AppSpace.lg),
                  LoadingButton(
                    label: 'Save',
                    loading: _saving,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
    );
  }
}
