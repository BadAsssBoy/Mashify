import 'package:material_ui/material_ui.dart';

import '../services/appearance.dart';
import '../widgets/settings_kit.dart';

/// Colors and background of the app.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  static String _accentName(int v) {
    for (final c in Appearance.palette) {
      if (c.$2 == v) return c.$1;
    }
    return 'Custom';
  }

  static String _modeName(ThemeMode m) => switch (m) {
        ThemeMode.system => 'Device',
        ThemeMode.dark => 'Dark',
        ThemeMode.light => 'Light',
      };

  Future<void> _pickMode(BuildContext context) async {
    final a = Appearance.I;
    final v = await showChoiceSheet<ThemeMode>(
      context,
      title: 'Theme',
      selected: a.themeMode,
      options: const [
        (ThemeMode.system, 'Device', 'Follows your phone\'s dark or light setting'),
        (ThemeMode.dark, 'Dark', null),
        (ThemeMode.light, 'Light', null),
      ],
    );
    if (v != null) await a.setThemeMode(v);
  }

  Future<void> _pickAccent(BuildContext context) async {
    final a = Appearance.I;
    final v = await showChoiceSheet<int>(
      context,
      title: 'Accent color',
      selected: a.accent,
      options: [for (final c in Appearance.palette) (c.$2, c.$1, null)],
      leading: (value) => Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Color(value)),
      ),
    );
    if (v != null) await a.setAccent(v);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 26);
    return ListenableBuilder(
      listenable: Appearance.I,
      builder: (context, _) {
        final a = Appearance.I;
        return SettingsPage(
          title: 'Appearance',
          children: [
            SettingsGroup(
              title: 'Theme',
              children: [
                SettingsRow(
                  icon: Icons.brightness_6_outlined,
                  title: 'Theme',
                  subtitle: _modeName(a.themeMode),
                  onTap: () => _pickMode(context),
                ),
              ],
            ),
            gap,
            SettingsGroup(
              title: 'Colors',
              children: [
                SettingsSwitch(
                  icon: Icons.album_rounded,
                  title: 'Colors from the song',
                  subtitle: 'The accent follows the artwork of what is playing',
                  value: a.dynamicColors,
                  onChanged: (v) => a.setDynamicColors(v),
                ),
                SettingsRow(
                  icon: Icons.palette_outlined,
                  title: 'Accent color',
                  subtitle: a.dynamicColors
                      ? '${_accentName(a.accent)}, used before a song plays'
                      : _accentName(a.accent),
                  trailing: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Color(a.accent)),
                  ),
                  onTap: () => _pickAccent(context),
                ),
              ],
            ),
            gap,
            SettingsGroup(
              title: 'Background',
              children: [
                SettingsSwitch(
                  icon: Icons.contrast_rounded,
                  title: 'Pure black',
                  subtitle: 'Dark theme only. The deepest black, saves battery on OLED screens',
                  value: a.pureBlack,
                  onChanged: (v) => a.setPureBlack(v),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
