import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/network/api_client.dart';
import '../../core/theme.dart';
import '../settings/arrivals_board.dart';
import '../settings/city_controller.dart';
import '../settings/display_settings.dart';
import '../stops/stops_controller.dart';
import '../vehicles/realtime_controller.dart';
import '../../shared/format.dart';
import '../arrivals/arrival_mode.dart';
import '../favorites/favorites_controller.dart';
import 'auth_controller.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _currentPassword = TextEditingController();
  final _nextPassword = TextEditingController();

  @override
  void dispose() {
    _currentPassword.dispose();
    _nextPassword.dispose();
    _email.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final session = auth.session;
    return Scaffold(
      backgroundColor: context.transit.background,
      appBar: AppBar(
        title: const Text('Аккаунт', style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: context.transit.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (session != null) ...[
            Text(session.name.isEmpty ? 'Аккаунт' : session.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(session.email.isEmpty ? 'Почта появится, когда сервер ответит' : session.email),
            const SizedBox(height: 8),
            Text(
              session.emailVerified ? 'Почта подтверждена' : 'Почта не подтверждена',
              style: TextStyle(
                color: session.emailVerified ? const Color(0xFF0E7A62) : const Color(0xFF8D6A2F),
                fontWeight: FontWeight.w700,
              ),
            ),
            if (session.createdAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('С нами с ${_day(session.createdAt!)}', style: TextStyle(color: context.transit.muted)),
              ),
            const SizedBox(height: 8),
            const Text('Остановки, маршруты и поездки хранятся в аккаунте и подтягиваются на новом телефоне.'),
            if (!session.emailVerified) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final message = await auth.resend();
                  if (message != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                  }
                },
                child: const Text('Отправить письмо ещё раз'),
              ),
            ],
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () async {
                await auth.logout();
                if (context.mounted) await context.read<FavoritesController>().load();
              },
              child: const Text('Выйти'),
            ),
            TextButton(
              onPressed: () async {
                final message = await auth.logoutEverywhere();
                if (!context.mounted) return;
                await context.read<FavoritesController>().load();
                if (message != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                }
              },
              child: const Text('Выйти на всех устройствах'),
            ),
            const SizedBox(height: 16),
            Text('Смена пароля', style: TextStyle(color: context.transit.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              controller: _currentPassword,
              decoration: const InputDecoration(labelText: 'Текущий пароль', filled: true),
              obscureText: true,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nextPassword,
              decoration: const InputDecoration(labelText: 'Новый пароль, от 8 символов', filled: true),
              obscureText: true,
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final message = await auth.changePassword(_currentPassword.text, _nextPassword.text);
                if (!context.mounted || message == null) return;
                if (message.startsWith('Пароль изменён')) {
                  _currentPassword.clear();
                  _nextPassword.clear();
                }
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
              },
              child: const Text('Сменить пароль'),
            ),
          ] else ...[
            const Text('Войдите, чтобы избранное не пропало при смене телефона.'),
            const SizedBox(height: 12),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Имя', filled: true)),
            const SizedBox(height: 8),
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'Почта', filled: true),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _password,
              decoration: const InputDecoration(labelText: 'Пароль, от 8 символов', filled: true),
              obscureText: true,
            ),
            if (auth.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(auth.error!, style: const TextStyle(color: Color(0xFF8D6A2F))),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: auth.busy
                  ? null
                  : () async {
                      final ok = await auth.login(_email.text.trim(), _password.text);
                      if (ok && context.mounted) await context.read<FavoritesController>().load();
                    },
              child: const Text('Войти'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: auth.busy
                  ? null
                  : () async {
                      final ok = await auth.register(_email.text.trim(), _name.text.trim(), _password.text);
                      if (ok && context.mounted) {
                        await context.read<FavoritesController>().load();
                        final sent = auth.session?.emailSent == true;
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                sent
                                    ? 'Письмо отправлено. Проверьте почту'
                                    : 'Письмо не ушло. Отправьте его снова, когда почта будет настроена',
                              ),
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Создать аккаунт'),
            ),
          ],
          const SizedBox(height: 28),
          const _Preferences(),
          const SizedBox(height: 28),
          const Text('Данные фида', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const _FeedSummary(),
          const SizedBox(height: 12),
          const _ArrivalModeSwitch(),
        ],
      ),
    );
  }
}

