import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Live Activity «Я в пути». На Android метод ничего не делает: там остаётся уведомление.
class TripLiveActivity {
  static const _channel = MethodChannel('smarttransit/live_activity');

  static Future<void> show({required String title, required String detail}) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>('show', {'title': title, 'detail': detail});
    } catch (error) {
      debugPrint('SmartTransit live activity skipped: $error');
    }
  }

  static Future<void> end() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>('end');
    } catch (_) {}
  }
}
