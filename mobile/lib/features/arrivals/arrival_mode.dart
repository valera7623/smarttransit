import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ArrivalMode { realtime, mixed }

/// «Только realtime» или «Realtime + расписание». Выбор переживает перезапуск.
class ArrivalModeController extends ChangeNotifier {
  static const _key = 'arrival_mode';

  ArrivalMode mode = ArrivalMode.mixed;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    mode = prefs.getString(_key) == 'realtime' ? ArrivalMode.realtime : ArrivalMode.mixed;
    notifyListeners();
  }

  Future<void> setMode(ArrivalMode next) async {
    mode = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, next == ArrivalMode.realtime ? 'realtime' : 'mixed');
  }
}
