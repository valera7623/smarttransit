import '../core/freshness/freshness.dart';

String plural(int value, String one, String few, String many) {
  final mod100 = value.abs() % 100;
  final mod10 = mod100 % 10;
  if (mod100 > 10 && mod100 < 20) return many;
  if (mod10 == 1) return one;
  if (mod10 > 1 && mod10 < 5) return few;
  return many;
}

String formatEta(int? seconds) {
  if (seconds == null) return 'нет прогноза';
  if (seconds < 20) return 'прибывает';
  if (seconds < 60) return 'менее минуты';
  final minutes = (seconds / 60).round();
  if (minutes <= 0) return 'прибывает';
  return 'через $minutes ${plural(minutes, 'минуту', 'минуты', 'минут')}';
}

String formatAge(double seconds) {
  if (seconds < 5) return 'только что';
  if (seconds < 60) return '${seconds.round()} сек назад';
  final minutes = seconds ~/ 60;
  return '$minutes мин назад';
}

/// Текст статуса рядом с цветом: возраст виден словами, не только точкой.
String freshnessStatus(Freshness freshness, double age) {
  switch (freshness) {
    case Freshness.fresh:
      return 'Данные ${formatAge(age)}';
    case Freshness.delayed:
      return 'Задержка фида';
    case Freshness.stale:
      return 'Данные устарели';
    case Freshness.lost:
      return 'Нет сигнала';
  }
}

String formatClock(DateTime time) {
  final local = time.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

String formatDistance(double? meters) {
  if (meters == null) return '';
  if (meters < 950) return '${meters.round()} м';
  return '${(meters / 1000).toStringAsFixed(1)} км';
}

String formatUncertainty(int seconds) {
  final minutes = (seconds / 60).ceil();
  if (minutes <= 1) return '±1 мин';
  return '±$minutes мин';
}

int? liveEta({
  required int? etaSeconds,
  required DateTime fetchedAt,
  required DateTime now,
  required Freshness freshness,
  bool timetable = false,
}) {
  // Расписание не прячем из-за отсутствия живой отметки: это не телеметрия.
  if (etaSeconds == null || (!timetable && freshness == Freshness.lost)) return null;
  final elapsed = now.difference(fetchedAt).inSeconds;
  final left = etaSeconds - elapsed;
  return left < 0 ? 0 : left;
}
