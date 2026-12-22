import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../network/app_error_handler.dart';

/// Corrected instants and IST calendar values. Backend rules remain the
/// authority for expiry, meal cutoffs and other sensitive decisions.
class TimeService {
  static const istOffset = Duration(hours: 5, minutes: 30);
  static const _cacheKey = 'time_service_cache_v1';
  static const _maxSleepDrift = Duration(seconds: 30);
  static const _maxWallJump = Duration(days: 30);
  static const _maxCacheAge = Duration(hours: 24);
  static final RegExp _httpDatePattern = RegExp(
    r'^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),\s+'
    r'(\d{1,2})\s+'
    r'(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+'
    r'(\d{4})\s+'
    r'(\d{2}):(\d{2}):(\d{2})\s+'
    r'(?:GMT|UTC|\+0000)$',
  );
  static const Map<String, int> _httpMonths = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };
  static final _defaultPrimaryUri = Uri.parse(
    'https://worldtimeapi.org/api/timezone/Asia/Kolkata',
  );
  static final _defaultFallbackUri = Uri.parse(
    '${const String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://pwrptlrltsjqbxbtgfdq.supabase.co')}/rest/v1/',
  );

  static int _offset = 0;
  static bool _synced = false;
  static bool _autoResyncEnabled = false;
  static Future<void>? _initialization;
  static DateTime? _anchor;
  static DateTime? _anchorDeviceUtc;
  static final Stopwatch _elapsed = Stopwatch();

  static http.Client Function() _clientFactory = http.Client.new;
  static DateTime Function() _clock = DateTime.now;
  static Uri _primaryUri = _defaultPrimaryUri;
  static Uri _fallbackUri = _defaultFallbackUri;
  static Duration _requestTimeout = const Duration(seconds: 5);

  static bool get hasSynced => _synced;
  static bool get shouldAutoResync => _autoResyncEnabled;

  @visibleForTesting
  static void configureForTesting({
    http.Client Function()? clientFactory,
    DateTime Function()? clock,
    Uri? primaryUri,
    Uri? fallbackUri,
    Duration? requestTimeout,
  }) {
    if (clientFactory != null) _clientFactory = clientFactory;
    if (clock != null) _clock = clock;
    if (primaryUri != null) _primaryUri = primaryUri;
    if (fallbackUri != null) _fallbackUri = fallbackUri;
    if (requestTimeout != null) _requestTimeout = requestTimeout;
  }

  @visibleForTesting
  static void resetForTesting() {
    _offset = 0;
    _synced = false;
    _autoResyncEnabled = false;
    _initialization = null;
    _anchor = null;
    _anchorDeviceUtc = null;
    _elapsed
      ..stop()
      ..reset();
    _clientFactory = http.Client.new;
    _clock = DateTime.now;
    _primaryUri = _defaultPrimaryUri;
    _fallbackUri = _defaultFallbackUri;
    _requestTimeout = const Duration(seconds: 5);
  }

  static Future<void> init() {
    _autoResyncEnabled = true;
    if (_synced) return Future<void>.value();
    return _initialization ??= _sync();
  }

  static Future<void> resync() {
    _autoResyncEnabled = true;
    return _initialization ??= _sync();
  }

  static void _setAnchor(DateTime instant, {required DateTime deviceUtc}) {
    _anchor = instant.toUtc();
    _anchorDeviceUtc = deviceUtc.toUtc();
    _elapsed
      ..reset()
      ..start();
  }

  static Future<void> _sync() async {
    if (_anchor == null) {
      await _loadCachedOffset();
      final now = _clock().toUtc();
      _setAnchor(now.add(Duration(milliseconds: _offset)), deviceUtc: now);
    }
    http.Client? client;
    try {
      client = _clientFactory();
      DateTime? corrected;
      final primaryLatency = Stopwatch()..start();
      http.Response? primaryResponse;
      try {
        primaryResponse = await client
            .get(_primaryUri)
            .timeout(_requestTimeout);
        if (primaryResponse.statusCode == 200) {
          final data = jsonDecode(primaryResponse.body) as Map<String, dynamic>;
          final serverTime = DateTime.parse(data['datetime'] as String).toUtc();
          corrected = serverTime.add(
            Duration(microseconds: primaryLatency.elapsedMicroseconds ~/ 2),
          );
        }
      } catch (_) {
        // Fall through to HTTP Date header fallback.
      }

      if (corrected == null && primaryResponse != null) {
        final headerDate = parseHttpDate(primaryResponse.headers['date']);
        if (headerDate != null) {
          corrected = headerDate.add(
            Duration(microseconds: primaryLatency.elapsedMicroseconds ~/ 2),
          );
        }
      }

      if (corrected == null) {
        final fallbackLatency = Stopwatch()..start();
        final fallbackResponse = await client
            .head(_fallbackUri)
            .timeout(_requestTimeout);
        final headerDate = parseHttpDate(fallbackResponse.headers['date']);
        if (headerDate == null) {
          throw StateError(
            'Time fallback missing Date header (${fallbackResponse.statusCode})',
          );
        }
        corrected = headerDate.add(
          Duration(microseconds: fallbackLatency.elapsedMicroseconds ~/ 2),
        );
      }

      final now = _clock().toUtc();
      _offset = corrected.difference(now).inMilliseconds;
      _setAnchor(corrected, deviceUtc: now);
      _synced = true;
      await _cacheOffset();
    } catch (error) {
      reportAppError(error, source: 'Time sync; using cached or device time');
    } finally {
      client?.close();
      _initialization = null;
    }
  }

  static Future<void> _loadCachedOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await prefs.remove(_cacheKey);
        return;
      }
      final offset = decoded['offset_ms'];
      final timestamp = decoded['saved_at_ms'];
      if (offset is! int || timestamp is! int) {
        await prefs.remove(_cacheKey);
        return;
      }
      final age = _clock().toUtc().millisecondsSinceEpoch - timestamp;
      if (age < 0 ||
          age >= _maxCacheAge.inMilliseconds ||
          offset.abs() > _maxWallJump.inMilliseconds) {
        _offset = 0;
        await prefs.remove(_cacheKey);
        return;
      }
      _offset = offset;
    } catch (error) {
      _offset = 0;
      reportAppError(error, source: 'Load cached time');
    }
  }

  static Future<void> _cacheOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'offset_ms': _offset,
          'saved_at_ms': _clock().toUtc().millisecondsSinceEpoch,
        }),
      );
    } catch (error) {
      reportAppError(error, source: 'Cache time');
    }
  }

  @visibleForTesting
  static DateTime? parseHttpDate(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    final match = _httpDatePattern.firstMatch(trimmed);
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = _httpMonths[match.group(2)!]!;
    final year = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    final parsed = DateTime.utc(year, month, day, hour, minute, second);
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day ||
        parsed.hour != hour ||
        parsed.minute != minute ||
        parsed.second != second) {
      return null;
    }
    return parsed;
  }

  /// A real UTC instant. Uses a monotonic stopwatch during normal active use
  /// and falls back to bounded wall-clock extrapolation after OS sleep.
  static DateTime nowUtc() {
    final anchor = _anchor;
    final anchorDevice = _anchorDeviceUtc;
    final deviceNow = _clock().toUtc();
    if (anchor == null || anchorDevice == null) return deviceNow;
    final monotonic = anchor.add(_elapsed.elapsed);
    final wallDelta = deviceNow.difference(anchorDevice);
    final drift = wallDelta - _elapsed.elapsed;
    if (drift > _maxSleepDrift && wallDelta <= _maxWallJump) {
      return anchor.add(wallDelta);
    }
    return monotonic;
  }

  /// IST calendar fields, flagged UTC to avoid the device timezone and DST.
  /// Use [nowUtc] for comparisons against database timestamps.
  static DateTime now() => toIstWallClock(nowUtc());

  static DateTime toIstWallClock(DateTime instant) =>
      instant.toUtc().add(istOffset);

  static DateTime? parseIst(Object? timestamp) {
    final text = timestamp?.toString().trim();
    if (text == null || text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    final utc = parsed.isUtc
        ? parsed
        : DateTime.utc(
            parsed.year,
            parsed.month,
            parsed.day,
            parsed.hour,
            parsed.minute,
            parsed.second,
            parsed.millisecond,
            parsed.microsecond,
          );
    return toIstWallClock(utc);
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
