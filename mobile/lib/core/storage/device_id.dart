import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/data.dart';
import 'package:uuid/rng.dart';
import 'package:uuid/uuid.dart';

/// Гостевой ключ избранного. Это не вход и не пароль.
///
/// Новый идентификатор — UUIDv4 из криптостойкого генератора.
/// Уже записанный UUID остаётся: приложение с первой версии кладёт сюда UUID,
/// и сервер принимает только такой формат. Короткое или битое значение
/// заменяется новым. Перенести избранное с такого ключа нельзя: сервер его не берёт.
class DeviceIdStore {
  static const _key = 'device_id';
  static final Uuid _ids = Uuid(goptions: GlobalOptions(CryptoRNG()));
  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  Future<String> load() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_key);
    if (existing != null && _uuid.hasMatch(existing)) return existing;
    final created = _ids.v4();
    await prefs.setString(_key, created);
    return created;
  }
}
