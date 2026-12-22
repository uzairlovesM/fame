import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Single Firebase identity boundary for guest, Google, and email accounts.
class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  static const int _maxFailuresBeforeLock = 5;
  final GoogleSignIn _googleSignIn =
      GoogleSignIn(scopes: const <String>['email', 'profile']);

  bool _initialized = false;
  String? _initializationError;
  int _failedAttempts = 0;
  DateTime? _lockUntil;

  bool get isAvailable => _initialized && Firebase.apps.isNotEmpty;
  String? get initializationError => _initializationError;

  User? get currentUser => isAvailable ? FirebaseAuth.instance.currentUser : null;

  String requireCurrentUid() {
    final user = currentUser;
    if (user == null) throw StateError('A Firebase-authenticated user is required.');
    return user.uid;
  }

  Stream<User?> get authStateChanges => isAvailable
      ? FirebaseAuth.instance.authStateChanges()
      : const Stream<User?>.empty();

  int get remainingLockSeconds {
    final until = _lockUntil;
    if (until == null) return 0;
    final diff = until.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  static bool isPasswordStrong(String password) {
    if (password.length < 8) return false;
    return RegExp(r'[A-Z]').hasMatch(password) &&
        RegExp(r'[a-z]').hasMatch(password) &&
        RegExp(r'\d').hasMatch(password);
  }

  static String genericAuthErrorMessage(Object error) {
    if (error is FirebaseAuthException) {
      return switch (error.code) {
        'user-not-found' || 'wrong-password' || 'invalid-credential' || 'invalid-email' =>
          'Invalid email or password.',
        'email-already-in-use' || 'credential-already-in-use' ||
        'account-exists-with-different-credential' =>
          'These sign-in details are already linked to another account. Sign in to that account separately; guest data will not be merged.',
        'too-many-requests' =>
          'Too many attempts. Please wait a few minutes and try again.',
        'network-request-failed' =>
          'Network error. Check your internet connection.',
        'weak-password' =>
          'Use at least 8 characters with uppercase, lowercase, and a number.',
        _ => 'Authentication failed. Please try again.',
      };
    }
    return 'Authentication failed. Please try again.';
  }

  void _ensureAvailable() {
    if (!isAvailable) {
      throw StateError(_initializationError ?? 'Firebase Authentication is unavailable.');
    }
  }

  void _checkCooldown() {
    if (remainingLockSeconds > 0) {
      throw StateError('Please wait ${remainingLockSeconds}s before trying again.');
    }
  }

  void _recordFailure() {
    _failedAttempts++;
    if (_failedAttempts >= _maxFailuresBeforeLock) {
      final multiplier = (_failedAttempts - _maxFailuresBeforeLock + 1).clamp(1, 6).toInt();
      _lockUntil = DateTime.now().add(Duration(seconds: 15 * multiplier));
    }
  }

  void _resetFailures() {
    _failedAttempts = 0;
    _lockUntil = null;
  }

  Future<void> initializeSafely() async {
    _initialized = false;
    _initializationError = null;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      _initialized = Firebase.apps.isNotEmpty;
      if (!_initialized) throw StateError('Firebase initialization returned no app.');
    } on Object catch (error) {
      _initialized = false;
      _initializationError = error.toString();
    }
  }

  Future<UserCredential> signInAnonymously() async {
    _ensureAvailable();
    final result = await FirebaseAuth.instance.signInAnonymously();
    _resetFailures();
    return result;
  }

  Future<UserCredential?> signInWithGoogle() async {
    _ensureAvailable();
    _checkCooldown();
    try {
      final googleUser = await _googleSignIn.signIn();
      if (googleUser == null) return null;
      final googleAuth = await googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      final current = FirebaseAuth.instance.currentUser;
      final result = current?.isAnonymous == true
          ? await current!.linkWithCredential(credential)
          : await FirebaseAuth.instance.signInWithCredential(credential);
      _resetFailures();
      return result;
    } on FirebaseAuthException {
      _recordFailure();
      rethrow;
    }
  }

  Future<UserCredential> signInWithEmail(String email, String password) async {
    _ensureAvailable();
    _checkCooldown();
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      _resetFailures();
      return result;
    } on FirebaseAuthException {
      _recordFailure();
      rethrow;
    }
  }

  Future<UserCredential> createAccountWithEmail(
    String email,
    String password,
  ) async {
    _ensureAvailable();
    if (!isPasswordStrong(password)) {
      throw FirebaseAuthException(code: 'weak-password');
    }
    final current = FirebaseAuth.instance.currentUser;
    final credential = EmailAuthProvider.credential(
      email: email.trim(),
      password: password,
    );
    final result = current?.isAnonymous == true
        ? await current!.linkWithCredential(credential)
        : await FirebaseAuth.instance.createUserWithEmailAndPassword(
            email: email.trim(),
            password: password,
          );
    _resetFailures();
    return result;
  }

  Future<void> sendPasswordReset(String email) async {
    _ensureAvailable();
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
    } on Object {
      // Same generic UI outcome for existing and non-existing accounts.
    }
  }

  Future<String> getIdToken({bool forceRefresh = false}) async {
    _ensureAvailable();
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in before accessing protected services.');
    final token = await user.getIdToken(forceRefresh);
    if (token == null || token.isEmpty) {
      throw StateError('Firebase could not issue an ID token. Re-authenticate and retry.');
    }
    return token;
  }

  Future<void> signOut() async {
    if (!isAvailable) return;
    try {
      await _googleSignIn.signOut();
    } on Object catch (_) {}
    await FirebaseAuth.instance.signOut();
  }
}
