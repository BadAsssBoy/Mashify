import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../services/library_controller.dart';
import '../services/update_service.dart';
import '../widgets/track_menu.dart' show toast;
import '../widgets/update_sheet.dart';

/// Profile — Mashify logo, ekdom Spotify er settings page er moto: section + shada row.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  static const _repoUrl = 'https://github.com/BadAsssBoy/Mashify';

  Future<bool> _confirm(BuildContext context, String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _about(BuildContext context) async {
    final v = await UpdateService.currentVersion();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('About Mashify'),
        content: Text('Mashify v$v\n\n'
            'An audio-only music player built with Flutter.\n\n'
            'For educational use only. Not affiliated with YouTube or Google.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final messenger = ScaffoldMessenger.of(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // ---- Header ----
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 8),
              child: Column(
                children: [
                  Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: cs.primary.withValues(alpha: 0.35), blurRadius: 36, spreadRadius: 2),
                      ],
                    ),
                    child: ClipOval(child: Image.asset('assets/icon/icon.png', fit: BoxFit.cover)),
                  ),
                  const SizedBox(height: 16),
                  Text('Mashify', style: tt.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  FutureBuilder<String>(
                    future: UpdateService.currentVersion(),
                    builder: (_, snap) => Text(
                      'Personal use · v${snap.data ?? ''}',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
            // ---- Stats ----
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
              child: Row(
                children: [
                  _Stat(value: lib.liked.length, label: 'Liked'),
                  _Stat(value: lib.playlists.length, label: 'Playlists'),
                  _Stat(value: lib.recents.length, label: 'Recent'),
                ],
              ),
            ),

            // ---- Updates ----
            const _Header('Updates'),
            FutureBuilder<String>(
              future: UpdateService.currentVersion(),
              builder: (_, snap) => _Row(
                title: 'Check for updates',
                subtitle: 'Mashify v${snap.data ?? ''}',
                onTap: () => checkForUpdate(context, manual: true),
              ),
            ),

            // ---- Data ----
            const _Header('Your data'),
            _Row(
              title: 'Clear recently played',
              subtitle: plural(lib.recents.length, 'song'),
              onTap: () async {
                if (lib.recents.isEmpty) return toast(messenger, 'Nothing to clear');
                if (await _confirm(context, 'Clear recently played?', 'This removes your listening history.', 'Clear')) {
                  lib.clearRecents();
                  toast(messenger, 'Recently played cleared');
                }
              },
            ),
            _Row(
              title: 'Clear search history',
              subtitle: plural(lib.searches.length, 'search', 'searches'),
              onTap: () async {
                if (lib.searches.isEmpty) return toast(messenger, 'Nothing to clear');
                if (await _confirm(context, 'Clear search history?', 'Your recent searches will be removed.', 'Clear')) {
                  lib.clearSearches();
                  toast(messenger, 'Search history cleared');
                }
              },
            ),
            _Row(
              title: 'Refresh Home',
              subtitle: 'Reload recommendations next time you open Home',
              onTap: () {
                lib.clearHomeCache();
                toast(messenger, 'Home will refresh next time you open the app');
              },
            ),

            // ---- About ----
            const _Header('About'),
            _Row(title: 'About Mashify', subtitle: 'Version, disclaimer', onTap: () => _about(context)),
            _Row(
              title: 'Source code',
              subtitle: 'github.com/BadAsssBoy/Mashify',
              onTap: () async {
                await Clipboard.setData(const ClipboardData(text: _repoUrl));
                toast(messenger, 'Link copied');
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
              child: Text(
                'For educational use only. Not affiliated with YouTube or Google.',
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 6),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      );
}

/// Spotify settings er moto row: boro title + chhoto grey subtitle, kono box/icon nei.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.subtitle, required this.onTap});

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: tt.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(subtitle, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        children: [
          Text('$value', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
        ],
      ),
    );
  }
}
