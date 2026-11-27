/// Адрес API. Для эмулятора Android: `--dart-define=API_BASE=http://10.0.2.2:8000`.
class AppConfig {
  static const apiBase = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://localhost:8000',
  );

  static const demoLat = 59.9343;
  static const demoLon = 30.3351;
  static const nearbyRadiusM = 3000;

  static String get apiRoot {
    final value = apiBase.trim();
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  static Uri vehiclesSocket(String city) {
    final base = Uri.parse(apiRoot);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    return base.replace(scheme: scheme, path: '/ws/vehicles', queryParameters: {'city': city});
  }
}
