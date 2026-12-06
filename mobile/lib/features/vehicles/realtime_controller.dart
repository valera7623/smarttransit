import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/clock.dart';
import '../../core/config.dart';
import '../../core/app_log.dart';
import '../../core/feed_meta.dart';
import '../../core/freshness/freshness.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/local_cache.dart';
import 'feed_status.dart';
import 'vehicle.dart';

enum LinkStatus { live, reconnecting, offline }

class RealtimeController extends ChangeNotifier {
  RealtimeController({
    required this.api,
    required this.clock,
    required this.cache,
  });

  final ApiClient api;
  final AppClock clock;
  final LocalCache cache;

  List<Vehicle> vehicles = const [];
  LinkStatus link = LinkStatus.reconnecting;
  bool degraded = false;
  String? degradedMessage;
  DateTime? lastSnapshotAt;
  FreshnessPolicy policy = const FreshnessPolicy();
  double? originLat;
  double? originLon;
  String attribution = FeedMeta.fallback.attribution;
  String sourceName = FeedMeta.fallback.sourceName;
  String sourceUrl = FeedMeta.fallback.sourceUrl;
  String sourceLicense = FeedMeta.fallback.sourceLicense;
  List<CityInfo> cities = FeedMeta.fallback.cities;
  int cityEpoch = 0;
  FeedStatus? feed;
  bool refreshing = false;

  Timer? _reconnect;
  Timer? _watchdog;
  Timer? _poll;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  DateTime? _lastSocketEventAt;
  int _attempt = 0;
  int _epoch = 0;
  bool _started = false;
  bool _closed = false;
  bool _socketUp = false;

  Future<void> restart() async {
    _started = false;
    _epoch++;
    await _subscription?.cancel();
    _subscription = null;
    final previous = _channel;
    _channel = null;
    unawaited(previous?.sink.close());
    _socketUp = false;
    vehicles = const [];
    _started = false;
    await start();
  }

