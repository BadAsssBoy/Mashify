import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/utils.dart' show plural;
import '../services/audio_cache.dart';
import '../services/data_usage.dart';
import '../services/downloads.dart';
import 'settings_kit.dart';
import 'track_menu.dart' show toast;

/// Opens the "Data & Storage" page.
Future<void> showStorageSettings(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => const StorageSettingsScreen()),
  );
}

class StorageSettingsScreen extends StatefulWidget {
  const StorageSettingsScreen({super.key});

  @override
  State<StorageSettingsScreen> createState() => _StorageSettingsScreenState();
}

class _StorageSettingsScreenState extends State<StorageSettingsScreen> {
  int? _cacheBytes;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  Future<void> _loadCache() async {
    final n = await AudioCache.usedBytes();
    if (mounted) setState(() => _cacheBytes = n);
  }

  static String _mb(int mb) => mb >= 1000 ? '${mb ~/ 1000} GB' : '$mb MB';

  Future<void> _pickLimit() async {
    final v = await showChoiceSheet<int>(
      context,
      title: 'Cache limit',
      selected: AudioCache.limitMb,
      options: const [
        (100, '100 MB', null),
        (300, '300 MB', null),
        (1000, '1 GB', null),
        (2000, '2 GB', null),
      ],
    );
    if (v == null) return;
    await AudioCache.setLimitMb(v);
    if (mounted) setState(() {});
    // the trim runs in the background: look again a moment later
    unawaited(Future<void>.delayed(const Duration(seconds: 2), _loadCache));
  }

  Future<void> _clearCache() async {
    final messenger = ScaffoldMessenger.of(context);
    await AudioCache.clear();
    await _loadCache();
    toast(messenger, 'Cache cleared');
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 26);
    final cs = Theme.of(context).colorScheme;
    return SettingsPage(
      title: 'Data & Storage',
      children: [
        SettingsGroup(
          title: 'Data used',
          children: [
            ListenableBuilder(
              listenable: DataUsage.I,
              builder: (context, _) => Column(
                children: [
                  SettingsRow(
                    icon: Icons.wifi_rounded,
                    title: 'Wi-Fi',
                    subtitle: Downloads.fmt(DataUsage.I.wifiBytes),
                  ),
                  SettingsRow(
                    icon: Icons.signal_cellular_alt_rounded,
                    title: 'Mobile data',
                    subtitle: Downloads.fmt(DataUsage.I.mobileBytes),
                  ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: DataUsage.I,
              builder: (context, _) {
                final d = DataUsage.I.since;
                return SettingsRow(
                  icon: Icons.restart_alt_rounded,
                  title: 'Reset counter',
                  subtitle: 'Counting since ${d.day} ${_months[d.month - 1]}. Cached and downloaded songs use no data',
                  chevron: false,
                  onTap: () => DataUsage.I.reset(),
                );
              },
            ),
          ],
        ),
        gap,
        SettingsGroup(
          title: 'Storage',
          children: [
            SettingsRow(
              icon: Icons.storage_rounded,
              title: 'Song cache',
              subtitle: _cacheBytes == null
                  ? '…'
                  : '${Downloads.fmt(_cacheBytes!)} of ${Downloads.fmt(AudioCache.maxBytes)}',
            ),
            SettingsRow(
              icon: Icons.tune_rounded,
              title: 'Cache limit',
              subtitle: _mb(AudioCache.limitMb),
              onTap: _pickLimit,
            ),
            SettingsRow(
              icon: Icons.delete_sweep_rounded,
              title: 'Clear song cache',
              subtitle: 'Removes songs saved while streaming',
              color: cs.error,
              chevron: false,
              onTap: _clearCache,
            ),
          ],
        ),
        if (Downloads.I.supported) ...[
          gap,
          SettingsGroup(
            title: 'Downloads',
            children: [
              ListenableBuilder(
                listenable: Downloads.I,
                builder: (context, _) => SettingsRow(
                  icon: Icons.download_done_rounded,
                  title: 'Saved songs',
                  subtitle: Downloads.I.count == 0
                      ? 'No saved songs'
                      : '${plural(Downloads.I.count, 'song')} · ${Downloads.fmt(Downloads.I.totalBytes)}',
                ),
              ),
              SettingsSwitch(
                icon: Icons.wifi_rounded,
                title: 'Download over Wi-Fi only',
                subtitle: 'Saves your mobile data',
                value: Downloads.I.wifiOnly,
                onChanged: (v) async {
                  await Downloads.I.setWifiOnly(v);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}
