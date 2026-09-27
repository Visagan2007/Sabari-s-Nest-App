import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

class TimeService {
  static int _offset = 0;
  static bool _isInitialized = false;

  static Future<void> init() async {
    if (_isInitialized) return;
    try {
      final startTime = DateTime.now().millisecondsSinceEpoch;
      // Using WorldTimeAPI, defaulting to Indian Standard Time (Asia/Kolkata) since this is a PG app in India.
      final response = await http
          .get(Uri.parse('http://worldtimeapi.org/api/timezone/Asia/Kolkata'))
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
      }
    } catch (e) {
      debugPrint('Failed to sync time from server, using local device time. Error: $e');
    }
  }

  /// Returns the current synchronized time
  static DateTime now() {
    return DateTime.now().add(Duration(milliseconds: _offset));
  }
}
