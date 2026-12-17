import 'package:material_ui/material_ui.dart';

import '../services/library_controller.dart';
import '../widgets/glass.dart';
import '../widgets/settings_kit.dart';
import '../widgets/track_menu.dart' show toast;

/// What stays on the phone, what leaves it, and buttons to clear history.
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  Future<bool> _confirm(BuildContext context, String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Clear')),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lib = LibraryScope.of(context);
    const gap = SizedBox(height: 26);
    return SettingsPage(
      title: 'Privacy & Security',
      children: [
        const SettingsGroup(
          title: 'Your data',
          children: [
            SettingsRow(
              icon: Icons.lock_outline_rounded,
              title: 'Stays on your phone',
              subtitle: 'No account, no ads. Your library and history are stored only on this device',
            ),
          ],
        ),
        gap,
        const SettingsGroup(
          title: 'What leaves your phone',
          children: [
            SettingsRow(
              icon: Icons.graphic_eq_rounded,
              title: 'Streaming',
              subtitle: 'Songs and artwork come from YouTube servers',
            ),
            SettingsRow(
              icon: Icons.lyrics_rounded,
              title: 'Lyrics',
              subtitle: 'The song title and artist go to lrclib.net to find lyrics',
            ),
            SettingsRow(
              icon: Icons.system_update_rounded,
              title: 'Updates',
              subtitle: 'A version check on GitHub when the app opens',
            ),
          ],
        ),
        gap,
        SettingsGroup(
          title: 'Clear data',
          children: [
            SettingsRow(
              icon: Icons.manage_search_rounded,
              title: 'Clear search history',
              subtitle: lib.searches.isEmpty ? 'Nothing to clear' : '${lib.searches.length} saved searches',
              color: cs.error,
              chevron: false,
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                if (lib.searches.isEmpty) return;
                if (!await _confirm(context, 'Clear search history?', 'Your recent searches will be removed.')) return;
                lib.clearSearches();
                toast(messenger, 'Search history cleared');
              },
            ),
            SettingsRow(
              icon: Icons.history_rounded,
              title: 'Clear listening history',
              subtitle: 'Recently played and what "Made for you" learned from it',
              color: cs.error,
              chevron: false,
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                if (!await _confirm(context, 'Clear listening history?',
                    'Recently played and your taste for "Made for you" will be reset. Liked songs and playlists stay.')) {
                  return;
                }
                lib.clearListening();
                toast(messenger, 'Listening history cleared');
              },
            ),
          ],
        ),
      ],
    );
  }
}
