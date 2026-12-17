import 'package:material_ui/material_ui.dart';

import '../services/net_state.dart';
import '../services/quality.dart';
import '../widgets/playback_settings.dart';
import '../widgets/settings_kit.dart';
import '../widgets/storage_settings.dart';
import 'about_screen.dart';
import 'appearance_screen.dart';
import 'notifications_screen.dart';
import 'privacy_screen.dart';

/// Profile tab: the app header and the settings sections, as a plain list.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  static Future<void> _push(BuildContext context, Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      body: Stack(
        children: [
          const TopGlow(height: 300),
          SafeArea(
            bottom: false,
            child: ListView(
              padding: EdgeInsets.only(top: 24, bottom: 32 + MediaQuery.paddingOf(context).bottom),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Text('Settings',
                      style: tt.headlineMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.8)),
                ),
                SettingsTile(
                  icon: Icons.palette_outlined,
                  title: 'Appearance',
                  subtitle: 'Accent color, pure black',
                  onTap: () => _push(context, const AppearanceScreen()),
                ),
                const _PlaybackTile(),
                SettingsTile(
                  icon: Icons.notifications_none_rounded,
                  title: 'Notifications',
                  subtitle: 'Player and update alerts',
                  onTap: () => _push(context, const NotificationsScreen()),
                ),
                SettingsTile(
                  icon: Icons.storage_rounded,
                  title: 'Data & Storage',
                  subtitle: 'Data used, cache and downloads',
                  onTap: () => showStorageSettings(context),
                ),
                SettingsTile(
                  icon: Icons.shield_outlined,
                  title: 'Privacy & Security',
                  subtitle: 'Clear history, what leaves your phone',
                  onTap: () => _push(context, const PrivacyScreen()),
                ),
                SettingsTile(
                  icon: Icons.info_outline_rounded,
                  title: 'About Mashify',
                  subtitle: 'Updates, version and source',
                  onTap: () => _push(context, const AboutScreen()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Playback Settings" row: its subtitle shows the quality in use right now.
class _PlaybackTile extends StatefulWidget {
  const _PlaybackTile();

  @override
  State<_PlaybackTile> createState() => _PlaybackTileState();
}

class _PlaybackTileState extends State<_PlaybackTile> {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: NetState.info,
      builder: (context, _, __) {
        final net = !NetState.online ? 'Offline' : (NetState.onWifi ? 'Wi-Fi' : 'Mobile data');
        return SettingsTile(
          icon: Icons.play_circle_outline_rounded,
          title: 'Playback Settings',
          subtitle: '${Quality.label(Quality.active)} quality · $net',
          onTap: () async {
            await showPlaybackSettings(context);
            if (mounted) setState(() {});
          },
        );
      },
    );
  }
}
