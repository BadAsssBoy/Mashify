import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/update_service.dart';
import '../widgets/settings_kit.dart';
import '../widgets/track_menu.dart' show toast;
import '../widgets/update_sheet.dart';

/// About page: version, update check, source link, what the app is built with, and the disclaimer.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const repoUrl = 'https://github.com/BadAsssBoy/Mashify';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    const gap = SizedBox(height: 28);
    return SettingsPage(
      title: 'About',
      children: [
        Center(
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Image.asset('assets/icon/icon.png', width: 88, height: 88, fit: BoxFit.cover),
              ),
              const SizedBox(height: 14),
              Text('Mashify', style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.6)),
              const SizedBox(height: 4),
              Text('An audio-only music player', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ),
        ),
        gap,
        SettingsGroup(
          title: 'App',
          children: [
            const _UpdateRow(),
            FutureBuilder<String>(
              future: UpdateService.currentVersion(),
              builder: (context, snap) => SettingsRow(
                icon: Icons.tag_rounded,
                title: 'Version',
                subtitle: snap.data ?? '…',
              ),
            ),
            const SettingsRow(
              icon: Icons.handyman_outlined,
              title: 'Built with',
              subtitle: 'Flutter, just_audio, NewPipe Extractor, Cronet',
            ),
            SettingsRow(
              icon: Icons.code_rounded,
              title: 'Source code',
              subtitle: 'github.com/BadAsssBoy/Mashify',
              trailing: Icon(Icons.copy_rounded, size: 20, color: cs.onSurfaceVariant),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(const ClipboardData(text: repoUrl));
                toast(messenger, 'GitHub link copied');
              },
            ),
          ],
        ),
        gap,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'For educational and personal use only. Not affiliated with YouTube or Google.',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
          ),
        ),
      ],
    );
  }
}

enum _UpState { idle, checking, upToDate, available, error }

/// "Check for updates": shows its own status and opens the update sheet when a new version exists.
class _UpdateRow extends StatefulWidget {
  const _UpdateRow();

  @override
  State<_UpdateRow> createState() => _UpdateRowState();
}

class _UpdateRowState extends State<_UpdateRow> {
  _UpState _state = _UpState.idle;
  UpdateInfo? _info;

  String get _subtitle {
    switch (_state) {
      case _UpState.idle:
        return 'Look for a newer version';
      case _UpState.checking:
        return 'Checking…';
      case _UpState.upToDate:
        return 'You\'re on the latest version';
      case _UpState.available:
        return 'Version ${_info?.version} is available';
      case _UpState.error:
        return 'Couldn\'t check, tap to retry';
    }
  }

  Future<void> _tap() async {
    if (_state == _UpState.checking) return;
    if (_state == _UpState.available && _info != null) {
      await showUpdateSheet(context, _info!);
      return;
    }
    setState(() => _state = _UpState.checking);
    UpdateInfo? info;
    var failed = false;
    try {
      // at least 700ms so the spinner is visible
      final results = await Future.wait<Object?>([
        UpdateService.check(),
        Future<void>.delayed(const Duration(milliseconds: 700)),
      ]);
      info = results.first as UpdateInfo?;
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _info = info;
      _state = failed ? _UpState.error : (info == null ? _UpState.upToDate : _UpState.available);
    });
    if (info != null) await showUpdateSheet(context, info);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final available = _state == _UpState.available;
    final checking = _state == _UpState.checking;
    return SettingsRow(
      icon: Icons.system_update_rounded,
      title: available ? 'Update available' : 'Check for updates',
      subtitle: _subtitle,
      color: available ? cs.primary : null,
      chevron: false,
      trailing: checking
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
          : (available ? FilledButton(onPressed: _tap, child: const Text('Update')) : null),
      onTap: _tap,
    );
  }
}
