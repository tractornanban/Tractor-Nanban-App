import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:provider/provider.dart';
import 'core/constants/app_constants.dart';
import 'core/theme/app_theme.dart';
import 'providers/app_provider.dart';
import 'screens/main_shell.dart';
import 'services/database_service.dart';
import 'services/settings_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    unawaited(MobileAds.instance.initialize());
  }

  final dbService = DatabaseService();
  final settingsService = SettingsService();
  final appProvider = AppProvider(db: dbService, settings: settingsService);
  await appProvider.initialize();

  // Trigger immediate internal fail-safe snapshot if an unexpected error occurs.
  final originalFlutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    unawaited(appProvider.crashRecovery.writeSnapshotNow());
    originalFlutterOnError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(appProvider.crashRecovery.writeSnapshotNow());
    return false;
  };

  runApp(
    ChangeNotifierProvider<AppProvider>.value(
      value: appProvider,
      child: _LifecycleBackupWatcher(
        provider: appProvider,
        child: const TractorNanbanApp(),
      ),
    ),
  );
}

class _LifecycleBackupWatcher extends StatefulWidget {
  final AppProvider provider;
  final Widget child;

  const _LifecycleBackupWatcher({
    required this.provider,
    required this.child,
  });

  @override
  State<_LifecycleBackupWatcher> createState() => _LifecycleBackupWatcherState();
}

class _LifecycleBackupWatcherState extends State<_LifecycleBackupWatcher>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.provider.crashRecovery.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      unawaited(widget.provider.crashRecovery.writeSnapshotNow());
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TractorNanbanApp extends StatelessWidget {
  const TractorNanbanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const MainShell(),
    );
  }
}
