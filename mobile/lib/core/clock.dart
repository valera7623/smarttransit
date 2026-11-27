import 'dart:async';

import 'package:flutter/foundation.dart';

/// Единые «часы» интерфейса. Раз в секунду возраст телеметрии пересчитывается,
/// даже если сокет замолчал — бейджи стареют без нового пакета.
class AppClock extends ChangeNotifier {
  DateTime now = DateTime.now().toUtc();
  Duration _offset = Duration.zero;
  Timer? _timer;

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      now = DateTime.now().toUtc().add(_offset);
      notifyListeners();
    });
  }

  void sync(DateTime serverTime) {
    _offset = serverTime.toUtc().difference(DateTime.now().toUtc());
    now = DateTime.now().toUtc().add(_offset);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
