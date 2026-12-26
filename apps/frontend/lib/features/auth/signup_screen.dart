import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'auth_provider.dart';
import 'google_auth_helper.dart';
import 'guided_password_widget.dart';

enum _SignupStep { email, otp, password }

class SignupFlowScreen extends ConsumerStatefulWidget {
  const SignupFlowScreen({super.key});

  @override
  ConsumerState<SignupFlowScreen> createState() => _SignupFlowScreenState();
}

class _SignupFlowScreenState extends ConsumerState<SignupFlowScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  _SignupStep _step = _SignupStep.email;
  String? _signupToken;
  bool _busy = false;
  bool _googleBusy = false;
  int _resendSec = 0;
  Timer? _resendTimer;
  StreamSubscription? _oauthSub;
  String? _error;

  @override
  void initState() {
    super.initState();
    _oauthSub = ref.read(deepLinksProvider).oauthCallbacks.listen((cb) async {
      if (!mounted) return;
      if (cb.googleAuthError != null && cb.googleAuthError!.isNotEmpty) {
        setState(() {
          _googleBusy = false;
          _error = cb.googleAuthError;
        });
        return;
      }
      final code = cb.googleAuthCode;
      if (code != null && code.isNotEmpty) {
        setState(() {
          _googleBusy = true;
          _error = null;
        });
        try {
          await ref.read(sessionProvider.notifier).exchangeGoogleAuthCode(code);
        } catch (e) {
          if (mounted) setState(() => _error = errorText(e));
        } finally {
          if (mounted) setState(() => _googleBusy = false);
        }
      }
    });
  }

  @override
  void dispose() {
    _oauthSub?.cancel();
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

  Future<void> _sendOtp() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).sendSignupOtp(_email.text.trim());
      if (!mounted) return;
      _otp.clear();
      _startCooldown();
      setState(() => _step = _SignupStep.otp);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendOtp() async {
    if (_resendSec > 0 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).sendSignupOtp(_email.text.trim());
      if (!mounted) return;
      _startCooldown();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await ref.read(authRepositoryProvider).verifySignupOtp(
            email: _email.text.trim(),
            otp: _otp.text.trim(),
          );
      if (!mounted) return;
      _signupToken = token;
      setState(() => _step = _SignupStep.password);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _completeSignup() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final token = _signupToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _step = _SignupStep.email;
        _error = 'Please verify your email first.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).completeEmailSignup(
            signupToken: token,
            password: _password.text,
          );
      // AppRouter redirects automatically to /onboarding (or /home)
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleGoogleSignup() async {
    setState(() {
      _googleBusy = true;
      _error = null;
    });
    try {
      final completedSync = await startDirectGoogleAuth(ref);
      if (completedSync && mounted) {
        setState(() => _googleBusy = false);
      } else if (mounted) {
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) setState(() => _googleBusy = false);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _googleBusy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final anyBusy = _busy || _googleBusy;
    final stepNum = switch (_step) {
      _SignupStep.email => 1,
      _SignupStep.otp => 2,
      _SignupStep.password => 3,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Account'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: anyBusy
              ? null
              : () {
                  if (_step == _SignupStep.otp) {
                    setState(() => _step = _SignupStep.email);
                  } else if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/login');
                  }
                },
        ),
      ),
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
                    Row(
                      children: [
                        Text(
                          'Step $stepNum of 3',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primary),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: stepNum / 3.0,
                              minHeight: 5,
                              backgroundColor: AppTheme.border,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    if (_step == _SignupStep.email) ...[
                      Text(
                        'Sign up with Google or Email',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'We\'ll verify your email with a 6-digit code before setting your password.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 22),

                      SizedBox(
                        height: 50,
                        child: OutlinedButton.icon(
                          key: const Key('signup.google'),
                          onPressed: anyBusy ? null : _handleGoogleSignup,
                          style: OutlinedButton.styleFrom(
                            backgroundColor: AppTheme.surfaceElevated,
                            side: BorderSide(color: AppTheme.border, width: 1.3),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: _googleBusy
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.g_mobiledata_rounded, size: 28, color: Color(0xFF4285F4)),
                          label: Text(
                            _googleBusy ? 'Connecting Google...' : 'Sign up with Google',
                            style: TextStyle(color: AppTheme.textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(child: Divider(color: AppTheme.border)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text('or continue with email', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                          ),
                          Expanded(child: Divider(color: AppTheme.border)),
                        ],
                      ),
                      const SizedBox(height: 18),

                      TextFormField(
                        key: const Key('signup.email'),
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        onFieldSubmitted: (_) => _sendOtp(),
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
                          key: const Key('signup.sendOtp'),
                          onPressed: anyBusy ? null : _sendOtp,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Send Verification Code', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ] else if (_step == _SignupStep.otp) ...[
                      Text(
                        'Verify your email',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Enter the 6-digit code sent to ${_email.text.trim()}',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 22),

                      TextFormField(
                        key: const Key('signup.otp'),
                        controller: _otp,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 10),
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onFieldSubmitted: (_) => _verifyOtp(),
                        decoration: fieldDecoration('6-digit OTP', hint: '000000'),
                        validator: (v) => (v == null || v.trim().length != 6) ? 'Enter all 6 digits' : null,
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('signup.verifyOtp'),
                          onPressed: anyBusy ? null : _verifyOtp,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Verify Email', style: TextStyle(fontWeight: FontWeight.w700)),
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
                            onPressed: anyBusy ? null : () => setState(() => _step = _SignupStep.email),
                            child: const Text('Change email'),
                          ),
                          TextButton(
                            key: const Key('signup.resendOtp'),
                            onPressed: (_resendSec > 0 || anyBusy) ? null : _resendOtp,
                            child: Text(_resendSec > 0 ? 'Resend in ${_resendSec}s' : 'Resend code'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Text(
                        'Create a strong password',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your email ${_email.text.trim()} is verified. Set your password to continue to setup.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                      ),
                      const SizedBox(height: 20),

                      GuidedPasswordSection(
                        passwordController: _password,
                        confirmController: _confirm,
                        onSubmitted: _completeSignup,
                      ),
                      const SizedBox(height: 18),

                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('signup.complete'),
                          onPressed: anyBusy ? null : _completeSignup,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Continue to Setup', style: TextStyle(fontWeight: FontWeight.w700)),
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
