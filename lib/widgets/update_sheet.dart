import 'package:material_ui/material_ui.dart';
import 'glass.dart';

import '../services/update_service.dart';
import 'track_menu.dart' show toast;

/// Checks for a new version and shows a bottom sheet if there is one.
/// [manual] = the user tapped "Check for updates" themselves (so it also says "up to date").
Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  UpdateInfo? info;
  try {
    info = await UpdateService.check();
  } catch (e) {
    var why = e.toString().split('\n').first;
    if (why.length > 80) why = why.substring(0, 80);
    if (manual) toast(messenger, 'Couldn\'t check for updates\n[$why]');
    return;
  }
  if (!context.mounted) return;
  if (info == null) {
    if (manual) toast(messenger, 'Mashify is up to date');
    return;
  }
  await showUpdateSheet(context, info);
}

/// Sheet for the new version (Version, notes, Later / Update).
Future<void> showUpdateSheet(BuildContext context, UpdateInfo info) {
  return showGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _UpdateSheet(info: info),
  );
}

enum _Phase { idle, permission, downloading, error }

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet({required this.info});

  final UpdateInfo info;

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  _Phase _phase = _Phase.idle;
  double _progress = 0;
  String? _msg;

  String get _size {
    final s = widget.info.size;
    return s <= 0 ? '' : ' · ${(s / 1048576).toStringAsFixed(1)} MB';
  }

  Future<void> _update() async {
    if (!await UpdateService.canInstall()) {
      setState(() => _phase = _Phase.permission);
      await UpdateService.openInstallSettings();
      return;
    }
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _msg = null;
    });
    try {
      final path = await UpdateService.download(widget.info, (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      await UpdateService.install(path);
      if (mounted) setState(() => _phase = _Phase.idle);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _msg = 'Download failed. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final busy = _phase == _Phase.downloading;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.system_update_rounded, color: cs.primary),
              const SizedBox(width: 10),
              Text('Update available', style: tt.titleLarge),
            ]),
            const SizedBox(height: 6),
            Text('Mashify v${widget.info.version}$_size', style: TextStyle(color: cs.onSurfaceVariant)),
            if (widget.info.notes.isNotEmpty) ...[
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
                child: SingleChildScrollView(
                  child: Text(widget.info.notes.replaceAll(RegExp(r'[#>*`]'), '').trim(),
                      style: tt.bodyMedium),
                ),
              ),
            ],
            const SizedBox(height: 18),
            if (busy) ...[
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 8),
              Text('Downloading… ${(_progress * 100).round()}%', style: tt.bodySmall),
            ] else ...[
              if (_phase == _Phase.permission)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                      'Allow Mashify to install apps in the settings page that just opened, then come back and tap Update again.',
                      style: TextStyle(color: cs.onSurfaceVariant)),
                ),
              if (_msg != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(_msg!, style: TextStyle(color: cs.error)),
                ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Later'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(onPressed: _update, child: const Text('Update')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
