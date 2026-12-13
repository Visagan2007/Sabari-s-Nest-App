import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../network/app_error_handler.dart';

/// Corrected instants and IST calendar values. Backend rules remain the
/// authority for expiry, meal cutoffs and other sensitive decisions.
class TimeService {
  static const istOffset = Duration(hours: 5, minutes: 30);
  static const _offsetCacheKey = 'time_service_offset_ms';
  static const _offsetTimestampKey = 'time_service_offset_timestamp';
  static int _offset = 0;
  static Future<void>? _initialization;
  static DateTime? _anchor;
  static final Stopwatch _elapsed = Stopwatch();

  static Future<void> init() => _initialization ??= _sync();

  static void _setAnchor(DateTime instant) {
    _anchor = instant.toUtc();
    _elapsed
      ..reset()
      ..start();
  }

  static Future<void> _sync() async {
    await _loadCachedOffset();
    _setAnchor(DateTime.now().toUtc().add(Duration(milliseconds: _offset)));
    final client = http.Client();
    final latency = Stopwatch()..start();
    try {
      final response = await client
          .get(Uri.parse('https://worldtimeapi.org/api/timezone/Asia/Kolkata'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        throw StateError('Time service returned ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final serverTime = DateTime.parse(data['datetime'] as String).toUtc();
      final corrected = serverTime.add(
        Duration(microseconds: latency.elapsedMicroseconds ~/ 2),
      );
      _offset = corrected.difference(DateTime.now().toUtc()).inMilliseconds;
      _setAnchor(corrected);
      await _cacheOffset();
    } catch (error) {
      reportAppError(error, source: 'Time sync; using cached or device time');
    } finally {
      client.close();
    }
  }

  static Future<void> _loadCachedOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final offset = prefs.getInt(_offsetCacheKey);
      final timestamp = prefs.getInt(_offsetTimestampKey);
      if (offset == null || timestamp == null) return;
      final age = DateTime.now().millisecondsSinceEpoch - timestamp;
      if (age >= 0 && age < const Duration(hours: 24).inMilliseconds) {
        _offset = offset;
      }
    } catch (error) {
      reportAppError(error, source: 'Load cached time');
    }
  }

  static Future<void> _cacheOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_offsetCacheKey, _offset);
      await prefs.setInt(
        _offsetTimestampKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (error) {
      reportAppError(error, source: 'Cache time');
    }
  }

  /// A real UTC instant. A monotonic clock prevents device clock changes
  /// from shifting the clock after synchronization in this session.
  static DateTime nowUtc() =>
      _anchor?.add(_elapsed.elapsed) ?? DateTime.now().toUtc();

  /// IST calendar fields, flagged UTC to avoid the device timezone and DST.
  /// Use [nowUtc] for comparisons against database timestamps.
  static DateTime now() => toIstWallClock(nowUtc());

  static DateTime toIstWallClock(DateTime instant) =>
      instant.toUtc().add(istOffset);

  static DateTime? parseIst(Object? timestamp) {
    final instant = timestamp == null
        ? null
        : DateTime.tryParse(timestamp.toString());
    return instant == null ? null : toIstWallClock(instant);
  }

  static DateTime istWallClock(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
  ]) => DateTime.utc(year, month, day, hour, minute);

  /// Converts selected IST fields to the UTC instant sent to Postgres.
  static DateTime utcFromIst(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
  ]) => istWallClock(year, month, day, hour, minute).subtract(istOffset);
}
