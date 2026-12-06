import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../shared/empty_hint.dart';
import '../../shared/transport.dart';
import '../account/auth_controller.dart';
import '../arrivals/arrivals_sheet.dart';
import '../stops/stop.dart';
import 'favorites_controller.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final favorites = context.watch<FavoritesController>();
    final auth = context.watch<AuthController>();
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: context.transit.background,
        appBar: AppBar(
          title: const Text('Избранное', style: TextStyle(fontWeight: FontWeight.w800)),
          backgroundColor: context.transit.background,
          surfaceTintColor: Colors.transparent,
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Остановки'),
              Tab(text: 'Маршруты'),
              Tab(text: 'Поездки'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (auth.session == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  'Без аккаунта избранное привязано к этому телефону. Переустановка его сотрёт. Вход переносит его в аккаунт.',
                  style: TextStyle(color: context.transit.muted, fontSize: 13),
                ),
              ),
            if (auth.session != null && !auth.session!.emailVerified)
              const _Notice('Почта ещё не подтверждена. Пока избранное может не совпасть на другом телефоне.'),
            if (favorites.error != null) _Notice(favorites.error!),
            Expanded(
              child: TabBarView(
                children: [
                  _StopList(favorites: favorites),
                  _RouteList(favorites: favorites),
                  _TripList(favorites: favorites),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(text, style: TextStyle(color: context.transit.warning)),
    );
  }
}

class _StopList extends StatelessWidget {
  const _StopList({required this.favorites});

  final FavoritesController favorites;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => context.read<FavoritesController>().load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (favorites.loading && favorites.stops.isEmpty) const LinearProgressIndicator(minHeight: 2),
          if (!favorites.loading && favorites.stops.isEmpty)
            const EmptyHint(
              icon: Icons.star_border,
              title: 'Избранных остановок нет',
              body: 'Откройте остановку на карте и нажмите звёздочку. Она появится здесь и в виджете на рабочем столе.',
            ),
          for (final stop in favorites.stops) _StopTile(stop: stop),
        ],
      ),
    );
  }
}

class _StopTile extends StatelessWidget {
  const _StopTile({required this.stop});

  final Stop stop;

  @override
  Widget build(BuildContext context) {
    Arrival? preview;
    for (final arrival in stop.arrivals) {
      if (arrival.etaSeconds != null) {
        preview = arrival;
        break;
      }
    }
    preview ??= stop.arrivals.isEmpty ? null : stop.arrivals.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: context.transit.card,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => showArrivals(context, stop),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(stop.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text(
                        preview == null ? 'Прогноз появится, когда будут координаты' : '${preview.routeShortName} · ${preview.headsign}',
                        style: TextStyle(color: context.transit.muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Убрать из избранного',
                  onPressed: () => context.read<FavoritesController>().toggle(stop),
                  icon: const Icon(Icons.star, color: Color(0xFFB86E00)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RouteList extends StatelessWidget {
  const _RouteList({required this.favorites});

  final FavoritesController favorites;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => context.read<FavoritesController>().load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (favorites.routes.isEmpty)
            const EmptyHint(
              icon: Icons.alt_route,
              title: 'Маршрутов нет',
              body: 'Звёздочка в карточке машины на карте сохраняет маршрут сюда.',
            ),
          for (final route in favorites.routes)
            _Card(
              title: route.shortName,
              subtitle: route.longName,
              icon: transportIcon(route.transportType),
              onRemove: () => context.read<FavoritesController>().toggleRoute(
                routeId: route.routeId,
                shortName: route.shortName,
                longName: route.longName,
                transportType: route.transportType,
                color: route.color,
              ),
            ),
        ],
      ),
    );
  }
}

class _TripList extends StatelessWidget {
  const _TripList({required this.favorites});

  final FavoritesController favorites;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => context.read<FavoritesController>().load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (favorites.trips.isEmpty)
            const EmptyHint(
              icon: Icons.route,
              title: 'Поездок нет',
              body: 'Постройте маршрут на вкладке «Поездка» и сохраните его. Он останется, даже если фид на время пропадёт.',
            ),
          for (final trip in favorites.trips)
            _Card(
              title: '${trip.originName} → ${trip.destName}',
              subtitle: 'Сохранённый маршрут от остановки до остановки',
              icon: Icons.alt_route,
              onRemove: () => context.read<FavoritesController>().toggleTrip(
                originStopId: trip.originStopId,
                destStopId: trip.destStopId,
                originName: trip.originName,
                destName: trip.destName,
              ),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.subtitle, required this.icon, required this.onRemove});

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: context.transit.card,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
          child: Row(
            children: [
              Icon(icon, color: context.transit.ink),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: TextStyle(color: context.transit.muted)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Убрать из избранного',
                onPressed: onRemove,
                icon: const Icon(Icons.star, color: Color(0xFFB86E00)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
