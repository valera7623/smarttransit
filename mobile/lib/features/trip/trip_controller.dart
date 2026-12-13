import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/app_log.dart';
import 'itinerary.dart';
import 'live_activity.dart';
import 'trip_persistence.dart';
import 'trip_service.dart';

class TripController extends ChangeNotifier {
  Itinerary? active;
  int legIndex = 0;
  bool riding = false;
  String? warning;
  String? error;
  double? distanceM;
  StreamSubscription<Map<String, dynamic>?>? _updates;
  StreamSubscription<Position>? _iosPositions;
  final TripTracker _tracker = TripTracker();

  TripLeg? get leg {
    final trip = active;
    if (trip == null || trip.legs.isEmpty) return null;
    return trip.legs[legIndex.clamp(0, trip.legs.length - 1)];
  }

  /// Поднимает сохранённую поездку после перезапуска приложения.
  Future<void> restore() async {
    final stored = await TripStore.load();
    if (stored == null || !stored.riding) return;
    active = stored.itinerary;
    legIndex = stored.legIndex;
    riding = true;
    _listen();
    if (defaultTargetPlatform == TargetPlatform.iOS) _watchIos();
    final running = await FlutterBackgroundService().isRunning();
    if (!running) {
      final started = await FlutterBackgroundService().startService();
      if (!started) error = 'Фоновая поездка не запустилась';
    }
    notifyListeners();
    _syncLiveActivity();
  }

  /// Если сервис умер, пока приложение было свёрнуто, поднимаем его снова.
  Future<void> ensureRunning() async {
    final stored = await TripStore.load();
    if (stored == null || !stored.riding) {
      if (riding) {
        riding = false;
        warning = null;
        distanceM = null;
        await _iosPositions?.cancel();
        _iosPositions = null;
        notifyListeners();
      }
      return;
    }
    if (!riding) {
      active = stored.itinerary;
      legIndex = stored.legIndex;
      riding = true;
      _listen();
    }
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        _watchIos();
      }
      final running = await FlutterBackgroundService().isRunning();
      if (!running) {
        final started = await FlutterBackgroundService().startService();
        if (!started) error = 'Сопровождение остановилось и не перезапустилось';
      }
    } catch (failure) {
      AppLog.error('trip restore', failure);
      error = 'Сопровождение остановилось';
    }
    notifyListeners();
  }

  Future<String?> follow(Itinerary trip) async {
    error = null;
    active = trip;
    riding = true;
    warning = null;
    distanceM = null;
    final ride = trip.legs.indexWhere((item) => item.mode == 'ride');
    legIndex = ride < 0 ? 0 : ride;
    await TripStore.save(StoredTrip(itinerary: trip, legIndex: legIndex, riding: true));
    _listen();
    if (defaultTargetPlatform == TargetPlatform.iOS) _watchIos();
    try {
      final started = await FlutterBackgroundService().startService();
      if (!started && defaultTargetPlatform != TargetPlatform.iOS) {
        error = 'Не удалось запустить фоновое сопровождение';
        notifyListeners();
        return error;
      }
    } catch (failure) {
      AppLog.error('trip follow', failure);
      error = 'Сервис поездки не запустился';
      notifyListeners();
      return error;
    }
    notifyListeners();
    _syncLiveActivity();
    return null;
  }

  Future<void> stop() async {
    riding = false;
    warning = null;
    distanceM = null;
    error = null;
    await TripStore.clear();
    FlutterBackgroundService().invoke('stop');
    await _updates?.cancel();
    await _iosPositions?.cancel();
    _updates = null;
    _iosPositions = null;
    notifyListeners();
    await TripLiveActivity.end();
  }

  void _watchIos() {
    _iosPositions ??= Geolocator.getPositionStream(locationSettings: appleLocationSettings()).listen(
      (position) async {
        final event = await _tracker.onPosition(position);
        if (event != null) _apply(event);
      },
      onError: (Object _) {
        error = 'Геолокация остановилась';
        notifyListeners();
      },
    );
  }

  void _listen() {
    _updates?.cancel();
    _updates = FlutterBackgroundService().on('update').listen((event) {
      if (event == null) return;
      _apply(event);
    });
  }

  void _apply(Map<String, dynamic> event) {
    if (event['stopped'] == true) {
      riding = false;
      warning = null;
      distanceM = null;
      _iosPositions?.cancel();
      _iosPositions = null;
      notifyListeners();
      unawaited(TripLiveActivity.end());
      return;
    }
    if (event['error'] is String) error = event['error'] as String;
    if (event['legIndex'] is num) legIndex = (event['legIndex'] as num).toInt();
    warning = event['warning'] as String?;
    if (event['distanceM'] is num) distanceM = (event['distanceM'] as num).toDouble();
    notifyListeners();
    _syncLiveActivity();
  }

  void _syncLiveActivity() {
    if (!riding) return;
    final title = warning ?? leg?.instruction ?? 'Я в пути';
    final straight = leg?.mode == 'walk' && leg?.approximate == true;
    final detail = distanceM == null
        ? 'Следим за поездкой'
        : straight
            ? 'По прямой, примерно ${distanceM!.round()} м'
            : 'До конца участка ${distanceM!.round()} м';
    unawaited(TripLiveActivity.show(title: title, detail: detail));
  }

  @override
  void dispose() {
    _updates?.cancel();
    _iosPositions?.cancel();
    super.dispose();
  }
}
