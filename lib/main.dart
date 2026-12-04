import 'package:material_ui/material_ui.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audio_service/audio_service.dart';

import 'core/theme.dart';
import 'screens/root_shell.dart';
import 'services/audio_handler.dart';
import 'services/library_controller.dart';
import 'services/player_controller.dart';
import 'services/yt_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Edge-to-edge, transparent system bars (modern Android + iOS look)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
  ));

  final library = await LibraryController.load();
  final controller = PlayerController(YtService(), library);

  // Background playback + notification / lock-screen controls (prev / play / next)
  controller.handler = await AudioService.init(
    builder: () => MashifyHandler(controller),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.mashify.app.channel.audio',
      androidNotificationIcon: 'drawable/ic_notification',
      androidNotificationChannelName: 'Mashify playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );
  runApp(MashifyApp(controller: controller, library: library));
  unawaited(_offerHomeShortcut());
}

/// Prothom bar khulle home screen e Mashify icon add korar prompt (Android).
Future<void> _offerHomeShortcut() async {
  if (!Platform.isAndroid) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('mashify_pin_asked') ?? false) return;
    await Future<void>.delayed(const Duration(seconds: 3));
    await prefs.setBool('mashify_pin_asked', true);
    await const MethodChannel('sur/newpipe').invokeMethod('pinShortcut');
  } catch (_) {}
}

class MashifyApp extends StatelessWidget {
  const MashifyApp({super.key, required this.controller, required this.library});

  final PlayerController controller;
  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    return LibraryScope(
      library: library,
      child: PlayerScope(
      controller: controller,
      // Puro app er accent color bajte thaka gaaner artwork theke ashe
      child: ValueListenableBuilder<ColorScheme?>(
        valueListenable: controller.scheme,
        builder: (context, scheme, _) => MaterialApp(
          title: 'Mashify',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(scheme),
          themeAnimationDuration: const Duration(milliseconds: 700),
          themeAnimationCurve: Curves.easeOutCubic,
          home: const RootShell(),
        ),
      ),
      ),
    );
  }
}
