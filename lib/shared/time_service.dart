import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Synchronizes with external time API for accurate IST (Indian Standard Time).
/// 
/// Uses WorldTimeAPI with a graceful fallback: if the API is unreachable
/// (offline, rate-limited), the last known offset is loaded from
/// SharedPreferences cache so the app doesn't block at startup.
class TimeService {
  static int _offset = 0;
  static bool _isInitialized = false;

  static const String _offsetCacheKey = 'time_service_offset_ms';
  static const String _offsetTimestampKey = 'time_service_offset_timestamp';

  static Future<void> init() async {
    if (_isInitialized) return;

    // Load cached offset first so we have a sensible fallback immediately
    await _loadCachedOffset();

    try {
      final startTime = DateTime.now().millisecondsSinceEpoch;
      // Using WorldTimeAPI, defaulting to Indian Standard Time (Asia/Kolkata) since this is a PG app in India.
      final response = await http
          .get(Uri.parse('https://worldtimeapi.org/api/timezone/Asia/Kolkata'))
          .timeout(const Duration(seconds: 5));
          
      if (response.statusCode == 200) {
        final endTime = DateTime.now().millisecondsSinceEpoch;
        final latency = (endTime - startTime) ~/ 2;
        final data = json.decode(response.body);
        
        final serverTime = DateTime.parse(data['datetime']).millisecondsSinceEpoch;
        // The local time at the moment the server processed the request is roughly now minus latency
        final localTimeAtServerProcess = DateTime.now().millisecondsSinceEpoch - latency;
        
        _offset = serverTime - localTimeAtServerProcess;
        _isInitialized = true;
        debugPrint('Time synced. Offset from local clock: $_offset ms');

        // Cache the offset for offline fallback
        await _cacheOffset(_offset);
      }
    } catch (e) {
      debugPrint('Failed to sync time from server, using ${_offset != 0 ? "cached" : "local device"} time. Error: $e');
      // Even on failure, mark as initialized so we don't retry and block again
      _isInitialized = true;
    }
  }

  /// Loads the last known clock offset from SharedPreferences.
  static Future<void> _loadCachedOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedOffset = prefs.getInt(_offsetCacheKey);
      final cachedTimestamp = prefs.getInt(_offsetTimestampKey);

      if (cachedOffset != null && cachedTimestamp != null) {
        // Only use cache if it's less than 24 hours old
        final age = DateTime.now().millisecondsSinceEpoch - cachedTimestamp;
        if (age < const Duration(hours: 24).inMilliseconds) {
          _offset = cachedOffset;
          debugPrint('Loaded cached time offset: $_offset ms (age: ${age ~/ 1000}s)');
        } else {
          debugPrint('Cached time offset expired (age: ${age ~/ 1000}s), ignoring.');
        }
      }
    } catch (e) {
      debugPrint('Failed to load cached time offset: $e');
    }
  }

  /// Persists the clock offset to SharedPreferences.
  static Future<void> _cacheOffset(int offset) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_offsetCacheKey, offset);
      await prefs.setInt(_offsetTimestampKey, DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('Failed to cache time offset: $e');
    }
  }

  /// The real current instant (UTC), corrected by the server clock offset.
  ///
  /// Use this when comparing against / diffing with server-generated
  /// timestamps such as `created_at` (e.g. "5m ago" labels).
  static DateTime nowUtc() => DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch + _offset,
        isUtc: true,
      );

  /// IST wall-clock time, independent of the device timezone.
  ///
  /// NOTE: the returned value is flagged `isUtc` but its fields hold IST
  /// wall-clock values. Use it for formatting dates/months, building
  /// IST-encoded values, and comparing against other IST wall-clock values
  /// built with [DateTime.utc]. Do NOT diff it against real instants — use
  /// [nowUtc] for that.
  static DateTime now() =>
      nowUtc().add(const Duration(hours: 5, minutes: 30));

  /// Builds an IST wall-clock value comparable with [now].
  static DateTime istWallClock(int year, int month, int day,
          [int hour = 0, int minute = 0]) =>
      DateTime.utc(year, month, day, hour, minute);
}
