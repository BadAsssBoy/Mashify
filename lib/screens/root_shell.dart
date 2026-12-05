import 'package:material_ui/material_ui.dart';

import '../widgets/mini_player.dart';
import '../widgets/update_sheet.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';

/// Niche Home / Search tab, tar upore mini player.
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
    // App khulle kichukkhon pore notun version ache kina dekhi
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (mounted) checkForUpdate(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          HomeScreen(onSearchTap: () => setState(() => _tab = 1)),
          const SearchScreen(),
          const LibraryScreen(),
          const ProfileScreen(),
        ],
      ),
      bottomNavigationBar: keyboardOpen
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: MiniPlayer(),
                ),
                NavigationBar(
                  height: 64,
                  backgroundColor: const Color(0xFF0E0E14),
                  indicatorColor: cs.primary.withValues(alpha: 0.18),
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: 'Home',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.search_rounded),
                      selectedIcon: Icon(Icons.search_rounded),
                      label: 'Search',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.library_music_outlined),
                      selectedIcon: Icon(Icons.library_music_rounded),
                      label: 'Library',
                    ),
                    NavigationDestination(
                      icon: _LogoIcon(selected: false),
                      selectedIcon: _LogoIcon(selected: true),
                      label: 'Profile',
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// Nav bar e Mashify logo — selected hole ring dekhay.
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
