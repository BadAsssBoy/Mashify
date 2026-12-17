import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Look of the app: accent color, "colors from the song" and pure black background.
class Appearance extends ChangeNotifier {
  Appearance._();

  static final Appearance I = Appearance._();

  static const _accentKey = 'appearance_accent';
  static const _dynamicKey = 'appearance_dynamic';
  static const _blackKey = 'appearance_black';
  static const _modeKey = 'appearance_mode';

  static const defaultAccent = 0xFF8B6CFF;

  /// Name and color value of the accent choices.
  static const List<(String, int)> palette = [
    ('Violet', 0xFF8B6CFF),
    ('Blue', 0xFF3D8BFF),
    ('Teal', 0xFF14B8A6),
    ('Green', 0xFF34C759),
    ('Yellow', 0xFFFFC400),
    ('Orange', 0xFFFF7A1A),
    ('Red', 0xFFFF4D5E),
    ('Pink', 0xFFFF5CA8),
  ];

  int accent = defaultAccent;

  /// The accent follows the artwork of the current song.
  bool dynamicColors = true;

  /// Which theme to use: follow the device, or always dark / always light.
  ThemeMode themeMode = ThemeMode.dark;

  /// Background is pure black instead of the deep blue-black.
  bool pureBlack = false;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      accent = p.getInt(_accentKey) ?? defaultAccent;
      dynamicColors = p.getBool(_dynamicKey) ?? true;
      pureBlack = p.getBool(_blackKey) ?? false;
      final m = p.getString(_modeKey);
      themeMode = ThemeMode.values.firstWhere((e) => e.name == m, orElse: () => ThemeMode.dark);
    } catch (e) {
      debugPrint('[Mashify] appearance load failed: $e');
    }
  }

  Future<void> setAccent(int v) async {
    accent = v;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setInt(_accentKey, v);
    } catch (_) {}
  }

  Future<void> setDynamicColors(bool v) async {
    dynamicColors = v;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setBool(_dynamicKey, v);
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode = m;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(_modeKey, m.name);
    } catch (_) {}
  }

  Future<void> setPureBlack(bool v) async {
    pureBlack = v;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setBool(_blackKey, v);
    } catch (_) {}
  }
}
