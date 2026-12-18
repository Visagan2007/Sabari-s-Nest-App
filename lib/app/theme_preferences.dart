import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/network/app_error_handler.dart';

class ThemePreferences {
  static const _storageKey = 'app_theme_mode';
  SharedPreferences? _preferences;
  ThemeMode? _pendingMode;
  Future<void>? _saving;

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

  Future<void> save(ThemeMode mode) {
    _pendingMode = mode;
    return _saving ??= _drainSaves();
  }

  Future<void> _drainSaves() async {
    try {
      while (_pendingMode != null) {
        final mode = _pendingMode!;
        _pendingMode = null;
        await _writeMode(mode);
      }
    } finally {
      _saving = null;
    }
  }

  Future<void> _writeMode(ThemeMode mode) async {
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      _preferences = preferences;
      final saved = await preferences.setString(_storageKey, mode.name);
      if (!saved) {
        reportAppError(
          StateError('Unable to save theme preference'),
          source: 'Save theme preference',
        );
      }
    } catch (error) {
      reportAppError(error, source: 'Save theme preference');
    }
  }
}
