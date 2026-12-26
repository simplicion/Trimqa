import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'auth_provider.dart';
import 'auth_repository.dart';
import 'google_auth_helper.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.initialNotice, this.initialEmail});

  final String? initialNotice;
  final String? initialEmail;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _email;
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  bool _googleBusy = false;
  String? _error;
  String? _notice;
  StreamSubscription? _oauthSub;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: widget.initialEmail ?? '');
    _notice = widget.initialNotice;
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
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submitEmailLogin() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final res = await ref.read(sessionProvider.notifier).login(
            email: _email.text.trim(),
            password: _password.text,
          );
      if (!mounted) return;
      if (res is LoginPasswordSetupRequired) {
        setState(() => _error = res.message);
      } else if (res is LoginOnboardingRequired) {
        setState(() => _error = res.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleGoogle() async {
    setState(() {
      _googleBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final completedSync = await startDirectGoogleAuth(ref);
      if (completedSync && mounted) {
        setState(() => _googleBusy = false);
      } else if (mounted) {
        // Browser OAuth launched; release spinner gracefully after handoff so user isn't stuck if they minimize browser.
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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 76,
                        height: 76,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.14),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/logo/brand_favicon_transparent.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Welcome to Trimqa',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Sign in to manage your AI videos & social channels',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 28),

                    // Direct Google Sign-In / Sign-Up
                    SizedBox(
                      height: 50,
                      child: OutlinedButton.icon(
                        key: const Key('login.google'),
                        onPressed: anyBusy ? null : _handleGoogle,
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppTheme.surfaceElevated,
                          side: BorderSide(color: AppTheme.border, width: 1.3),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: _googleBusy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const _GoogleGMark(),
                        label: Text(
                          _googleBusy ? 'Connecting with Google...' : 'Continue with Google',
                          style: TextStyle(
                            color: AppTheme.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    Row(
                      children: [
                        Expanded(child: Divider(color: AppTheme.border)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'or sign in with email',
                            style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                          ),
                        ),
                        Expanded(child: Divider(color: AppTheme.border)),
                      ],
                    ),
                    const SizedBox(height: 20),

                    TextFormField(
                      key: const Key('login.email'),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      textInputAction: TextInputAction.next,
                      decoration: fieldDecoration('Email address', hint: 'you@example.com'),
                      validator: (v) {
                        final s = v?.trim() ?? '';
                        if (s.isEmpty || !s.contains('@')) return 'Enter a valid email address';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      key: const Key('login.password'),
                      controller: _password,
                      obscureText: _obscure,
                      autofillHints: const [AutofillHints.password],
                      onFieldSubmitted: (_) => _submitEmailLogin(),
                      decoration: fieldDecoration('Password').copyWith(
                        suffixIcon: IconButton(
                          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
                    ),

                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: const Key('login.forgotPassword'),
                        onPressed: anyBusy ? null : () => context.push('/forgot-password'),
                        child: const Text('Forgot password?', style: TextStyle(fontSize: 13)),
                      ),
                    ),
                    const SizedBox(height: 6),

                    SizedBox(
                      height: 50,
                      child: FilledButton(
                        key: const Key('login.submit'),
                        onPressed: anyBusy ? null : _submitEmailLogin,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Text('Sign In', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      ),
                    ),

                    if (_error != null) _StatusBanner(text: _error!, color: AppTheme.error, icon: Icons.error_outline_rounded),
                    if (_notice != null) _StatusBanner(text: _notice!, color: AppTheme.success, icon: Icons.check_circle_outline_rounded),

                    const SizedBox(height: 22),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('New to Trimqa?', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5)),
                        TextButton(
                          key: const Key('login.createAccount'),
                          onPressed: anyBusy ? null : () => context.push('/signup'),
                          child: const Text('Create account', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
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

class _GoogleGMark extends StatelessWidget {
  const _GoogleGMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: const Text(
        'G',
        style: TextStyle(
          color: Color(0xFF4285F4),
          fontWeight: FontWeight.w900,
          fontSize: 14,
          height: 1,
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.text, required this.color, required this.icon});
  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(color: AppTheme.textPrimary, fontSize: 13))),
          ],
        ),
      );
}
