import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Роли. Сейчас две, позже можно добавить (например, editor, dean).
enum UserRole {
  student('Пользователь'),
  admin('Администратор');

  const UserRole(this.label);
  final String label;

  static UserRole parse(String? v) => v == 'admin' ? admin : student;
}

class AppUser {
  AppUser({required this.uid, required this.email, required this.name, required this.role});
  final String uid;
  final String email;
  final String name;
  final UserRole role;

  bool get isAdmin => role == UserRole.admin;
}

/// Разрешённый домен университетской почты.
const kbtuDomain = 'kbtu.kz';

String? validateKbtuEmail(String? v) {
  final email = (v ?? '').trim().toLowerCase();
  if (email.isEmpty) return 'Введите почту';
  if (!RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(email)) return 'Некорректная почта';
  if (!email.endsWith('@$kbtuDomain')) return 'Нужна университетская почта @$kbtuDomain';
  return null;
}

class AuthException implements Exception {
  AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Вход через университетскую почту.
abstract class AuthService extends ChangeNotifier {
  AppUser? get user;
  bool get initializing;
  bool get emailVerified;

  /// true — работаем без Firebase (данные только на этом телефоне).
  bool get isDemo;

  Future<void> signIn(String email, String password);
  Future<void> register(String name, String email, String password);
  Future<void> sendVerificationEmail();
  Future<void> reloadUser();
  Future<void> resetPassword(String email);
  Future<void> signOut();
}

class FirebaseAuthService extends AuthService {
  FirebaseAuthService(this._auth, this._db) {
    _sub = _auth.userChanges().listen(_onUser);
  }

  final FirebaseAuth _auth;
  final FirebaseFirestore _db;
  StreamSubscription<User?>? _sub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _profileSub;
  AppUser? _user;
  bool _initializing = true;

  @override
  AppUser? get user => _user;
  @override
  bool get initializing => _initializing;
  @override
  bool get emailVerified => _auth.currentUser?.emailVerified ?? false;
  @override
  bool get isDemo => false;