  void _applyMeta(FeedMeta meta) {
    policy = meta.policy;
    originLat = meta.lat;
    originLon = meta.lon;
    attribution = meta.attribution;
    sourceName = meta.sourceName;
    sourceUrl = meta.sourceUrl;
    sourceLicense = meta.sourceLicense;
    cities = meta.cities;
    cityEpoch += 1;
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final meta = await api.fetchMeta();
    _applyMeta(meta);
    if (_closed) return;
    final cachedFeed = await cache.read(LocalCache.feedKey, maxAge: const Duration(hours: 12));
    if (cachedFeed is Map) {
      feed = FeedStatus.fromJson(Map<String, dynamic>.from(cachedFeed));
      _emit();
    }
    unawaited(_refreshFeed());
    final cached = await cache.read(LocalCache.vehiclesKey, maxAge: const Duration(minutes: 30));
    if (_closed) return;
    if (cached is List && vehicles.isEmpty) {
      vehicles = [
        for (final item in cached)
          if (item is Map) Vehicle.fromJson(Map<String, dynamic>.from(item)),
      ];
      if (vehicles.isNotEmpty) {
        lastSnapshotAt = vehicles
            .map((vehicle) => vehicle.observedAt)
            .reduce((a, b) => a.isAfter(b) ? a : b);
      }
      _emit();
    }
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) => _watchSocket());
    await _connect();
  }

  Future<void> _connect() async {
    if (_closed) return;
    final epoch = ++_epoch;
    await _subscription?.cancel();
    _subscription = null;
    final previous = _channel;
    _channel = null;
    unawaited(previous?.sink.close());
    _socketUp = false;
    _publishLink();
    try {
      final channel = WebSocketChannel.connect(AppConfig.vehiclesSocket(api.city));
      await channel.ready.timeout(const Duration(seconds: 8));
      if (_closed || epoch != _epoch) {
        unawaited(channel.sink.close());
        return;
      }
      _channel = channel;
      _socketUp = true;
      _attempt = 0;
      _lastSocketEventAt = DateTime.now();
      _publishLink();
      _stopPoll();
      _subscription = channel.stream.listen(
        (event) {
          if (epoch != _epoch) return;
          _onMessage(event);
        },
        onError: (_) {
          if (epoch == _epoch) _fail(epoch);
        },
        onDone: () {
          if (epoch == _epoch) _fail(epoch);
        },
      );
    } catch (error) {
      AppLog.error('feed socket', error);
      if (epoch == _epoch) _fail(epoch);
    }
  }

  void _onMessage(dynamic event) {
    _lastSocketEventAt = DateTime.now();
    if (event is! String) return;
    final decoded = jsonDecode(event);
    if (decoded is! Map) return;
    final payload = Map<String, dynamic>.from(decoded);
    final type = payload['type'];
    if (type == 'heartbeat') {
      final raw = payload['server_time'];
      if (raw is String) clock.sync(DateTime.parse(raw).toUtc());
      _takeSource(
        text: payload['data_attribution_text'] as String?,
        name: payload['data_source_name'] as String?,
        url: payload['data_source_url'] as String?,
        license: payload['data_license'] as String?,
        urlPresent: payload.containsKey('data_source_url'),
      );
      _emit();
      return;
    }
    if (type == 'snapshot') {
      _apply(VehicleSnapshot.fromJson(payload));
    }
  }

  void _apply(VehicleSnapshot snapshot) {
    // Пустой degraded-ответ не должен стирать последнюю годную картину.
    _takeSource(
      text: snapshot.attributionText,
      name: snapshot.sourceName,
      url: snapshot.sourceUrl,
      license: snapshot.sourceLicense,
      urlPresent: snapshot.sourceUrl.isNotEmpty || snapshot.attributionText.isNotEmpty,
    );
    if (snapshot.vehicles.isEmpty && vehicles.isNotEmpty && snapshot.degraded) {
      degraded = true;
      degradedMessage = snapshot.message ?? 'Лента координат недоступна';
      _emit();
      return;
    }
    final wasDegraded = degraded;
    vehicles = snapshot.vehicles;
    degraded = snapshot.degraded;
    degradedMessage = snapshot.message;
    if (wasDegraded && !degraded) {
      debugPrint('SmartTransit feed recovered');
    } else if (!wasDegraded && degraded) {
      AppLog.error('feed degraded', degradedMessage ?? 'фид недоступен');
    }
    lastSnapshotAt = snapshot.serverTime;
    clock.sync(snapshot.serverTime);
    if (snapshot.feed != null) {
      feed = FeedStatus.fromJson(snapshot.feed!);
      unawaited(cache.write(LocalCache.feedKey, feed!.toJson()));
    }
    _emit();
    if (snapshot.vehicles.isNotEmpty) {
      unawaited(
        cache.write(
          LocalCache.vehiclesKey,
          vehicles.map((vehicle) => vehicle.toJson()).toList(),
        ),
      );
    }
  }

  /// Ручной запрос снимка. Сокет после этого не рвётся, маркеры берутся из ответа.
  Future<bool> refreshNow() async {
    if (refreshing || _closed) return false;
    refreshing = true;
    _emit();
    try {
      final snapshot = await api.fetchVehicles();
      if (_closed) return false;
      _apply(snapshot);
      await _refreshFeed();
      return true;
    } catch (error) {
      debugPrint('SmartTransit manual refresh failed: $error');
      return false;
    } finally {
      refreshing = false;
      if (!_closed) _emit();
    }
  }

  Future<void> _refreshFeed() async {
    try {
      final status = await api.fetchFeedStatus();
      if (_closed) return;
      feed = status;
      _emit();
      await cache.write(LocalCache.feedKey, status.toJson());
    } catch (error) {
      debugPrint('SmartTransit feed status unavailable: $error');
    }
  }

  Future<void> _pollOnce() async {
    if (_socketUp || _closed) return;
    try {
      final snapshot = await api.fetchVehicles();
      if (_socketUp || _closed) return;
      _apply(snapshot);
    } catch (_) {
      _attempt = max(_attempt, 3);
      _publishLink();
    }
  }

  void _fail(int epoch) {
    if (_closed || epoch != _epoch) return;
    _epoch++;
    _socketUp = false;
    unawaited(_subscription?.cancel());
    _subscription = null;
    final channel = _channel;
    _channel = null;
    unawaited(channel?.sink.close());
    _attempt += 1;
    _publishLink();
    _ensurePoll();
    _reconnect?.cancel();
    final seconds = min(15, 1 << min(_attempt, 4));
    _reconnect = Timer(Duration(seconds: seconds), () {
      if (!_closed) unawaited(_connect());
    });
  }

  void _watchSocket() {
    if (!_socketUp || _lastSocketEventAt == null) return;
    final silentFor = DateTime.now().difference(_lastSocketEventAt!);
    if (silentFor > const Duration(seconds: 12)) {
      _fail(_epoch);
    }
  }

  void _emit() {
    if (!_closed) notifyListeners();
  }

  void _takeSource({
    String? text,
    String? name,
    String? url,
    String? license,
    required bool urlPresent,
  }) {
    final nextText = text?.trim() ?? '';
    if (nextText.isNotEmpty) attribution = nextText;
    final nextName = name?.trim() ?? '';
    if (nextName.isNotEmpty) sourceName = nextName;
    if (urlPresent) sourceUrl = url?.trim() ?? '';
    final nextLicense = license?.trim() ?? '';
    if (nextLicense.isNotEmpty) sourceLicense = nextLicense;
  }

  void _publishLink() {
    if (_socketUp) {
      link = LinkStatus.live;
    } else if (_attempt >= 3) {
      link = LinkStatus.offline;
    } else {
      link = LinkStatus.reconnecting;
    }
    _emit();
  }

  void _ensurePoll() {
    _poll ??= Timer.periodic(const Duration(seconds: 8), (_) => unawaited(_pollOnce()));
  }

  void _stopPoll() {
    _poll?.cancel();
    _poll = null;
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    _reconnect?.cancel();
    _watchdog?.cancel();
    _stopPoll();
    unawaited(_subscription?.cancel());
    unawaited(_channel?.sink.close());
    super.dispose();
  }
}
