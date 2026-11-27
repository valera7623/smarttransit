import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';

import 'itinerary.dart';
import 'trip_alerts.dart';
import 'trip_persistence.dart';
import 'trip_store.dart';

const tripNotificationId = 880;
const tripAlertNotificationId = 881;
const tripChannelId = 'smarttransit_trip';
const tripAlertChannelId = 'smarttransit_trip_alert';
const stopTripAction = 'stop_trip';

final FlutterLocalNotificationsPlugin tripNotifications = FlutterLocalNotificationsPlugin();

/// Точка входа фонового изолята. Должна быть верхней функцией.
@pragma('vm:entry-point')
Future<void> tripNotificationBackground(NotificationResponse response) async {
  if (response.actionId == stopTripAction) {
    FlutterBackgroundService().invoke('stop');
  }
}

@pragma('vm:entry-point')
Future<bool> tripIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

@pragma('vm:entry-point')
Future<void> tripServiceOnStart(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await prepareTripNotifications();
  // На iOS поток геолокации держит основной изолят: его не замораживают в режиме location.
  if (service is! AndroidServiceInstance) return;
  await service.setAsForegroundService();
  final tracker = TripTracker();
  StreamSubscription<Position>? positions;
  service.on('stop').listen((_) async {
    await positions?.cancel();
    await TripStore.clear();
    await tripNotifications.cancel(tripAlertNotificationId);
    service.invoke('update', {'stopped': true});
    await _finish(service);
  });
  try {
    positions = Geolocator.getPositionStream(locationSettings: androidLocationSettings()).listen(
      (position) async {
        final event = await tracker.onPosition(position);
        if (event != null) service.invoke('update', event);
      },
      onError: (Object _) {
        service.invoke('update', {'error': 'Геолокация остановилась'});
      },
    );
  } catch (_) {
    service.invoke('update', {'error': 'Не удалось запустить слежение'});
    await _finish(service);
  }
}

/// Считает расстояние по уже построенной линии и обновляет уведомления.
class TripTracker {
  int legIndex = 0;
  String? lastAlert;
  String? _signature;

  Future<Map<String, dynamic>?> onPosition(Position position) async {
    final fresh = await TripStore.load();
    if (fresh == null || !fresh.riding) return {'stopped': true};
    final legs = fresh.itinerary.legs;
    if (legs.isEmpty) return null;
    final signature = tripSignature(fresh.itinerary);
    if (signature != _signature) {
      _signature = signature;
      legIndex = fresh.legIndex;
      lastAlert = null;
    }
    legIndex = legIndex.clamp(0, legs.length - 1);
    final leg = legs[legIndex];
    if (leg.path.isEmpty) return null;
    final meters = TripAlerts.remainingAlong(position.latitude, position.longitude, leg.path);
    final level = TripAlerts.levelFor(meters);
    final warning = TripAlerts.message(level, leg.toStopName);
    var status = warning ?? leg.instruction;
    if (meters < TripAlerts.advanceMeters && legIndex < legs.length - 1) {
      legIndex += 1;
      await TripStore.save(StoredTrip(itinerary: fresh.itinerary, legIndex: legIndex, riding: true));
      status = 'Дальше: ${legs[legIndex].instruction}';
      lastAlert = null;
    }
    status = '$status · ${meters.round()} м';
    final settings = await TripSettings.load();
    await showTripStatus(status);
    // Звук только при смене уровня, иначе уведомление дребезжит на каждом GPS.
    final alertKey = '${legIndex}_${level.name}';
    if (level != AlertLevel.none && alertKey != lastAlert) {
      lastAlert = alertKey;
      await showTripAlert(level, warning ?? status, settings);
    }
    return {'legIndex': legIndex, 'warning': warning, 'distanceM': meters, 'status': status};
  }
}

Future<void> configureTripService() async {
  await prepareTripNotifications();
  final service = FlutterBackgroundService();
  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: tripServiceOnStart,
      autoStart: false,
      isForegroundMode: true,
      notificationChannelId: tripChannelId,
      initialNotificationTitle: 'SmartTransit',
      initialNotificationContent: 'Поездка',
      foregroundServiceNotificationId: tripNotificationId,
      foregroundServiceTypes: [AndroidForegroundType.location],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: false,
      onForeground: tripServiceOnStart,
      onBackground: tripIosBackground,
    ),
  );
}

Future<void> prepareTripNotifications() async {
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  const ios = DarwinInitializationSettings();
  await tripNotifications.initialize(
    const InitializationSettings(android: android, iOS: ios),
    onDidReceiveNotificationResponse: (response) {
      if (response.actionId == stopTripAction) {
        FlutterBackgroundService().invoke('stop');
      }
    },
    onDidReceiveBackgroundNotificationResponse: tripNotificationBackground,
  );
  final androidPlugin = tripNotifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  await androidPlugin?.createNotificationChannel(
    const AndroidNotificationChannel(tripChannelId, 'Поездка', importance: Importance.low),
  );
  await androidPlugin?.createNotificationChannel(
    const AndroidNotificationChannel(
      tripAlertChannelId,
      'Пора выходить',
      importance: Importance.high,
      playSound: true,
    ),
  );
}

Future<void> showTripStatus(String status) async {
  await tripNotifications.show(
    tripNotificationId,
    'Я в пути',
    status,
    NotificationDetails(
      android: AndroidNotificationDetails(
        tripChannelId,
        'Поездка',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        showWhen: false,
        actions: const [AndroidNotificationAction(stopTripAction, 'Завершить поездку', cancelNotification: false)],
      ),
      iOS: const DarwinNotificationDetails(presentAlert: false, presentSound: false, presentBadge: false),
    ),
  );
}

Future<void> showTripAlert(AlertLevel level, String text, TripSettings settings) async {
  final strong = level == AlertLevel.alight;
  await tripNotifications.show(
    tripAlertNotificationId,
    strong ? 'Выходите' : 'Скоро выходить',
    text,
    NotificationDetails(
      android: AndroidNotificationDetails(
        tripAlertChannelId,
        'Пора выходить',
        importance: Importance.high,
        priority: Priority.high,
        playSound: settings.sound,
        enableVibration: settings.vibration,
        vibrationPattern: settings.vibration
            ? Int64List.fromList(strong ? [0, 500, 200, 500, 200, 700] : [0, 250, 120, 250])
            : null,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentSound: settings.sound,
        interruptionLevel: strong ? InterruptionLevel.timeSensitive : InterruptionLevel.active,
      ),
    ),
  );
}

LocationSettings androidLocationSettings() {
  return AndroidSettings(accuracy: LocationAccuracy.high, distanceFilter: 20);
}

LocationSettings appleLocationSettings() {
  return AppleSettings(
    accuracy: LocationAccuracy.high,
    activityType: ActivityType.otherNavigation,
    distanceFilter: 20,
    allowBackgroundLocationUpdates: true,
    showBackgroundLocationIndicator: true,
    pauseLocationUpdatesAutomatically: false,
  );
}

Future<void> _finish(ServiceInstance service) async {
  await tripNotifications.cancel(tripNotificationId);
  await service.stopSelf();
}

/// Подпись поездки нужна, чтобы сменить участок, если пользователь выбрал другой маршрут.
String tripSignature(Itinerary itinerary) =>
    itinerary.legs.map((leg) => '${leg.mode}:${leg.instruction}:${leg.path.length}').join('|');
