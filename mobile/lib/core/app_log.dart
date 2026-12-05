import 'package:flutter/foundation.dart';

/// Кольцо последних сбоев фида, расписания и поездки. В консоли — тот же текст.
class AppLog {
  static const int limit = 20;
  static final List<String> recent = [];

  static void error(String where, Object error) {
    final line = '$where: $error';
    recent.add(line);
    if (recent.length > limit) {
      recent.removeRange(0, recent.length - limit);
    }
    debugPrint('SmartTransit $line');
  }
}
