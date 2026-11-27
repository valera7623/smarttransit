import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Тема, табло на заблокированном экране и остановки виджета.
class DisplaySettings extends ChangeNotifier {
  static const _themeKey = 'theme_mode';
  static const _lockKey = 'lock_arrivals';
  static const _stopsKey = 'widget_stops';
  static const _seenKey = 'seen_onboarding';

  ThemeMode themeMode = ThemeMode.system;
  bool lockScreenArrivals = false;
  List<int> widgetStopIds = const [];
  bool seenOnboarding = false;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    themeMode = switch (prefs.getString(_themeKey)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    lockScreenArrivals = prefs.getBool(_lockKey) ?? false;
    widgetStopIds = [
      for (final part in (prefs.getString(_stopsKey) ?? '').split(','))
        if (int.tryParse(part) != null) int.parse(part),
    ];
    seenOnboarding = prefs.getBool(_seenKey) ?? false;
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
  }

  Future<void> setLockScreen(bool value) async {
    lockScreenArrivals = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_lockKey, value);
  }

  Future<void> toggleWidgetStop(int stopId) async {
    final next = [...widgetStopIds];
    if (next.contains(stopId)) {
      next.remove(stopId);
    } else if (next.length < 3) {
      next.add(stopId);
    }
    widgetStopIds = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_stopsKey, next.join(','));
  }

  Future<void> completeOnboarding() async {
    seenOnboarding = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_seenKey, true);
  }
}
