import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Текст первого запуска. Город выбирается отдельно, в диалоге.
class OnboardingCopy extends StatelessWidget {
  const OnboardingCopy({super.key});

  @override
  Widget build(BuildContext context) {
    final muted = context.transit.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Block(
          title: 'Карта',
          body: 'Цвет маркера показывает, насколько свежие координаты. Серый — последняя точка, не живая машина. Кнопка обновления запрашивает фид ещё раз.',
        ),
        _Block(
          title: 'Поездка',
          body: 'После построения появятся варианты: быстрее, надёжнее или с меньшим числом пересадок. «Я в пути» предупредит, когда пора выходить.',
          color: muted,
        ),
        const _Block(
          title: 'Избранное',
          body: 'Звёздочка на остановке сохраняет её на телефон и в виджет. Пока список пуст, виджет подскажет, что добавить остановку.',
        ),
        _Block(
          title: 'Данные',
          body: 'Если фид молчит, на карте остаётся последний снимок, а время прибытия берётся из расписания. Пока расписание грузится, об этом написано на экране поездки.',
          color: muted,
        ),
      ],
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.body, this.color});

  final String title;
  final String body;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(body, style: TextStyle(color: color, height: 1.35)),
        ],
      ),
    );
  }
}
