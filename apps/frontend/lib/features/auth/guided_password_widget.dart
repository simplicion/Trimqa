import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';

/// Shared guided password composer with live checklist validation (8+ chars, letter, number, match).
class GuidedPasswordSection extends StatefulWidget {
  const GuidedPasswordSection({
    super.key,
    required this.passwordController,
    required this.confirmController,
    this.passwordLabel = 'Create password',
    this.confirmLabel = 'Confirm password',
    this.onSubmitted,
  });

  final TextEditingController passwordController;
  final TextEditingController confirmController;
  final String passwordLabel;
  final String confirmLabel;
  final VoidCallback? onSubmitted;

  static bool isValidPassword(String pw, String confirm) =>
      pw.length >= 8 &&
      RegExp(r'[A-Za-z]').hasMatch(pw) &&
      RegExp(r'[0-9]').hasMatch(pw) &&
      pw == confirm;

  @override
  State<GuidedPasswordSection> createState() => _GuidedPasswordSectionState();
}

class _GuidedPasswordSectionState extends State<GuidedPasswordSection> {
  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  @override
  void initState() {
    super.initState();
    widget.passwordController.addListener(_refresh);
    widget.confirmController.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.passwordController.removeListener(_refresh);
    widget.confirmController.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pw = widget.passwordController.text;
    final confirm = widget.confirmController.text;
    final hasLen = pw.length >= 8;
    final hasLetter = RegExp(r'[A-Za-z]').hasMatch(pw);
    final hasNumber = RegExp(r'[0-9]').hasMatch(pw);
    final matches = pw.isNotEmpty && pw == confirm;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const Key('auth.guidedPassword'),
          controller: widget.passwordController,
          obscureText: _obscurePassword,
          autofillHints: const [AutofillHints.newPassword],
          decoration: fieldDecoration(widget.passwordLabel).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
          validator: (v) {
            final s = v ?? '';
            if (s.length < 8) return 'At least 8 characters required';
            if (!RegExp(r'[A-Za-z]').hasMatch(s)) return 'Include at least 1 letter';
            if (!RegExp(r'[0-9]').hasMatch(s)) return 'Include at least 1 number';
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('auth.guidedPasswordConfirm'),
          controller: widget.confirmController,
          obscureText: _obscureConfirm,
          autofillHints: const [AutofillHints.newPassword],
          onFieldSubmitted: (_) => widget.onSubmitted?.call(),
          decoration: fieldDecoration(widget.confirmLabel).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
              onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
            ),
          ),
          validator: (v) => (v ?? '') != widget.passwordController.text ? 'Passwords do not match' : null,
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _RuleRow(label: 'At least 8 characters', met: hasLen),
              const SizedBox(height: 6),
              _RuleRow(label: 'Contains at least 1 letter (A–Z)', met: hasLetter),
              const SizedBox(height: 6),
              _RuleRow(label: 'Contains at least 1 number (0–9)', met: hasNumber),
              const SizedBox(height: 6),
              _RuleRow(label: 'Passwords match', met: matches),
            ],
          ),
        ),
      ],
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.label, required this.met});
  final String label;
  final bool met;

  @override
  Widget build(BuildContext context) {
    final color = met ? AppTheme.success : AppTheme.textMuted;
    return Row(
      children: [
        Icon(met ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 15, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: met ? AppTheme.textPrimary : AppTheme.textMuted),
          ),
        ),
      ],
    );
  }
}
