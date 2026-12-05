import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../core/network/api_client.dart';

class ScheduleSnapshot {
  const ScheduleSnapshot({required this.state, required this.message});

  final String state;
  final String message;

  factory ScheduleSnapshot.fromJson(Map<String, dynamic> json) {
    return ScheduleSnapshot(
      state: json['state'] as String? ?? 'absent',
      message: json['message'] as String? ?? '',
    );
  }
}

/// Пока импорт не закончен, экран поездки показывает message.
class ScheduleNotice extends ChangeNotifier {
  ScheduleSnapshot current = const ScheduleSnapshot(state: 'absent', message: '');
  Timer? _timer;
  bool _closed = false;

  bool get visible => current.state == 'loading' || current.state == 'partial';

  Future<void> start(ApiClient api) async {
    await refresh(api);
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) {
      if (current.state == 'ready') {
        _timer?.cancel();
        return;
      }
      refresh(api);
    });
  }

  Future<void> refresh(ApiClient api) async {
    try {
      current = await api.fetchScheduleStatus();
      if (!_closed) notifyListeners();
    } catch (error) {
      AppLog.error('schedule status', error);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}
