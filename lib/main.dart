import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/bootstrap.dart';
import 'core/env.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/theme.dart';
import 'core/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
  runApp(const StartUp());
}

/// Paints straight away and starts Firebase behind the splash, so launch never waits on it.
class StartUp extends StatefulWidget {
  const StartUp({super.key});
  @override
  State<StartUp> createState() => _StartUpState();
}

class _StartUpState extends State<StartUp> {
  late Future<SharedPreferences> _ready = bootstrap();

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _ready,
        builder: (context, snapshot) {
          if (snapshot.data case final prefs?) {
            return ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const VaasalApp());
          }
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            home: snapshot.hasError
                ? Scaffold(
                    body: EmptyState(
                        icon: Icons.error_outline,
                        title: "Vaasal couldn't start",
                        body: Env.isConfigured ? 'Check your connection and try again.' : '${snapshot.error}',
                        action: 'Try again',
                        onAction: () => setState(() => _ready = bootstrap())))
                : const SplashScreen(),
          );
        },
      );
}

class VaasalApp extends ConsumerWidget {
  const VaasalApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        title: 'Vaasal',
        debugShowCheckedModeBanner: !Env.isProduction,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        routerConfig: ref.watch(routerProvider),
      );
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Brand.teal,
        body: Center(
            child: Container(
                width: 116,
                height: 116,
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30)),
                child: Image.asset('assets/images/vaasal.png', semanticLabel: 'Vaasal'))),
      );
}
