import 'dart:io';

import 'package:bill_app/screens/splash_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/database/app_database.dart';
import 'core/theme/app_theme.dart';
// Temporary SSL bypass for Android debug testing only.
class DebugHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);

    client.badCertificateCallback = (cert, host, port) {
      return kDebugMode &&
          Platform.isAndroid &&
          host == 'samarthapi.autonetdms.co.in' &&
          port == 443;
    };

    return client;
  }
}
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Temporary SSL fix - Android Debug Mode only.
  if (kDebugMode && Platform.isAndroid) {
    HttpOverrides.global = DebugHttpOverrides();

    debugPrint('[SSL] Android debug SSL bypass enabled');
  }
  runApp(const BillApp());
}

class BillApp extends StatefulWidget {
  const BillApp({super.key});

  @override
  State<BillApp> createState() => _BillAppState();
}

class _BillAppState extends State<BillApp> {
  // Theme is application-wide, not location-specific.

  final AppDatabase _db =
      AppDatabase.globalDatabase;

  ThemeMode _themeMode = ThemeMode.light;

  bool _themeLoaded = false;
  bool _savingTheme = false;

  @override
  void initState() {
    super.initState();

    _restoreTheme();
  }

  Future<void> _restoreTheme() async {
    try {
      await _db.initialize();

      final savedTheme =
      await _db.getSetting('theme_mode');

      if (!mounted) return;

      setState(() {
        _themeMode = savedTheme == 'dark'
            ? ThemeMode.dark
            : ThemeMode.light;
      });
    } catch (error) {
      debugPrint(
        '[THEME] Unable to restore theme: $error',
      );
    } finally {
      if (mounted) {
        setState(() {
          _themeLoaded = true;
        });
      }
    }
  }

  Future<void> _toggleTheme() async {
    if (_savingTheme || !mounted) return;

    _savingTheme = true;

    final nextTheme =
    _themeMode == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;

    setState(() {
      _themeMode = nextTheme;
    });

    try {
      await _db.saveSetting(
        'theme_mode',
        nextTheme == ThemeMode.dark
            ? 'dark'
            : 'light',
      );
    } catch (error) {
      debugPrint(
        '[THEME] Unable to save theme: $error',
      );
    } finally {
      _savingTheme = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Samarth Billing App',

      debugShowCheckedModeBanner: false,

      theme: buildAppTheme(
        Brightness.light,
      ),

      darkTheme: buildAppTheme(
        Brightness.dark,
      ),

      themeMode: _themeMode,

      home: !_themeLoaded
          ? const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      )
          : SplashScreen(
        isDark: _themeMode == ThemeMode.dark,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}