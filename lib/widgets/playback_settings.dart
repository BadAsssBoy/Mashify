import 'dart:async';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../services/downloads.dart';
import '../services/player_controller.dart';
import '../services/quality.dart';
import 'glass.dart';

/// Playback settings sheet: audio quality for Wi-Fi and for mobile data.
Future<void> showPlaybackSettings(BuildContext context) {
  return showGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PlaybackSettings(),
  );
}

class _PlaybackSettings extends StatefulWidget {
  const _PlaybackSettings();

  @override
  State<_PlaybackSettings> createState() => _PlaybackSettingsState();
}

class _PlaybackSettingsState extends State<_PlaybackSettings> {
  Widget _picker({
    required String title,
    required IconData icon,
    required QualityMode current,
    required ValueChanged<QualityMode> onPick,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            Text(title, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in QualityMode.values)
                ChoiceChip(
                  label: Text(Quality.label(m)),
                  selected: current == m,
                  onSelected: (_) => onPick(m),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(Quality.hint(current), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Playback', style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 18),
            _picker(
              title: 'Audio quality on Wi-Fi',
              icon: Icons.wifi_rounded,
              current: Quality.wifi,
              onPick: (m) async {
                await Quality.set(forWifi: true, mode: m);
                if (mounted) setState(() {});
              },
            ),
            _picker(
              title: 'Audio quality on mobile data',
              icon: Icons.signal_cellular_alt_rounded,
              current: Quality.mobile,
              onPick: (m) async {
                await Quality.set(forWifi: false, mode: m);
                if (mounted) setState(() {});
              },
            ),
            if (Platform.isAndroid) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 6),
                child: Text('Fade between songs',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final s in const [0, 2, 4, 6])
                    ChoiceChip(
                      label: Text(s == 0 ? 'Off' : '$s s'),
                      selected: PlaybackPrefs.fadeSecs == s,
                      onSelected: (_) async {
                        await PlaybackPrefs.setFadeSecs(s);
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Text('The song fades out at its end and the next one fades in',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Stable volume'),
                subtitle: const Text('Evens out loud and quiet songs'),
                value: PlaybackPrefs.stableVolume,
                onChanged: (v) async {
                  final ctl = PlayerScope.read(context);
                  await PlaybackPrefs.setStableVolume(v);
                  if (mounted) setState(() {});
                  unawaited(ctl.applyStableVolume());
                },
              ),
            ],
            if (Platform.isAndroid)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Gapless playback'),
                subtitle: const Text('No pause between songs. Turn off if a song ever misbehaves'),
                value: PlaybackPrefs.gapless,
                onChanged: (v) async {
                  await PlaybackPrefs.setGapless(v);
                  if (mounted) setState(() {});
                },
              ),
            if (Downloads.I.supported)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Download over Wi-Fi only'),
                subtitle: const Text('Saves your mobile data'),
                value: Downloads.I.wifiOnly,
                onChanged: (v) async {
                  await Downloads.I.setWifiOnly(v);
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
      ),
    );
  }
}
