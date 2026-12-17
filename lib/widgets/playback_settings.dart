import 'dart:async';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../services/abr.dart';
import '../services/player_controller.dart';
import '../services/quality.dart';
import 'settings_kit.dart';

/// Opens the "Playback Settings" page.
Future<void> showPlaybackSettings(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => const PlaybackSettingsScreen()),
  );
}

class PlaybackSettingsScreen extends StatefulWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  State<PlaybackSettingsScreen> createState() => _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState extends State<PlaybackSettingsScreen> {
  Future<void> _pickQuality(bool wifi) async {
    final v = await showChoiceSheet<QualityMode>(
      context,
      title: wifi ? 'Wi-Fi quality' : 'Mobile data quality',
      selected: wifi ? Quality.wifi : Quality.mobile,
      options: [
        for (final m in QualityMode.values) (m, Quality.label(m), '${Quality.hint(m)} · ${Quality.perHour(m)}'),
      ],
    );
    if (v == null) return;
    await Quality.set(forWifi: wifi, mode: v);
    if (mounted) setState(() {});
  }

  Future<void> _pickFade() async {
    final v = await showChoiceSheet<int>(
      context,
      title: 'Fade between songs',
      selected: PlaybackPrefs.fadeSecs,
      options: const [
        (0, 'Off', null),
        (2, '2 seconds', null),
        (4, '4 seconds', null),
        (6, '6 seconds', null),
      ],
    );
    if (v == null) return;
    await PlaybackPrefs.setFadeSecs(v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 26);
    final fade = PlaybackPrefs.fadeSecs;
    return SettingsPage(
      title: 'Playback Settings',
      children: [
        SettingsGroup(
          title: 'Streaming',
          children: [
            SettingsRow(
              icon: Icons.wifi_rounded,
              title: 'Wi-Fi quality',
              subtitle: Quality.label(Quality.wifi),
              onTap: () => _pickQuality(true),
            ),
            SettingsRow(
              icon: Icons.signal_cellular_alt_rounded,
              title: 'Mobile data quality',
              subtitle: Quality.label(Quality.mobile),
              onTap: () => _pickQuality(false),
            ),
            SettingsSwitch(
              icon: Icons.fast_forward_rounded,
              title: 'Pre-load next song on mobile data',
              subtitle: 'Faster skips. Turn off to save a little data',
              value: PlaybackPrefs.prefetchMobile,
              onChanged: (v) async {
                await PlaybackPrefs.setPrefetchMobile(v);
                if (mounted) setState(() {});
              },
            ),
            ValueListenableBuilder<String?>(
              valueListenable: Abr.current,
              builder: (_, now, __) => now == null
                  ? const SizedBox.shrink()
                  : SettingsRow(icon: Icons.graphic_eq_rounded, title: 'Last stream', subtitle: now),
            ),
          ],
        ),
        if (Platform.isAndroid) ...[
          gap,
          SettingsGroup(
            title: 'Playback',
            children: [
              SettingsSwitch(
                icon: Icons.all_inclusive_rounded,
                title: 'Gapless playback',
                subtitle: 'No pause between songs',
                value: PlaybackPrefs.gapless,
                onChanged: (v) async {
                  await PlaybackPrefs.setGapless(v);
                  if (mounted) setState(() {});
                },
              ),
              SettingsRow(
                icon: Icons.waves_rounded,
                title: 'Fade between songs',
                subtitle: fade == 0 ? 'Off' : '$fade seconds',
                onTap: _pickFade,
              ),
              SettingsSwitch(
                icon: Icons.volume_up_rounded,
                title: 'Stable volume',
                subtitle: 'Evens out loud and quiet songs',
                value: PlaybackPrefs.stableVolume,
                onChanged: (v) async {
                  final ctl = PlayerScope.read(context);
                  await PlaybackPrefs.setStableVolume(v);
                  if (mounted) setState(() {});
                  unawaited(ctl.applyStableVolume());
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}
