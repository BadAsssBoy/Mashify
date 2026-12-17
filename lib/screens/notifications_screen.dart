import 'package:material_ui/material_ui.dart';

import '../services/quality.dart';
import '../widgets/settings_kit.dart';

/// The player notification and update alerts.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const gap = SizedBox(height: 26);
    return SettingsPage(
      title: 'Notifications',
      children: [
        SettingsGroup(
          title: 'Player',
          children: [
            SettingsSwitch(
              icon: Icons.notifications_active_rounded,
              title: 'Keep the player after pausing',
              subtitle: 'Controls stay in the notification shade. Applies the next time you open the app',
              value: PlaybackPrefs.keepNotification,
              onChanged: (v) async {
                await PlaybackPrefs.setKeepNotification(v);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        gap,
        SettingsGroup(
          title: 'Updates',
          children: [
            SettingsSwitch(
              icon: Icons.system_update_rounded,
              title: 'Check for updates on launch',
              subtitle: 'Shows a sheet when a new version is out',
              value: PlaybackPrefs.updateCheck,
              onChanged: (v) async {
                await PlaybackPrefs.setUpdateCheck(v);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'Mashify never sends push notifications.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