class _Preferences extends StatelessWidget {
  const _Preferences();

  @override
  Widget build(BuildContext context) {
    final display = context.watch<DisplaySettings>();
    final city = context.watch<CityController>();
    final realtime = context.watch<RealtimeController>();
    final favorites = context.watch<FavoritesController>();
    final palette = context.transit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Город и вид', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final item in realtime.cities)
              ChoiceChip(
                label: Text(item.kind == 'demo' ? '${item.name} · демо' : item.name),
                selected: item.id == city.id,
                onSelected: (_) => city.select(
                  next: item.id,
                  api: context.read<ApiClient>(),
                  realtime: realtime,
                  stops: context.read<StopsController>(),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(realtime.attribution, style: TextStyle(color: palette.muted)),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('Как в системе')),
            ButtonSegment(value: ThemeMode.light, label: Text('Светлая')),
            ButtonSegment(value: ThemeMode.dark, label: Text('Тёмная')),
          ],
          selected: {display.themeMode},
          onSelectionChanged: (value) => display.setTheme(value.first),
        ),
        const SizedBox(height: 8),
        const Text('Крупный шрифт включается в настройках телефона и масштабирует текст экранов.'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Прибытия на заблокированном экране'),
          subtitle: const Text('Уведомление с избранными остановками. Виджет рабочего стола обновляется вместе с ним.'),
          value: display.lockScreenArrivals,
          onChanged: (value) async {
            await display.setLockScreen(value);
            if (!context.mounted) return;
            await refreshArrivalsBoard(
              api: context.read<ApiClient>(),
              favorites: favorites,
              display: display,
            );
          },
        ),
        const Text('Остановки в виджете, не больше трёх'),
        for (final stop in favorites.stops)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(stop.name),
            value: display.widgetStopIds.isEmpty
                ? favorites.stops.take(3).any((item) => item.id == stop.id)
                : display.widgetStopIds.contains(stop.id),
            onChanged: (_) async {
              await display.toggleWidgetStop(stop.id);
              if (!context.mounted) return;
              await refreshArrivalsBoard(
                api: context.read<ApiClient>(),
                favorites: context.read<FavoritesController>(),
                display: context.read<DisplaySettings>(),
              );
            },
          ),
      ],
    );
  }
}

String _day(DateTime time) {
  final local = time.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  return '$day.$month.${local.year}';
}

class _FeedSummary extends StatelessWidget {
  const _FeedSummary();

  @override
  Widget build(BuildContext context) {
    final link = context.watch<RealtimeController>();
    final feed = link.feed;
    if (feed == null && link.vehicles.isEmpty) {
      return const Text('Сводка появится, как только фид ответит. Если она уже была, покажем её при следующем открытии.');
    }
    final median = feed?.ageMedianSeconds;
    final age = median == null ? 'возраст ещё не посчитан' : 'медиана ${formatAge(median)}';
    final saved = feed == null ? '' : ' · сводка на ${formatClock(feed.serverTime)}';
    final notice = feed?.notice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${feed?.vehiclesOnline ?? link.vehicles.length} машин в сети, $age$saved'),
        Text(feed == null ? 'Доля маршрутов появится после ответа сервера' : '${feed.routesLivePercent}% маршрутов с живыми данными'),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(notice, style: TextStyle(color: context.transit.warning)),
          ),
        if (link.link == LinkStatus.offline)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Нет сети. Это последняя сохранённая сводка.', style: TextStyle(color: context.transit.warning)),
          ),
        if (link.degraded && link.degradedMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(link.degradedMessage!, style: TextStyle(color: context.transit.warning)),
          ),
      ],
    );
  }
}

class _ArrivalModeSwitch extends StatelessWidget {
  const _ArrivalModeSwitch();

  @override
  Widget build(BuildContext context) {
    final mode = context.watch<ArrivalModeController>();
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Показывать расписание, если нет свежего прогноза'),
          subtitle: const Text('Иначе на остановке останутся только данные фида'),
          value: mode.mode == ArrivalMode.mixed,
          onChanged: (value) => mode.setMode(value ? ArrivalMode.mixed : ArrivalMode.realtime),
        ),
      ],
    );
  }
}
