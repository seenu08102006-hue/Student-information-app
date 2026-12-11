import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/theme.dart';

/// Asks for an emailed code (and optionally a new password).
///
/// Codes are 6 to 10 digits: the StudentPulse server sends 6, and Supabase
/// sends whatever the project's "Email OTP length" is (6 to 10, 8 by default
/// on new projects).
///
/// [onSubmit] checks the input with the server and returns null when it is
/// accepted, or a message to show. [onResend] asks for a fresh code and
/// returns null on success, or a message. The dialog closes only on success
/// and then returns the accepted code; Cancel returns null.
class CodeDialog extends StatefulWidget {
  const CodeDialog({
    super.key,
    required this.title,
    required this.message,
    required this.onSubmit,
    required this.onResend,
    this.askNewPassword = false,
    this.submitLabel = 'Verify',
  });

  final String title;
  final String message;
  final Future<String?> Function(String code, String newPassword) onSubmit;
  final Future<String?> Function() onResend;
  final bool askNewPassword;
  final String submitLabel;

  @override
  State<CodeDialog> createState() => _CodeDialogState();
}

/// Shortest and longest emailed code the dialog accepts.
const minCodeLength = 6;
const maxCodeLength = 10;

class _CodeDialogState extends State<CodeDialog> {
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  /// An old error is misleading once the student starts typing again.
  void _clearMessages() {
    if (_error != null || _info != null) {
      setState(() {
        _error = null;
        _info = null;
      });
    }
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (code.length < minCodeLength || code.length > maxCodeLength) {
      setState(() => _error = 'Enter the whole code from the email.');
      return;
    }
    if (widget.askNewPassword && _password.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters for the new password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final problem = await widget.onSubmit(code, _password.text);
    if (!mounted) return;
    if (problem == null) {
      Navigator.pop(context, code);
    } else {
      setState(() {
        _busy = false;
        _error = problem;
      });
    }
  }

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final problem = await widget.onResend();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (problem == null) {
        _info = 'A new code is on its way.';
        _code.clear();
      } else {
        _error = problem;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            const SizedBox(height: 14),
            TextField(
              key: const Key('code-field'),
              controller: _code,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: maxCodeLength,
              autofocus: true,
              enabled: !_busy,
              textInputAction: widget.askNewPassword
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: widget.askNewPassword ? null : (_) => _submit(),
              onChanged: (_) => _clearMessages(),
              decoration: const InputDecoration(labelText: 'Code from the email'),
            ),
            if (widget.askNewPassword) ...[
              const SizedBox(height: 6),
              TextField(
                key: const Key('new-password-field'),
                controller: _password,
                obscureText: _obscure,
                enabled: !_busy,
                onSubmitted: (_) => _submit(),
                onChanged: (_) => _clearMessages(),
                decoration: InputDecoration(
                  labelText: 'New password',
                  helperText: 'At least 8 characters',
                  suffixIcon: IconButton(
                    icon: Icon(_obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!,
                  style: const TextStyle(color: AppColors.danger, fontSize: 13)),
            ],
            if (_info != null) ...[
              const SizedBox(height: 10),
              Text(_info!,
                  style:
                      const TextStyle(color: AppColors.textMuted, fontSize: 13)),
            ],
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _busy ? null : _resend,
                child: const Text('Send a new code'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : Text(widget.submitLabel),
        ),
      ],
    );
  }
}
