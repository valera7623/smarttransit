import 'package:shared_preferences/shared_preferences.dart';

/// Звук и вибрация предупреждений. Читается и экраном, и фоновым изолятом.
class TripSettings {
  static const soundKey = 'trip_sound';
  static const vibrationKey = 'trip_vibration';

  final bool sound;
  final bool vibration;

  const TripSettings({this.sound = true, this.vibration = true});

  static Future<TripSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return TripSettings(
      sound: prefs.getBool(soundKey) ?? true,
      vibration: prefs.getBool(vibrationKey) ?? true,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(soundKey, sound);
    await prefs.setBool(vibrationKey, vibration);
  }
}
