import 'package:material_ui/material_ui.dart';

import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../services/player_controller.dart';
import '../widgets/glass.dart';
import '../widgets/mini_player.dart';
import '../widgets/offline_banner.dart';
import '../services/quality.dart';
import '../widgets/update_sheet.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import '../core/theme.dart';

/// Home / Search tabs at the bottom, with the mini player above them.
class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    // Check for a new version a little after the app opens
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (mounted && PlaybackPrefs.updateCheck) checkForUpdate(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    // area of the nav + mini player (blocks taps so they don't reach the cards behind)
    final barH = MediaQuery.paddingOf(context).bottom +
        10 +
        70 +
        (PlayerScope.of(context).current != null ? 8 + 76 : 0);

    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          Theme(
            data: Theme.of(context).copyWith(scaffoldBackgroundColor: Colors.transparent),
            child: IndexedStack(
              index: _tab,
              // hidden tabs must not keep running their animations (battery / heat)
              children: [
                for (final (i, page) in [
                  HomeScreen(onSearchTap: () => setState(() => _tab = 1)),
                  const SearchScreen(),
                  const LibraryScreen(),
                  const ProfileScreen(),
                ].indexed)
                  TickerMode(enabled: i == _tab, child: page),
              ],
            ),
          ),
          const OfflineBanner(),
          if (!keyboardOpen)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: barH,
              child: const Listener(
                behavior: HitTestBehavior.opaque,
                child: SizedBox.expand(),
              ),
            ),
        ],
      ),
      bottomNavigationBar: keyboardOpen
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: MiniPlayer(),
                    ),
                    _GlassNav(
                      selected: _tab,
                      onSelect: (i) => setState(() => _tab = i),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Mashify logo in the nav bar: shows a ring when selected.
class _LogoIcon extends StatelessWidget {
  const _LogoIcon({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 28,
      height: 28,
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? cs.primary : Colors.transparent, width: 2),
      ),
      child: Opacity(
        opacity: selected ? 1 : 0.75,
        child: ClipOval(child: Image.asset('assets/icon/icon.png', fit: BoxFit.cover)),
      ),
    );
  }
}

/// The pill indicator sits behind both the icon and the label.
class _NavItem extends StatelessWidget {
  const _NavItem({required this.selected, required this.label, required this.icon, required this.onTap});

  final bool selected;
  final String label;
  final Widget icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        height: 56,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconTheme(
              data: IconThemeData(color: selected ? cs.onSurface : cs.onSurfaceVariant),
              child: icon,
            ),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? cs.onSurface : cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Colored lights + shapes on a black background, so the glass bend/reflection is visible.
/// (Plain black areas give the glass nothing to bend, so more detail is kept at the bottom.)
class _Aurora extends StatelessWidget {
  const _Aurora();

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    Widget blob(Alignment a, Color c, double size, [double alpha = 0.6]) => Align(
          alignment: a,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                  colors: [
                    c.withValues(alpha: light ? alpha * 0.9 : alpha),
                    c.withValues(alpha: light ? alpha * 0.3 : alpha * 0.35),
                    c.withValues(alpha: 0),
                  ],
                  stops: const [0, 0.5, 1]),
            ),
          ),
        );
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          children: [
            blob(const Alignment(-1.1, -0.8), const Color(0xFF7C4DFF), 480),
            blob(const Alignment(1.2, -0.3), const Color(0xFF00B0FF), 440),
            blob(const Alignment(-0.9, 0.35), const Color(0xFFFF4081), 420),
            blob(const Alignment(1.0, 0.75), const Color(0xFF7C4DFF), 440),
            // separate colored cores below (behind the nav bar)
            blob(const Alignment(-0.85, 1.0), const Color(0xFF00E5FF), 260, 0.8),
            blob(const Alignment(-0.1, 1.05), const Color(0xFFFF4081), 280, 0.85),
            blob(const Alignment(0.9, 1.0), const Color(0xFFFFC400), 240, 0.7),
          ],
        ),
      ),
    );
  }
}

const _navItems = <(IconData?, IconData?, String)>[
  (Icons.house_outlined, Icons.house_rounded, 'Home'),
  (Icons.search_rounded, Icons.search_rounded, 'Search'),
  (Icons.queue_music_rounded, Icons.queue_music_rounded, 'Library'),
  (null, null, 'Mashify'),
];

/// A bar of glass plus a sliding glass lens on top (it slides when the tab changes, with a bounce).
class _GlassNav extends StatelessWidget {
  const _GlassNav({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  static const double _h = 70;
  static const double _pad = 4;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final w = cons.maxWidth;
      final itemW = (w - _pad * 2) / _navItems.length;
      final light = Theme.of(context).brightness == Brightness.light;
      // opaque: taps on the nav don't reach the cards behind it
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: SizedBox(
        height: _h,
        child: Stack(
          children: [
            // 1) the nav bar glass
            LiquidGlassLayer(
              settings: regularGlass(light),
              child: LiquidGlass(
                shape: const LiquidRoundedSuperellipse(borderRadius: 34),
                // touch glow follows the finger across the bar
                child: GlassGlow(
                hitTestBehavior: HitTestBehavior.translucent,
                glowColor: light ? Colors.black12 : Colors.white24,
                // light theme: a white wash on the glass, so it doesn't look gray
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(34),
                    color: light ? Colors.white.withValues(alpha: 0.55) : null,
                  ),
                  child: SizedBox(width: w, height: _h),
                ),
                ),
              ),
            ),
            // 2) the sliding glass lens (below the icons, so text isn't flipped or distorted)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutBack,
              left: _pad + itemW * selected,
              top: _pad,
              width: itemW,
              height: _h - _pad * 2,
              child: IgnorePointer(
                child: LiquidGlassLayer(
                  settings: LiquidGlassSettings.ios27Clear(tintAmount: 0.0),
                  child: LiquidGlass(
                    shape: const LiquidRoundedSuperellipse(borderRadius: 30),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(30),
                        // a faint wash so the selected tab reads on both backgrounds
                        // light mode: a white lens (a dark wash looked like a muddy blob)
                        color: Theme.of(context).brightness == Brightness.light
                            ? Colors.white.withValues(alpha: 0.55)
                            : AppTheme.ink(0.06),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 3) icons + labels (on top, sharp)
            Padding(
              padding: const EdgeInsets.all(_pad),
              child: Row(
                children: [
                  for (final (i, d) in _navItems.indexed)
                    Expanded(
                      child: _NavItem(
                        selected: selected == i,
                        label: d.$3,
                        icon: d.$1 == null
                            ? _LogoIcon(selected: selected == i)
                            : Icon(selected == i ? d.$2 : d.$1, size: 26),
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        ),
      );
    });
  }
}
