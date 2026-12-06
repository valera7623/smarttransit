import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_log.dart';
import '../../core/network/api_client.dart';
import 'auth_session.dart';

class AuthController extends ChangeNotifier {
  AuthController({required this.api});

  final ApiClient api;
  AuthSession? session;
  bool busy = false;
  String? error;

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token');
    if (token == null || token.isEmpty) return;
    api.token = token;
    try {
      final me = await api.me();
      session = me.copyWith(token: token);
    } on ApiException catch (exc) {
      if (exc.status == 401) {
        api.token = null;
        await prefs.remove('auth_token');
      }
    } catch (_) {
      // Сеть пропала на старте: токен оставляем и проверим его позже.
      session = AuthSession(token: token, userId: 0, email: '', name: '');
    }
    notifyListeners();
  }

  Future<void> refresh() async {
    if (api.token == null) return;
    try {
      final me = await api.me();
      session = me.copyWith(token: api.token);
      notifyListeners();
    } on ApiException catch (exc) {
      if (exc.status == 401) await logout();
    } catch (_) {}
  }

  Future<bool> register(String email, String name, String password, {required String consentVersion}) {
    final problem = _validate(email, password, name: name);
    if (problem != null) {
      error = problem;
      notifyListeners();
      return Future.value(false);
    }
    if (consentVersion.isEmpty) {
      error = 'Откройте текст согласия и отметьте его отдельно';
      notifyListeners();
      return Future.value(false);
    }
    return _store(() => api.register(email, name, password, consentVersion: consentVersion));
  }

  Future<String?> acceptConsent(String consentVersion) async {
    try {
      final next = await api.acceptConsent(consentVersion);
      session = next.copyWith(token: api.token);
      notifyListeners();
      return 'Согласие сохранено';
    } on ApiException catch (exc) {
      return exc.message;
    } catch (error) {
      AppLog.error('auth consent', error);
      return 'Не удалось сохранить согласие';
    }
  }

  Future<String?> withdrawConsent() async {
    try {
      await api.withdrawConsent();
    } on ApiException catch (exc) {
      if (exc.status != 401) return exc.message;
    } catch (error) {
      AppLog.error('auth withdraw', error);
      return 'Не удалось отозвать согласие';
    }
    await logout();
    return 'Согласие отозвано, данные аккаунта удалены';
  }

  Future<bool> login(String email, String password) {
    final problem = _validate(email, password);
    if (problem != null) {
      error = problem;
      notifyListeners();
      return Future.value(false);
    }
    return _store(() => api.login(email, password));
  }

  Future<String?> resend() async {
    try {
      final next = await api.resendConfirmation();
      session = next.copyWith(token: api.token);
      notifyListeners();
      if (next.emailVerified) return 'Почта уже подтверждена';
      if (next.emailSent) return 'Письмо отправлено. Проверьте почту';
      return 'Письмо не ушло. Ссылка подтверждения записана в лог сервера';
    } on ApiException catch (exc) {
      return exc.message;
    } catch (error) {
      AppLog.error('auth resend', error);
      return 'Не удалось отправить письмо';
    }
  }

  Future<String?> changePassword(String current, String next) async {
    if (next.length < 8) return 'Пароль должен быть от 8 символов';
    if (current == next) return 'Новый пароль совпадает с текущим';
    try {
      final updated = await api.changePassword(current, next);
      api.token = updated.token;
      session = updated;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', updated.token);
      notifyListeners();
      return 'Пароль изменён. На других устройствах нужно войти заново';
    } on ApiException catch (exc) {
      return exc.message;
    } catch (error) {
      AppLog.error('auth password', error);
      return 'Не удалось сменить пароль';
    }
  }

  Future<void> logout() async {
    session = null;
    api.token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    notifyListeners();
  }

  Future<String?> logoutEverywhere() async {
    try {
      await api.logoutAll();
    } on ApiException catch (exc) {
      if (exc.status != 401) return exc.message;
    } catch (_) {
      return 'Не удалось завершить сессии. Проверьте сеть';
    }
    await logout();
    return 'Вы вышли на всех устройствах';
  }

  String? _validate(String email, String password, {String? name}) {
    final trimmed = email.trim();
    final domain = trimmed.contains('@') ? trimmed.split('@').last : '';
    if (!trimmed.contains('@') || !domain.contains('.') || trimmed.contains(' ')) {
      return 'Нужна настоящая почта';
    }
    if (password.length < 8) return 'Пароль должен быть от 8 символов';
    if (name != null && name.trim().isEmpty) return 'Как к вам обращаться?';
    return null;
  }

  Future<bool> _store(Future<AuthSession> Function() call) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      final next = await call();
      api.token = next.token;
      session = next;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', next.token);
      return true;
    } on ApiException catch (exc) {
      error = exc.message;
      return false;
    } catch (_) {
      error = 'Не удалось связаться с сервером';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
