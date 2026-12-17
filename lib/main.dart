import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:audio_service/audio_service.dart';

import 'core/theme.dart';
import 'screens/root_shell.dart';
import 'services/appearance.dart';
import 'services/audio_cache.dart';
import 'services/audio_handler.dart';
import 'services/data_usage.dart';
import 'services/library_controller.dart';
import 'services/net_state.dart';
import 'services/player_controller.dart';
import 'services/quality.dart';
import 'services/yt_service.dart';
import 'services/downloads.dart';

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

  await NetState.init(); // online / Wi-Fi state first: quality choice depends on it
  await Quality.load();
  await PlaybackPrefs.load();
  await Appearance.I.load();
  await AudioCache.load();
  await DataUsage.I.init();
  final library = await LibraryController.load();
  final controller = PlayerController(YtService(), library);
  await Downloads.I.init(controller.yt); // saved songs, so they play offline from the first tap

  // Background playback + notification / lock-screen controls (prev / play / next)
  controller.handler = await AudioService.init(
    builder: () => MashifyHandler(controller),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'com.mashify.app.channel.audio',
      androidNotificationIcon: 'drawable/ic_notification',
      androidNotificationChannelName: 'Mashify playback',
      // Like Spotify / YT Music: the service stays in the foreground even when paused,
      // so Android doesn't kill the app in the background. Swiping removes the notification.
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: !PlaybackPrefs.keepNotification,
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
      child: ListenableBuilder(
        listenable: Appearance.I,
        builder: (context, _) => ValueListenableBuilder<ColorScheme?>(
          valueListenable: controller.scheme,
          builder: (context, scheme, _) {
            AppTheme.dynamicScheme = scheme;
            return MaterialApp(
            title: 'Mashify',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(scheme),
            darkTheme: AppTheme.dark(scheme),
            themeMode: Appearance.I.themeMode,
            builder: (context, child) {
              // status bar and navigation bar icons follow the theme
              final light = Theme.of(context).brightness == Brightness.light;
              AppTheme.isLight = light;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarContrastEnforced: false,
                  statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
                  statusBarBrightness: light ? Brightness.light : Brightness.dark,
                  systemNavigationBarIconBrightness: light ? Brightness.dark : Brightness.light,
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
            themeAnimationDuration: const Duration(milliseconds: 700),
            themeAnimationCurve: Curves.easeOutCubic,
            home: const RootShell(),
            );
          },
        ),
      ),
      ),
    );
  }
}
