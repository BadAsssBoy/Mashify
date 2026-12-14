import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';

import '../services/update_service.dart';
import '../widgets/playback_settings.dart';
import '../widgets/track_menu.dart' show toast;
import '../widgets/update_sheet.dart';

/// Profile: only Update and About. Large typography, soft gradient, staggered entrance,
/// and cards shrink on press (Spotify style).
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  static const _repoUrl = 'https://github.com/BadAsssBoy/Mashify';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: Stack(
        children: [
          // soft color wash at the top
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 380,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [cs.primary.withValues(alpha: 0.38), cs.primary.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 36, 20, 32),
              children: [
                const _Header(),
                const SizedBox(height: 36),
                const _Reveal(delay: 200, child: _UpdateCard()),
                const SizedBox(height: 12),
                _Reveal(
                  delay: 240,
                  child: _MenuCard(
                    icon: Icons.tune_rounded,
                    title: 'Playback',
                    subtitle: 'Audio quality on Wi-Fi and mobile data',
                    onTap: () => showPlaybackSettings(context),
                  ),
                ),
                const SizedBox(height: 12),
                _Reveal(
                  delay: 280,
                  child: _MenuCard(
                    icon: Icons.info_outline_rounded,
                    title: 'About Mashify',
                    subtitle: 'Version, disclaimer and source',
                    onTap: () => _showAbout(context),
                  ),
                ),
                const SizedBox(height: 40),
                _Reveal(
                  delay: 340,
                  child: Text(
                    'Made for personal use',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant.withValues(alpha: 0.7), fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> _showAbout(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final v = await UpdateService.currentVersion();
    if (!context.mounted) return;
    await showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final tt = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset('assets/icon/icon.png', width: 72, height: 72),
                ),
                const SizedBox(height: 14),
                Text('Mashify',
                    style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.5)),
                const SizedBox(height: 2),
                Text('Version $v', style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 18),
                Text(
                  'An audio-only music player built with Flutter.',
                  textAlign: TextAlign.center,
                  style: tt.bodyLarge,
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'For educational use only. Not affiliated with YouTube or Google.',
                    textAlign: TextAlign.center,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      await Clipboard.setData(const ClipboardData(text: _repoUrl));
                      if (ctx.mounted) Navigator.pop(ctx);
                      toast(messenger, 'GitHub link copied');
                    },
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Copy GitHub link'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Logo + name + version chip
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.6, end: 1),
          duration: const Duration(milliseconds: 700),
          curve: Curves.elasticOut,
          builder: (_, v, child) => Transform.scale(scale: v, child: child),
          child: Container(
            width: 124,
            height: 124,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(34),
              boxShadow: [
                BoxShadow(color: cs.primary.withValues(alpha: 0.45), blurRadius: 44, offset: const Offset(0, 14)),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(34),
              child: Image.asset('assets/icon/icon.png', fit: BoxFit.cover),
            ),
          ),
        ),
        const SizedBox(height: 22),
        _Reveal(
          delay: 80,
          child: Text(
            'Mashify',
            style: Theme.of(context)
                .textTheme
                .displaySmall
                ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -1.2, height: 1),
          ),
        ),
        const SizedBox(height: 12),
        _Reveal(
          delay: 140,
          child: FutureBuilder<String>(
            future: UpdateService.currentVersion(),
            builder: (_, snap) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'v${snap.data ?? ''}  ·  Personal use',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cs.onSurface.withValues(alpha: 0.85)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _UpState { idle, checking, upToDate, available, error }

/// "Check for updates": shows its own status and opens the sheet when a new version exists.
class _UpdateCard extends StatefulWidget {
  const _UpdateCard();

  @override
  State<_UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<_UpdateCard> with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  _UpState _state = _UpState.idle;
  UpdateInfo? _info;

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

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
        return 'Couldn\'t check — tap to retry';
    }
  }

  Future<void> _tap() async {
    if (_state == _UpState.checking) return;
    if (_state == _UpState.available && _info != null) {
      await showUpdateSheet(context, _info!);
      return;
    }
    setState(() => _state = _UpState.checking);
    _spin.repeat();
    UpdateInfo? info;
    var failed = false;
    try {
      // at least 700ms so the animation is visible
      final results = await Future.wait<Object?>([
        UpdateService.check(),
        Future<void>.delayed(const Duration(milliseconds: 700)),
      ]);
      info = results.first as UpdateInfo?;
    } catch (_) {
      failed = true;
    }
    _spin.stop();
    _spin.reset();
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
    return _MenuCard(
      icon: Icons.system_update_rounded,
      iconWidget: RotationTransition(
        turns: _spin,
        child: Icon(_state == _UpState.checking ? Icons.sync_rounded : Icons.system_update_rounded,
            color: available ? cs.onPrimary : cs.onSurface),
      ),
      title: 'Check for updates',
      subtitle: _subtitle,
      highlight: available,
      onTap: _tap,
    );
  }
}

/// Spotify-style large rounded card: shrinks on press and the color brightens slightly.
class _MenuCard extends StatefulWidget {
  const _MenuCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.iconWidget,
    this.highlight = false,
  });

  final IconData icon;
  final Widget? iconWidget;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlight;

  @override
  State<_MenuCard> createState() => _MenuCardState();
}

class _MenuCardState extends State<_MenuCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: _down ? 0.20 : 0.13),
                Colors.white.withValues(alpha: _down ? 0.09 : 0.04),
              ],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.highlight ? cs.primary : Colors.white.withValues(alpha: 0.08),
                ),
                child: Center(child: widget.iconWidget ?? Icon(widget.icon, color: cs.onSurface)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.title,
                        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.2)),
                    const SizedBox(height: 3),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(
                        widget.subtitle,
                        key: ValueKey(widget.subtitle),
                        style: tt.bodySmall?.copyWith(
                            color: widget.highlight ? cs.primary : cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fades in and slides up from the bottom (staggered).
class _Reveal extends StatefulWidget {
  const _Reveal({required this.child, this.delay = 0});

  final Widget child;
  final int delay; // ms

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  bool _shown = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer(Duration(milliseconds: widget.delay), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSlide(
      offset: _shown ? Offset.zero : const Offset(0, 0.12),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
