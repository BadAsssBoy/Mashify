import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../widgets/common.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/throttled_spin.dart';
import '../widgets/track_menu.dart';
import '../core/theme.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  /// Slides up from the bottom (Apple Music / Spotify style)
  static void open(BuildContext context) {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 350),
      // the full-screen player is always dark (like Spotify): it sits on the song's artwork
      pageBuilder: (_, __, ___) => ValueListenableBuilder<ColorScheme?>(
        valueListenable: PlayerScope.read(context).scheme,
        builder: (_, sc, __) => Theme(data: AppTheme.dark(sc), child: const NowPlayingScreen()),
      ),
      transitionsBuilder: (_, a, __, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: child,
      ),
    ));
  }

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _lyrics = false;
  bool _heart = false; // double-tap like animation

  void _doubleTapLike(Track v) {
    final lib = LibraryScope.read(context);
    HapticFeedback.mediumImpact();
    if (!lib.isLiked(v.id)) lib.toggleLike(v); // an already liked song isn't unliked
    setState(() => _heart = true);
    Future<void>.delayed(const Duration(milliseconds: 750), () {
      if (mounted) setState(() => _heart = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final lib = LibraryScope.of(context);
    final v = c.current;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (v == null) return const Scaffold();
    final liked = lib.isLiked(v.id);
    final muted = Colors.white.withValues(alpha: 0.6);

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 400) Navigator.of(context).pop();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Ambient background based on the thumbnail color (the color changes slowly when the song changes)
            _AmbientBackdrop(colors: [cs.primary, cs.secondary, cs.tertiary]),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    // ---------- Top bar ----------
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(
                          child: Column(children: [
                            Text('PLAYING FROM',
                                style: tt.labelSmall
                                    ?.copyWith(letterSpacing: 1.6, color: Colors.white.withValues(alpha: 0.6))),
                            const SizedBox(height: 2),
                            Text('Your queue',
                                style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                          ]),
                        ),
                        IconButton(
                          icon: const Icon(Icons.more_vert_rounded),
                          onPressed: () => showTrackMenu(context, v),
                        ),
                      ],
                    ),
                    // ---------- Artwork (as large as the space allows) ----------
                    Expanded(
                      child: _lyrics
                          ? LyricsView(track: v, player: c.player)
                          : Center(
                        child: LayoutBuilder(builder: (context, cons) {
                          final side = math.min(cons.maxWidth, cons.maxHeight - 16).clamp(120.0, 520.0);
                          return StreamBuilder<bool>(
                            stream: c.player.playingStream,
                            builder: (context, snap) {
                              final playing = snap.data ?? false;
                              return AnimatedScale(
                                scale: playing ? 1 : 0.88,
                                duration: const Duration(milliseconds: 450),
                                curve: Curves.easeOutBack,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 600),
                                  width: side,
                                  height: side,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(28),
                                    boxShadow: [
                                      BoxShadow(
                                        color: cs.primary.withValues(alpha: playing ? 0.45 : 0.15),
                                        blurRadius: 60,
                                        spreadRadius: -6,
                                        offset: const Offset(0, 24),
                                      ),
                                    ],
                                  ),
                                  child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                  Positioned.fill(
                                  child: _RgbProgressFrame(
                                    player: c.player,
                                    radius: 28,
                                    child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onDoubleTap: () => _doubleTapLike(v),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Positioned.fill(
                                          child: Hero(
                                            tag: 'now-art',
                                            child: Artwork(url: v.art, fallbackUrl: v.artFallback, radius: 28),
                                          ),
                                        ),
                                        IgnorePointer(
                                          child: AnimatedScale(
                                            scale: _heart ? 1.0 : 0.4,
                                            duration: const Duration(milliseconds: 350),
                                            curve: Curves.easeOutBack,
                                            child: AnimatedOpacity(
                                              opacity: _heart ? 1 : 0,
                                              duration: const Duration(milliseconds: 250),
                                              child: const Icon(Icons.favorite_rounded,
                                                  size: 110, color: Colors.white, shadows: [
                                                Shadow(color: Colors.black54, blurRadius: 24),
                                              ]),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ),
                                  ),
                                  ],
                                  ),
                                ),
                              );
                            },
                          );
                        }),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // ---------- Title + like ----------
                    Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            child: Align(
                              key: ValueKey(v.id),
                              alignment: Alignment.centerLeft,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(v.cleanTitle,
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.headlineSmall),
                                  const SizedBox(height: 4),
                                  Text(v.cleanArtist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.titleMedium?.copyWith(
                                          color: Colors.white.withValues(alpha: 0.65),
                                          fontWeight: FontWeight.w500)),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          iconSize: 30,
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            lib.toggleLike(v);
                          },
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                            child: Icon(
                              liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              key: ValueKey(liked),
                              color: liked ? cs.primary : Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _SeekBar(player: c.player),
                    const SizedBox(height: 4),
                    _Controls(controller: c),
                    if (c.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(c.error!, style: TextStyle(color: cs.error)),
                      ),
                    const SizedBox(height: 12),
                    // ---------- Bottom actions ----------
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _ActionButton(
                          icon: Icons.bedtime_rounded,
                          label: c.sleepLabel ?? 'Sleep',
                          active: c.sleepActive,
                          onTap: () => _showSleep(context),
                        ),
                        _ActionButton(
                          icon: Icons.lyrics_rounded,
                          label: 'Lyrics',
                          active: _lyrics,
                          onTap: () => setState(() => _lyrics = !_lyrics),
                        ),
                        _ActionButton(
                          icon: Icons.playlist_add_rounded,
                          label: 'Playlist',
                          onTap: () => showPlaylistPicker(context, v),
                        ),
                        _ActionButton(
                          icon: Icons.queue_music_rounded,
                          label: 'Queue',
                          onTap: () => _showQueue(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- Sheets ----------
  void _showSleep(BuildContext context) {
    final c = PlayerScope.read(context);
    showGlassSheet<void>(
      context: context,
      builder: (sheet) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          Widget opt(String label, Duration? d, {bool selected = false}) => ListTile(
                title: Text(label),
                trailing: selected ? Icon(Icons.check_rounded, color: cs.primary) : null,
                onTap: () {
                  c.setSleep(d);
                  Navigator.of(sheet).pop();
                },
              );
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Sleep timer', style: Theme.of(context).textTheme.titleLarge),
                  ),
                ),
                opt('Off', null, selected: !c.sleepActive),
                opt('15 minutes', const Duration(minutes: 15)),
                opt('30 minutes', const Duration(minutes: 30)),
                opt('45 minutes', const Duration(minutes: 45)),
                opt('1 hour', const Duration(hours: 1)),
                opt('End of this track', Duration.zero),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showQueue(BuildContext context) {
    final c = PlayerScope.read(context);
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (context, scroll) => ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final cs = Theme.of(context).colorScheme;
            final q = c.queue;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Queue', style: Theme.of(context).textTheme.titleLarge),
                      ),
                      Text(plural(q.length, 'song'), style: TextStyle(color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    scrollController: scroll,
                    buildDefaultDragHandles: false,
                    itemCount: q.length,
                    onReorder: c.reorder,
                    itemBuilder: (context, i) {
                      final t = q[i];
                      final isCur = i == c.index;
                      return Dismissible(
                        key: ValueKey('q$i-${t.id}'),
                        direction: isCur ? DismissDirection.none : DismissDirection.endToStart,
                        onDismissed: (_) => c.removeAt(i),
                        background: Container(
                          color: cs.error.withValues(alpha: 0.85),
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 24),
                          child: const Icon(Icons.delete_outline_rounded),
                        ),
                        child: ListTile(
                          selected: isCur,
                          selectedColor: cs.primary,
                          leading: Artwork(url: t.thumb, size: 48, radius: 10),
                          title: Text(t.cleanTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(t.cleanArtist, maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: ReorderableDragStartListener(
                            index: i,
                            child: Icon(Icons.drag_handle_rounded, color: cs.onSurfaceVariant),
                          ),
                          onTap: () {
                            c.jumpTo(i);
                            Navigator.of(sheet).pop();
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.icon, required this.label, required this.onTap, this.active = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = active ? cs.primary : Colors.white.withValues(alpha: 0.75);
    return Pressable(
      scale: 0.9,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 4),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player});

  final AudioPlayer player;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.6);
    return StreamBuilder<Duration>(
      stream: widget.player.positionStream,
      builder: (context, snap) {
        final total = widget.player.duration ?? Duration.zero;
        final max = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
        final pos = (snap.data ?? Duration.zero).inMilliseconds.toDouble();
        final value = (_drag ?? pos).clamp(0.0, max).toDouble();
        final shown = Duration(milliseconds: value.toInt());

        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: _drag != null ? 7 : 4,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                thumbColor: Colors.white,
                overlayColor: Colors.white.withValues(alpha: 0.1),
                thumbShape: RoundSliderThumbShape(enabledThumbRadius: _drag != null ? 8 : 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: value,
                max: max,
                onChangeStart: (v) => setState(() => _drag = v),
                onChanged: (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  widget.player.seek(Duration(milliseconds: v.toInt()));
                  HapticFeedback.selectionClick();
                  setState(() => _drag = null);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(formatDuration(shown),
                      style: TextStyle(
                          color: muted, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
                  Text(formatDuration(total == Duration.zero ? null : total),
                      style: TextStyle(
                          color: muted, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = controller;
    final off = Colors.white.withValues(alpha: 0.7);

    final repeatIcon = c.repeat == LoopKind.one ? Icons.repeat_one_rounded : Icons.repeat_rounded;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          icon: Icon(Icons.shuffle_rounded, color: c.shuffle ? cs.primary : off),
          onPressed: () {
            HapticFeedback.selectionClick();
            c.toggleShuffle();
          },
        ),
        IconButton(
          iconSize: 44,
          icon: const Icon(Icons.skip_previous_rounded),
          onPressed: () {
            HapticFeedback.lightImpact();
            c.previous();
          },
        ),
        StreamBuilder<PlayerState>(
          stream: c.player.playerStateStream,
          builder: (context, snap) {
            final s = snap.data;
            final busy = c.isResolving ||
                s?.processingState == ProcessingState.loading ||
                s?.processingState == ProcessingState.buffering;
            final playing = s?.playing ?? false;
            return Pressable(
              scale: 0.9,
              onTap: busy
                  ? null
                  : () {
                      HapticFeedback.mediumImpact();
                      c.togglePlay();
                    },
              child: Container(
                width: 78,
                height: 78,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: busy
                    ? const SizedBox(
                        width: 30,
                        height: 30,
                        child: CircularProgressIndicator(strokeWidth: 3, color: Colors.black))
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                        child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            key: ValueKey(playing), size: 44, color: Colors.black),
                      ),
              ),
            );
          },
        ),
        IconButton(
          iconSize: 44,
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: c.hasNext
              ? () {
                  HapticFeedback.lightImpact();
                  c.next();
                }
              : null,
        ),
        IconButton(
          icon: Icon(repeatIcon, color: c.repeat == LoopKind.off ? off : cs.primary),
          onPressed: () {
            HapticFeedback.selectionClick();
            c.cycleRepeat();
          },
        ),
      ],
    );
  }
}

/// RGB loading bar around the thumbnail: fills according to the song's duration.
class _RgbProgressFrame extends StatefulWidget {
  const _RgbProgressFrame({required this.player, required this.child, this.radius = 28});

  final AudioPlayer player;
  final Widget child;
  final double radius;

  @override
  State<_RgbProgressFrame> createState() => _RgbProgressFrameState();
}

class _RgbProgressFrameState extends State<_RgbProgressFrame> with SingleTickerProviderStateMixin {
  late final ThrottledSpin _spin = ThrottledSpin(this, period: const Duration(seconds: 4), fps: 30);

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: StreamBuilder<Duration>(
              stream: widget.player.positionStream,
              builder: (context, snap) {
                final total = widget.player.duration?.inMilliseconds ?? 0;
                final pos = snap.data?.inMilliseconds ?? 0;
                final progress = total > 0 ? (pos / total).clamp(0.0, 1.0).toDouble() : 0.0;
                return AnimatedBuilder(
                  animation: _spin,
                  builder: (context, _) => CustomPaint(
                    painter: _RgbBorderPainter(
                        progress: progress, spin: _spin.value, radius: widget.radius),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _RgbBorderPainter extends CustomPainter {
  _RgbBorderPainter({required this.progress, required this.spin, required this.radius});

  final double progress;
  final double spin;
  final double radius;

  static const _rainbow = <Color>[
    Color(0xFFFF1744),
    Color(0xFFFFEA00),
    Color(0xFF00E676),
    Color(0xFF00E5FF),
    Color(0xFF2979FF),
    Color(0xFFD500F9),
    Color(0xFFFF1744),
  ];

  static Path? _cachePath;
  static PathMetric? _cacheMetric;
  static Size? _cacheSize;
  static double? _cacheRadius;

  @override
  void paint(Canvas canvas, Size size) {
    const w = 4.5;
    final rect = (Offset.zero & size).deflate(w / 2);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius - w / 2));
    // The outline only depends on size/radius, so measure it once instead of every frame
    if (_cachePath == null || _cacheSize != size || _cacheRadius != radius) {
      _cachePath = Path()..addRRect(rrect);
      _cacheMetric = _cachePath!.computeMetrics().first;
      _cacheSize = size;
      _cacheRadius = radius;
    }
    final full = _cachePath!;

    // faint track
    canvas.drawPath(
      full,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..color = Colors.white.withValues(alpha: 0.10),
    );
    if (progress <= 0) return;

    // progress part (clockwise from the top-left)
    final metric = _cacheMetric!;
    final part = metric.extractPath(0, metric.length * progress);

    final shader = SweepGradient(
      colors: _rainbow,
      transform: GradientRotation(spin * 6.2831853),
    ).createShader(Offset.zero & size);

    // glow
    canvas.drawPath(
      part,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w + 6
        ..strokeCap = StrokeCap.round
        ..shader = shader
        ..color = Colors.white.withValues(alpha: 0.22),
    );
    canvas.drawPath(
      part,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_RgbBorderPainter old) =>
      old.progress != progress || old.spin != spin || old.radius != radius;
}

/// Deepens a color: pastel colors wash out against a black background.
Color _deepen(Color c, {double minSat = 0.6, double light = 0.36}) {
  final h = HSLColor.fromColor(c);
  return h
      .withSaturation(math.max(h.saturation, minSat).clamp(0.0, 1.0))
      .withLightness(light)
      .toColor();
}

/// Ambient background built from the thumbnail colors: a black base + 3 large colored lights
/// that drift slowly. Colors change smoothly when the song changes.
class _AmbientBackdrop extends StatefulWidget {
  const _AmbientBackdrop({required this.colors});

  final List<Color> colors;

  @override
  State<_AmbientBackdrop> createState() => _AmbientBackdropState();
}

class _AmbientBackdropState extends State<_AmbientBackdrop> with SingleTickerProviderStateMixin {
  // slow drifting lights: 15 fps is indistinguishable from 120 fps here
  late final ThrottledSpin _t = ThrottledSpin(this, period: const Duration(seconds: 30), fps: 15);

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deep = [for (final c in widget.colors) _deepen(c)];
    Widget blob(int i, Alignment Function(double t) pos, double size, double alpha) {
      return TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: deep[i]),
        duration: const Duration(milliseconds: 1400),
        curve: Curves.easeInOut,
        builder: (context, color, _) {
          final c = color ?? deep[i];
          return AnimatedBuilder(
            animation: _t,
            builder: (context, _) => Align(
              alignment: pos(_t.value * 2 * math.pi),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    c.withValues(alpha: alpha),
                    c.withValues(alpha: alpha * 0.45),
                    c.withValues(alpha: 0),
                  ], stops: const [0, 0.55, 1]),
                ),
              ),
            ),
          );
        },
      );
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // base: a much deeper, darker version of the primary color
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: Color.lerp(Colors.black, deep[0], 0.28)),
            duration: const Duration(milliseconds: 1400),
            builder: (context, c, _) => ColoredBox(color: c ?? Colors.black),
          ),
          blob(0, (t) => Alignment(-0.9 + 0.35 * math.sin(t), -0.8 + 0.25 * math.cos(t)), 640, 0.95),
          blob(1, (t) => Alignment(1.0 + 0.3 * math.cos(t), -0.1 + 0.3 * math.sin(t)), 600, 0.85),
          blob(2, (t) => Alignment(-0.2 + 0.5 * math.sin(t + 2), 0.9 + 0.2 * math.cos(t)), 640, 0.8),
          // black gradient at the bottom
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x66000000), Color(0xCC000000)],
                stops: [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
