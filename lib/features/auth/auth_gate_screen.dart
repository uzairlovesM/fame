import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/theme/fame_theme.dart';

/// Auth guard shown after the intro when Firebase is configured.
/// Supports Google Sign-In, Email/Password (with strength & reset), and Guest mode.
class AuthGateScreen extends StatelessWidget {
  const AuthGateScreen({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!AuthService.instance.isAvailable) {
      return child;
    }
    return StreamBuilder<User?>(
      stream: AuthService.instance.authStateChanges,
      initialData: AuthService.instance.currentUser,
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          return child;
        }
        return const _FameSignInView();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FameTheme.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.graphic_eq_rounded,
                        color: FameTheme.accentCyan,
                        size: 38,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Welcome to Fame',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: FameTheme.ink,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Sign in securely to start real-time AI voice calls.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: FameTheme.muted, fontSize: 12),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _busy ? null : _submitGoogle,
                        icon: const Icon(Icons.account_circle_outlined),
                        label: const Text('Continue with Google'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        autofillHints: const <String>[AutofillHints.email],
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePassword,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          helperText: _isRegister
                              ? '8+ chars, uppercase, lowercase & number'
                              : null,
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          style: const TextStyle(color: FameTheme.danger, fontSize: 12),
                        ),
                      ],
                      if (_info != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _info!,
                          style: const TextStyle(color: FameTheme.success, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: _busy ? null : _submitEmail,
                        child: Text(_isRegister ? 'Create Account' : 'Sign In with Email'),
                      ),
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
                              _isRegister ? 'Have account? Sign In' : 'Register',
                            ),
                          ),
                          if (!_isRegister)
                            TextButton(
                              onPressed: _busy ? null : _sendReset,
                              child: const Text('Forgot password?'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      TextButton.icon(
                        onPressed: _busy ? null : _continueAsGuest,
                        icon: const Icon(Icons.person_outline_rounded),
                        label: const Text('Continue as Guest'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
