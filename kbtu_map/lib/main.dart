import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'auth/auth_service.dart';
import 'auth/login_screen.dart';
import 'data/campus_repository.dart';
import 'firebase_options.dart';
import 'state/campus_controller.dart';
import 'ui/map/map_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  AuthService auth;
  CampusRepository repo;
  // Nullable намеренно: в заглушке firebase_options.dart здесь null (демо-режим).
  // ignore: unnecessary_nullable_for_final_variable_declarations
  final FirebaseOptions? options = DefaultFirebaseOptions.currentPlatform;
  // Для разработки: flutter run --dart-define=DEMO=true — без Firebase, данные на устройстве.
  const forceDemo = bool.fromEnvironment('DEMO');
  if (options != null && !forceDemo) {
    await Firebase.initializeApp(options: options);
    final db = FirebaseFirestore.instance;
    // Офлайн-кэш: карта открывается и без интернета после первого запуска.
    db.settings = const Settings(persistenceEnabled: true);
    auth = FirebaseAuthService(FirebaseAuth.instance, db);
    repo = FirestoreCampusRepository(db);
  } else {
    auth = LocalAuthService();
    repo = LocalCampusRepository();
  }

  runApp(KbtuMapApp(auth: auth, repo: repo));
}

class KbtuMapApp extends StatelessWidget {
  const KbtuMapApp({super.key, required this.auth, required this.repo});
  final AuthService auth;
  final CampusRepository repo;

  static const kbtuBlue = Color(0xFF1E4FA3);

  ThemeData _theme(Brightness b) {
    final cs = ColorScheme.fromSeed(seedColor: kbtuBlue, brightness: b);
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        Provider<CampusRepository>.value(value: repo),
      ],
      child: MaterialApp(
        title: 'KBTU Map',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const AuthGate(),
      ),
    );
  }
}

/// Показывает вход, подтверждение почты или карту.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    if (auth.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (auth.user == null) return const LoginScreen();
    if (!auth.emailVerified) return const VerifyEmailScreen();
    return ChangeNotifierProvider(
      // ключ по uid — при смене аккаунта контроллер создаётся заново
      key: ValueKey(auth.user!.uid),
      create: (ctx) => CampusController(ctx.read<CampusRepository>()),
      child: const MapScreen(),
    );
  }
}
