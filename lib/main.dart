import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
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
      // Like Spotify / YT Music: the service stays in the foreground even when paused,
      // so Android doesn't kill the app in the background. Swiping removes the notification.
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: false,
    ),
  );
  runApp(MashifyApp(controller: controller, library: library));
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
      // The accent color of the whole app comes from the current song's artwork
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
