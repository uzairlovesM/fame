import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Hardened Firebase Auth wrapper supporting Google Sign-In, Email/Password,
/// Guest (anonymous) sign-in, anti-enumeration error mapping, progressive
/// brute-force cooldown, and RS256 ID token delivery for Fame's Worker proxy.
class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  static const int _maxFailuresBeforeLock = 5;
  final GoogleSignIn _googleSignIn =
      GoogleSignIn(scopes: const <String>['email', 'profile']);

  bool _initialized = false;
  int _failedAttempts = 0;
  DateTime? _lockUntil;

  bool get isAvailable => _initialized && Firebase.apps.isNotEmpty;

  User? get currentUser {
    if (!isAvailable) return null;
    return FirebaseAuth.instance.currentUser;
  }

  Stream<User?> get authStateChanges {
    if (!isAvailable) return const Stream<User?>.empty();
    return FirebaseAuth.instance.authStateChanges();
  }

  int get remainingLockSeconds {
    final until = _lockUntil;
    if (until == null) return 0;
    final diff = until.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  /// Password strength check for account registration (8+ chars, upper, lower, digit).
  static bool isPasswordStrong(String password) {
    if (password.length < 8) return false;
    final hasUpper = RegExp(r'[A-Z]').hasMatch(password);
    final hasLower = RegExp(r'[a-z]').hasMatch(password);
    final hasDigit = RegExp(r'\d').hasMatch(password);
    return hasUpper && hasLower && hasDigit;
  }

  /// Maps raw auth errors to generic messages to prevent account enumeration.
  static String genericAuthErrorMessage(Object error) {
    if (error is FirebaseAuthException) {
      return switch (error.code) {
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' ||
        'invalid-email' =>
          'Invalid email or password.',
        'email-already-in-use' =>
          'Unable to create account with those details. Try signing in or resetting your password.',
        'too-many-requests' =>
          'Too many attempts. Please wait a few minutes and try again.',
        'network-request-failed' =>
          'Network error. Check your internet connection.',
        'weak-password' =>
          'Use at least 8 characters with uppercase, lowercase, and a number.',
        'account-exists-with-different-credential' =>
          'An account already exists with this email using a different sign-in method.',
        _ => 'Authentication failed. Please try again.',
      };
    }
    return 'Authentication failed. Please try again.';
  }

  void _recordFailure() {
    _failedAttempts++;
    if (_failedAttempts >= _maxFailuresBeforeLock) {
      final multiplier = (_failedAttempts - _maxFailuresBeforeLock + 1).clamp(1, 6);
      _lockUntil = DateTime.now().add(Duration(seconds: 15 * multiplier));
    }
  }

  void _resetFailures() {
    _failedAttempts = 0;
    _lockUntil = null;
  }

  /// Initializes Firebase safely without crashing local tests or builds
  /// where `google-services.json` is not present.
  Future<void> initializeSafely() async {
    if (_initialized) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _initialized = true;
    } on Object catch (_) {
      _initialized = false;
    }
  }

  Future<UserCredential?> signInWithGoogle() async {
    if (!isAvailable) return null;
    if (remainingLockSeconds > 0) {
      throw StateError('Please wait ${remainingLockSeconds}s before trying again.');
    }
    final googleUser = await _googleSignIn.signIn();
    if (googleUser == null) return null;
    final googleAuth = await googleUser.authentication;
    final credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    final result = await FirebaseAuth.instance.signInWithCredential(credential);
    _resetFailures();
    return result;
  }

  Future<UserCredential?> signInAnonymously() async {
    if (!isAvailable) return null;
    final result = await FirebaseAuth.instance.signInAnonymously();
    _resetFailures();
    return result;
  }

  Future<UserCredential?> signInWithEmail(String email, String password) async {
    if (!isAvailable) return null;
    if (remainingLockSeconds > 0) {
      throw StateError('Please wait ${remainingLockSeconds}s before trying again.');
    }
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      _resetFailures();
      return result;
    } on Object {
      _recordFailure();
      rethrow;
    }
  }

  Future<UserCredential?> createAccountWithEmail(
    String email,
    String password,
  ) async {
    if (!isAvailable) return null;
    if (!isPasswordStrong(password)) {
      throw FirebaseAuthException(code: 'weak-password');
    }
    final result = await FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    _resetFailures();
    return result;
  }

  /// Sends a password reset email without revealing whether the account exists.
  Future<void> sendPasswordReset(String email) async {
    if (!isAvailable) return;
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
    } on Object catch (_) {
      // Intentionally swallow to prevent email/account enumeration.
    }
  }

  Future<String?> getIdToken({bool forceRefresh = false}) async {
    final user = currentUser;
    if (user == null) return null;
    try {
      return await user.getIdToken(forceRefresh);
    } on Object catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    if (!isAvailable) return;
    try {
      await _googleSignIn.signOut();
    } on Object catch (_) {}
    await FirebaseAuth.instance.signOut();
  }
}