  Future<void> _onUser(User? u) async {
    await _profileSub?.cancel();
    _profileSub = null;
    if (u == null) {
      _user = null;
      _initializing = false;
      notifyListeners();
      return;
    }
    // Почта подтверждена, но токен мог быть выдан до подтверждения — тогда правила Firestore
    // видят email_verified=false и отказывают в доступе. Обновляем токен один раз.
    if (u.emailVerified) {
      await (_tokenRefresh[u.uid] ??= _ensureVerifiedToken(u));
    }
    final ref = _db.collection('users').doc(u.uid);
    // Профиль с ролью — роль меняет только админ (см. firestore.rules).
    _profileSub = ref.snapshots().listen((snap) async {
      if (!snap.exists) {
        try {
          await ref.set({
            'email': u.email,
            'name': u.displayName ?? '',
            'role': 'student',
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {
          // почта ещё не подтверждена — правила не дают создать профиль; создадим позже
        }
      }
      final d = snap.data() ?? const {};
      _user = AppUser(
        uid: u.uid,
        email: u.email ?? '',
        name: (d['name'] as String?)?.isNotEmpty == true ? d['name'] as String : (u.displayName ?? ''),
        role: UserRole.parse(d['role'] as String?),
      );
      _initializing = false;
      notifyListeners();
    }, onError: (_) {
      _user = AppUser(uid: u.uid, email: u.email ?? '', name: u.displayName ?? '', role: UserRole.student);
      _initializing = false;
      notifyListeners();
    });
  }

  final _tokenRefresh = <String, Future<void>>{};

  Future<void> _ensureVerifiedToken(User u) async {
    try {
      final r = await u.getIdTokenResult();
      if (r.claims?['email_verified'] != true) await u.getIdToken(true);
    } catch (_) {
      // нет сети — попробуем при следующем входе
      _tokenRefresh.remove(u.uid);
    }
  }

  String _msg(FirebaseAuthException e) => switch (e.code) {
        'invalid-credential' || 'wrong-password' || 'user-not-found' => 'Неверная почта или пароль',
        'email-already-in-use' => 'Аккаунт с этой почтой уже есть — войдите',
        'weak-password' => 'Слишком простой пароль (минимум 6 символов)',
        'too-many-requests' => 'Слишком много попыток, попробуйте позже',
        'network-request-failed' => 'Нет соединения с интернетом',
        'operation-not-allowed' => 'Вход по почте отключён в Firebase (Authentication → Email/Password)',
        'internal-error' when (e.message ?? '').contains('CONFIGURATION_NOT_FOUND') =>
          'Firebase Authentication не настроен: включите Email/Password в консоли Firebase',
        _ => e.message ?? 'Ошибка входа (${e.code})',
      };

  @override
  Future<void> signIn(String email, String password) async {
    final err = validateKbtuEmail(email);
    if (err != null) throw AuthException(err);
    try {
      await _auth.signInWithEmailAndPassword(email: email.trim().toLowerCase(), password: password);
    } on FirebaseAuthException catch (e) {
      throw AuthException(_msg(e));
    }
  }

  @override
  Future<void> register(String name, String email, String password) async {
    final err = validateKbtuEmail(email);
    if (err != null) throw AuthException(err);
    try {
      final cred =
          await _auth.createUserWithEmailAndPassword(email: email.trim().toLowerCase(), password: password);
      await cred.user?.updateDisplayName(name.trim());
      await cred.user?.sendEmailVerification();
    } on FirebaseAuthException catch (e) {
      throw AuthException(_msg(e));
    }
  }

  @override
  Future<void> sendVerificationEmail() async => _auth.currentUser?.sendEmailVerification();

  @override
  Future<void> reloadUser() async {
    final u0 = _auth.currentUser;
    if (u0 == null) return;
    // Сначала свежий токен, потом reload — иначе карта успеет открыться со старым токеном.
    await u0.getIdToken(true);
    await u0.reload();
    _tokenRefresh.remove(u0.uid);
    final u = _auth.currentUser;
    if (u != null) await _onUser(u);
  }

  @override
  Future<void> resetPassword(String email) async {
    final err = validateKbtuEmail(email);
    if (err != null) throw AuthException(err);
    try {
      await _auth.sendPasswordResetEmail(email: email.trim().toLowerCase());
    } on FirebaseAuthException catch (e) {
      throw AuthException(_msg(e));
    }
  }

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  void dispose() {
    _sub?.cancel();
    _profileSub?.cancel();
    super.dispose();
  }
}

/// Демо-режим без Firebase: аккаунт хранится только на телефоне, пользователь — админ,
/// чтобы можно было сразу попробовать редактор. Пароль не проверяется.
class LocalAuthService extends AuthService {
  LocalAuthService() {
    _restore();
  }

  AppUser? _user;
  bool _initializing = true;

  @override
  AppUser? get user => _user;
  @override
  bool get initializing => _initializing;
  @override
  bool get emailVerified => true;
  @override
  bool get isDemo => true;

  Future<void> _restore() async {
    final p = await SharedPreferences.getInstance();
    final email = p.getString('demo_email');
    if (email != null) _user = _make(p.getString('demo_name') ?? '', email);
    _initializing = false;
    notifyListeners();
  }

  AppUser _make(String name, String email) =>
      AppUser(uid: 'local-$email', email: email, name: name, role: UserRole.admin);

  Future<void> _save(String name, String email) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('demo_email', email);
    await p.setString('demo_name', name);
    _user = _make(name, email);
    notifyListeners();
  }

  @override
  Future<void> signIn(String email, String password) async {
    final err = validateKbtuEmail(email);
    if (err != null) throw AuthException(err);
    final p = await SharedPreferences.getInstance();
    await _save(p.getString('demo_name') ?? '', email.trim().toLowerCase());
  }

  @override
  Future<void> register(String name, String email, String password) async {
    final err = validateKbtuEmail(email);
    if (err != null) throw AuthException(err);
    await _save(name.trim(), email.trim().toLowerCase());
  }

  @override
  Future<void> sendVerificationEmail() async {}
  @override
  Future<void> reloadUser() async {}
  @override
  Future<void> resetPassword(String email) async =>
      throw AuthException('В демо-режиме восстановление пароля недоступно');

  @override
  Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove('demo_email');
    _user = null;
    notifyListeners();
  }
}
