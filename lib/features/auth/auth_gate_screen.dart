import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/config/remote_config_service.dart';
import '../../core/theme/fame_theme.dart';

/// Cinematic auth guard; protected app content is unavailable until Firebase initializes and a user signs in.
/// Supports Google Sign-In, Email/Password (strength + reset), and Guest mode.
class AuthGateScreen extends StatefulWidget {
  const AuthGateScreen({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  State<AuthGateScreen> createState() => _AuthGateScreenState();
}

class _AuthGateScreenState extends State<AuthGateScreen> {
  bool _retrying = false;

  Future<void> _retryFirebase() async {
    setState(() => _retrying = true);
    await AuthService.instance.initializeSafely();
    if (mounted) setState(() => _retrying = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService.instance.isAvailable) {
      return Scaffold(
        backgroundColor: FameTheme.bg,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline_rounded, size: 42, color: FameTheme.accentCyan),
                const SizedBox(height: 16),
                const Text('Authentication unavailable', style: TextStyle(color: FameTheme.ink, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text('Fame cannot start a protected session until Firebase Authentication is configured and reachable.', textAlign: TextAlign.center, style: TextStyle(color: FameTheme.muted)),
                if (AuthService.instance.initializationError != null) ...[
                  const SizedBox(height: 12),
                  Text(AuthService.instance.initializationError!, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: FameTheme.muted, fontSize: 10)),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _retrying ? null : _retryFirebase,
                  child: _retrying ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Retry Firebase'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return StreamBuilder<User?>(
      stream: AuthService.instance.authStateChanges,
      initialData: AuthService.instance.currentUser,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(body: Center(child: Text('Authentication state unavailable. Please restart and retry.')));
        }
        if (snapshot.connectionState == ConnectionState.waiting && snapshot.data == null) {
          return const Scaffold(backgroundColor: FameTheme.bg, body: Center(child: CircularProgressIndicator()));
        }
        return snapshot.data != null ? widget.child : const _FameSignInView();
      },
    );
  }
}

class _FameSignInView extends StatefulWidget {
  const _FameSignInView();

  @override
  State<_FameSignInView> createState() => _FameSignInViewState();
}

class _FameSignInViewState extends State<_FameSignInView> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _isRegister = false;
  bool _obscurePassword = true;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitGoogle() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await AuthService.instance.signInWithGoogle();
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = AuthService.genericAuthErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitEmail() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Please enter a valid email address.');
      return;
    }
    if (_isRegister && !AuthService.isPasswordStrong(pass)) {
      setState(() {
        _error = 'Use at least 8 characters with uppercase, lowercase, and a number.';
      });
      return;
    }
    if (!_isRegister && pass.length < 6) {
      setState(() => _error = 'Invalid email or password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      if (_isRegister) {
        await AuthService.instance.createAccountWithEmail(email, pass);
      } else {
        await AuthService.instance.signInWithEmail(email, pass);
      }
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = AuthService.genericAuthErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendReset() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter your email address first to reset password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    await AuthService.instance.sendPasswordReset(email);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _info = 'If an account matches that email, a reset link has been sent.';
    });
  }

  Future<void> _continueAsGuest() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await AuthService.instance.signInAnonymously();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = AuthService.genericAuthErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _inputDecoration(String label, {String? helper, Widget? suffix}) {
    return InputDecoration(
      labelText: label,
      helperText: helper,
      filled: true,
      fillColor: FameTheme.surfaceAlt.withValues(alpha: 0.72),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: FameTheme.accentCyan, width: 1.4),
      ),
      suffixIcon: suffix,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FameTheme.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.7),
                radius: 1.25,
                colors: [
                  Color(0x558B6CFF),
                  Color(0x224CD4E8),
                  FameTheme.bg,
                ],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 78,
                        height: 78,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: FameTheme.accentCyan.withValues(alpha: 0.7),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: FameTheme.accentViolet.withValues(alpha: 0.45),
                              blurRadius: 24,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            'assets/icon/app_icon.jpg',
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.graphic_eq_rounded,
                              color: FameTheme.accentCyan,
                              size: 36,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'FAME',
                        style: TextStyle(
                          color: FameTheme.ink,
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Real-time multilingual AI voice companions',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: FameTheme.muted, fontSize: 13),
                      ),
                      const SizedBox(height: 22),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: FameTheme.surface.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 48,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF14161F),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _busy ? null : _submitGoogle,
                                icon: _busy
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.g_mobiledata_rounded, size: 26),
                                label: const Text(
                                  'Continue with Google',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: Divider(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 10),
                                  child: Text(
                                    'OR EMAIL',
                                    style: TextStyle(
                                      color: FameTheme.muted,
                                      fontSize: 10,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Divider(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _emailCtrl,
                              keyboardType: TextInputType.emailAddress,
                              autocorrect: false,
                              autofillHints: const <String>[AutofillHints.email],
                              decoration: _inputDecoration('Email'),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _passCtrl,
                              obscureText: _obscurePassword,
                              enableSuggestions: false,
                              autocorrect: false,
                              decoration: _inputDecoration(
                                'Password',
                                helper: _isRegister
                                    ? '8+ chars, uppercase, lowercase & number'
                                    : null,
                                suffix: IconButton(
                                  onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  ),
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    color: FameTheme.muted,
                                  ),
                                ),
                              ),
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: FameTheme.danger.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: FameTheme.danger,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                            if (_info != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: FameTheme.success.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _info!,
                                  style: const TextStyle(
                                    color: FameTheme.success,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            SizedBox(
                              height: 46,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: FameTheme.accentViolet,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _busy ? null : _submitEmail,
                                child: Text(
                                  _isRegister ? 'Create Account' : 'Sign In',
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => setState(() {
                                            _isRegister = !_isRegister;
                                            _error = null;
                                            _info = null;
                                          }),
                                  child: Text(
                                    _isRegister ? 'Have account? Sign In' : 'Create account',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                if (!_isRegister)
                                  TextButton(
                                    onPressed: _busy ? null : _sendReset,
                                    child: const Text(
                                      'Forgot password?',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            if (RemoteConfigService.instance.current.enableGuestLogin)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: FameTheme.accentCyan,
                                  side: BorderSide(
                                    color: FameTheme.accentCyan.withValues(alpha: 0.45),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _busy ? null : _continueAsGuest,
                                icon: const Icon(Icons.person_outline_rounded, size: 18),
                                label: const Text('Continue as Guest'),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Audio is processed only during active calls. Never share passwords, IDs, or bank details.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: FameTheme.muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
