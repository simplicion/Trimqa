import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'auth_provider.dart';
import 'guided_password_widget.dart';

enum _ResetStep { email, otp, newPassword }

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  _ResetStep _step = _ResetStep.email;
  String? _resetToken;
  bool _busy = false;
  int _resendSec = 0;
  Timer? _resendTimer;
  String? _error;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _email.dispose();
    _otp.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _startCooldown([int seconds = 45]) {
    _resendTimer?.cancel();
    setState(() => _resendSec = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendSec <= 1) {
        t.cancel();
        setState(() => _resendSec = 0);
      } else {
        setState(() => _resendSec--);
      }
    });
  }

  Future<void> _sendCode() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).forgotPassword(_email.text.trim());
      if (!mounted) return;
      _otp.clear();
      _startCooldown();
      setState(() => _step = _ResetStep.otp);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCode() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await ref.read(authRepositoryProvider).verifyResetOtp(
            email: _email.text.trim(),
            otp: _otp.text.trim(),
          );
      if (!mounted) return;
      _resetToken = token;
      setState(() => _step = _ResetStep.newPassword);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveNewPassword() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final token = _resetToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _step = _ResetStep.email;
        _error = 'Reset session expired. Request a new code.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).resetPassword(
            resetToken: token,
            newPassword: _password.text,
          );
      if (!mounted) return;
      showGlobalSuccess('Password updated! Sign in with your new password.');
      context.go('/login');
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reset Password')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_step == _ResetStep.email) ...[
                      Text(
                        'Forgot your password?',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Enter your account email and we will send a 6-digit verification code.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const Key('forgot.email'),
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        onFieldSubmitted: (_) => _sendCode(),
                        decoration: fieldDecoration('Email address', hint: 'you@example.com'),
                        validator: (v) {
                          final s = v?.trim() ?? '';
                          if (s.isEmpty || !s.contains('@')) return 'Enter a valid email address';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('forgot.sendCode'),
                          onPressed: _busy ? null : _sendCode,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Send Reset Code', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ] else if (_step == _ResetStep.otp) ...[
                      Text(
                        'Enter reset code',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'We sent a 6-digit code to ${_email.text.trim()} (if an account exists).',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const Key('forgot.otp'),
                        controller: _otp,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 10),
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onFieldSubmitted: (_) => _verifyCode(),
                        decoration: fieldDecoration('6-digit OTP', hint: '000000'),
                        validator: (v) => (v == null || v.trim().length != 6) ? 'Enter all 6 digits' : null,
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('forgot.verifyOtp'),
                          onPressed: _busy ? null : _verifyCode,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Verify Code', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => setState(() => _step = _ResetStep.email),
                            child: const Text('Change email'),
                          ),
                          TextButton(
                            onPressed: (_resendSec > 0 || _busy) ? null : _sendCode,
                            child: Text(_resendSec > 0 ? 'Resend in ${_resendSec}s' : 'Resend code'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Text(
                        'Set new password',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Choose a strong new password for ${_email.text.trim()}.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 20),
                      GuidedPasswordSection(
                        passwordController: _password,
                        confirmController: _confirm,
                        passwordLabel: 'New password',
                        confirmLabel: 'Confirm new password',
                        onSubmitted: _saveNewPassword,
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('forgot.savePassword'),
                          onPressed: _busy ? null : _saveNewPassword,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Update Password', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],

                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.error.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.error.withValues(alpha: 0.4)),
                        ),
                        child: Text(_error!, style: TextStyle(color: AppTheme.textPrimary, fontSize: 13)),
                      ),
                    ],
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
