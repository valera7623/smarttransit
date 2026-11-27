import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';

import '../../core/config.dart';
import '../../core/network/api_client.dart';
import '../favorites/favorites_controller.dart';
import '../stops/stop.dart';
import 'display_settings.dart';

const _boardChannel = 'smarttransit_board';
const _boardNotification = 882;

final FlutterLocalNotificationsPlugin _boardNotifications = FlutterLocalNotificationsPlugin();

/// Обновляет виджет рабочего стола и, если включено, строку на заблокированном экране.
Future<void> refreshArrivalsBoard({
  required ApiClient api,
  required FavoritesController favorites,
  required DisplaySettings display,
}) async {
  final chosen = _chosenStops(favorites.stops, display.widgetStopIds);
  final lines = <String>[];
  for (final stop in chosen) {
    try {
      final arrivals = await api.fetchArrivals(stop.id);
      final preview = arrivals.where((item) => item.etaSeconds != null).take(2).toList();
      if (preview.isEmpty) {
        lines.add(stop.name);
      } else {
        final times = preview.map((item) => '${item.routeShortName} ${_minutes(item.etaSeconds)}').join(', ');
        lines.add('${stop.name}: $times');
      }
    } catch (_) {
      lines.add('${stop.name}: нет связи');
    }
  }
  final title = chosen.isEmpty ? 'SmartTransit' : 'Ближайшие прибытия';
  final body = lines.isEmpty ? 'Добавьте остановку в избранное' : lines.join('\n');
  try {
    // iOS-виджет читает ту же группу и сам повторяет запрос, пока приложение закрыто.
    await HomeWidget.setAppGroupId('group.ru.smarttransit.smartTransit');
    await HomeWidget.saveWidgetData<String>('widget_title', title);
    await HomeWidget.saveWidgetData<String>('widget_body', body);
    await HomeWidget.saveWidgetData<String>('widget_api_base', AppConfig.apiRoot);
    await HomeWidget.saveWidgetData<String>('widget_city', api.city);
    await HomeWidget.saveWidgetData<String>(
      'widget_stops',
      jsonEncode([
        for (final stop in chosen) {'id': stop.id, 'name': stop.name},
      ]),
    );
    await HomeWidget.updateWidget(
      androidName: 'ArrivalsWidgetProvider',
      iOSName: 'ArrivalsWidget',
      qualifiedAndroidName: 'ru.smarttransit.smart_transit.ArrivalsWidgetProvider',
    );
  } catch (_) {}
  if (!display.lockScreenArrivals) {
    await _boardNotifications.cancel(_boardNotification);
    return;
  }
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  const ios = DarwinInitializationSettings();
  await _boardNotifications.initialize(const InitializationSettings(android: android, iOS: ios));
  final androidPlugin = _boardNotifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  await androidPlugin?.createNotificationChannel(
    const AndroidNotificationChannel(_boardChannel, 'Табло остановок', importance: Importance.defaultImportance),
  );
  await _boardNotifications.show(
    _boardNotification,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        _boardChannel,
        'Табло остановок',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        visibility: NotificationVisibility.public,
        onlyAlertOnce: true,
        styleInformation: BigTextStyleInformation(body),
      ),
      iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: false),
    ),
  );
}

List<Stop> _chosenStops(List<Stop> stops, List<int> ids) {
  if (stops.isEmpty) return const [];
  if (ids.isEmpty) return stops.take(3).toList();
  final picked = [for (final id in ids) ...stops.where((stop) => stop.id == id)];
  return picked.take(3).toList();
}

String _minutes(int? seconds) {
  if (seconds == null) return 'нет прогноза';
  if (seconds < 60) return 'менее минуты';
  return '${(seconds / 60).round()} мин';
}
