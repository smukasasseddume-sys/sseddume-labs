import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'cloud/cloud_config.dart';
import 'core/platform_init.dart';
import 'ui/cloud_screens.dart';
import 'core/app_state.dart';
import 'ui/auth_screens.dart';
import 'ui/common.dart';
import 'ui/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initPlatform(); // Windows: database, daily backup, error log. Android: does nothing.
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  if (kReleaseMode) {
    // A friendly message instead of a grey screen if one widget ever fails.
    ErrorWidget.builder = (details) => const Material(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Something went wrong on this screen.\nGo back and try again.',
                  textAlign: TextAlign.center),
            ),
          ),
        );
  }
  if (CloudConfig.configured) {
    try {
      await Supabase.initialize(url: CloudConfig.url, anonKey: CloudConfig.anonKey);
      CloudConfig.ready = true;
    } catch (_) {
      CloudConfig.ready = false; // the app still works on this phone alone
    }
  }
  final state = AppState();
  await state.init();
  runApp(ChangeNotifierProvider.value(value: state, child: const SseddumeApp()));
}

class SseddumeApp extends StatelessWidget {
  const SseddumeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final seed = kPalettes[s.themeColor] ?? kBrand;
    final mode = s.themeMode;
    final contrast = mode == 'contrast'; // strong colours for reading in direct sunlight
    final black = mode == 'black'; // true black: saves battery on OLED screens
    return MaterialApp(
      title: 'Sseddume Labs',
      debugShowCheckedModeBanner: false,
      // On a big PC screen the phone-style layout stays a comfortable width in the middle.
      builder: (context, child) {
        if (!Platform.isWindows || child == null) return child ?? const SizedBox.shrink();
        return ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: child)),
        );
      },
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
          contrastLevel: contrast ? 1.0 : 0.0,
        ),
        scaffoldBackgroundColor: contrast ? Colors.white : const Color(0xFFF3F6F4),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
        scaffoldBackgroundColor: black ? Colors.black : null,
      ),
      themeMode: (mode == 'dark' || black)
          ? ThemeMode.dark
          : ((mode == 'light' || contrast) ? ThemeMode.light : ThemeMode.system),
      home: !s.ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : s.needsSetup
              ? ((s.cloudAvailable && !s.localChosen) ? const WelcomeScreen() : const SetupScreen())
              : s.user == null
                  ? const LoginScreen()
                  : const HomeShell(),
    );
  }
}
