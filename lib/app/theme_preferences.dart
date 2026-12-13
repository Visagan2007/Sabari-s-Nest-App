import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/network/app_error_handler.dart';

class ThemePreferences {
  static const _storageKey = 'app_theme_mode';
  SharedPreferences? _preferences;

  Future<ThemeMode> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      _preferences = preferences;
      return switch (preferences.getString(_storageKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (error) {
      reportAppError(error, source: 'Load theme preference');
      return ThemeMode.system;
    }
  }

  Future<void> save(ThemeMode mode) async {
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      _preferences = preferences;
      final saved = await preferences.setString(_storageKey, mode.name);
      if (!saved) {
        debugPrint('Unable to save theme preference');
      }
    } catch (error) {
      reportAppError(error, source: 'Save theme preference');
    }
  }
}
