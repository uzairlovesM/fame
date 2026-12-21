import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

/// Graceful Firebase Auth wrapper that supplies fresh RS256 ID tokens to
/// Fame's Cloudflare Worker proxy (`fame-live-proxy`).
class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  bool _initialized = false;

  bool get isAvailable => _initialized && Firebase.apps.isNotEmpty;

  User? get currentUser {
    if (!isAvailable) return null;
    return FirebaseAuth.instance.currentUser;
  }

  Stream<User?> get authStateChanges {
    if (!isAvailable) return const Stream<User?>.empty();
    return FirebaseAuth.instance.authStateChanges();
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

  Future<UserCredential?> signInAnonymously() async {
    if (!isAvailable) return null;
    return FirebaseAuth.instance.signInAnonymously();
  }

  Future<UserCredential?> signInWithEmail(String email, String password) async {
    if (!isAvailable) return null;
    return FirebaseAuth.instance.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<UserCredential?> createAccountWithEmail(
    String email,
    String password,
  ) async {
    if (!isAvailable) return null;
    return FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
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
    await FirebaseAuth.instance.signOut();
  }
}
