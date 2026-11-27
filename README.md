# SmartTransit

Мониторинг общественного транспорта в реальном времени. Монорепозиторий: Flutter-клиент и FastAPI.

По умолчанию карта показывает живой транспорт Санкт-Петербурга: статический GTFS и GTFS-Realtime портала [transport.orgp.spb.ru](https://transport.orgp.spb.ru/Portal/transport/internalapi/gtfs). Ключ не нужен. У Москвы в открытом доступе есть только расписание, без координат машин.

## Что умеет MVP

- Карта с маршрутами и машинами (OpenStreetMap, без ключа Mapbox).
- Список остановок вокруг центра карты и прогноз прибытия.
- Избранные остановки, привязанные к идентификатору устройства.
- WebSocket со снимком координат раз в секунду и запасной опрос REST, если сокет упал.
- Честный возраст данных: маркер не исчезает мгновенно, а тускнеет и становится «призраком».

## Свежесть координат

Пороги живут в `backend/app/core/freshness.py` и отдаются клиенту в `GET /api/v1/meta`.

| Возраст | Состояние | Что видит человек |
| --- | --- | --- |
| меньше 15 с | свежие | обычный маркер, прогноз |
| 15–45 с | есть задержка | возраст на бейдже, прогноз ещё показываем |
| 45–120 с | устарело | маркер тусклый, у прогноза широкое «±» |
| от 120 с | нет сигнала | прогноз скрыт, на карте последняя точка |
| после 180 с | — | точка убирается с карты |

Пока сокет жив, клиент сам старит отметку `observed_at` каждую секунду. Если сеть пропала, остаётся последний снимок (и кэш на устройстве), а сверху написано, на какое время эти данные.

Живой фид опрашивается примерно раз в 10 секунд. Машина, которая пропала из ответа портала, не исчезает сразу: остаётся её последняя точка, и возраст растёт по тем же порогам. Прогноз на экране остановки берётся из `stopforecast` портала. Если портал молчит, на карте остаются последние координаты и баннер «Живой фид не ответил».

Вернуть встроенную демо-сеть Москвы: `FEED_SOURCE=sim`.

## Стек

- Mobile: Flutter, feature-first (`mobile/lib/features`), `provider`.
- Backend: Python 3.12, FastAPI, SQLAlchemy async.
- Данные: PostgreSQL + PostGIS для остановок, Redis для живого снимка и pub/sub.
- Карта: `flutter_map` и тайлы OpenStreetMap.

Избранное без входа ключуется заголовком `X-Device-Id`. С аккаунтом оно синхронизируется между телефонами.

## Запуск сервера

Нужны Docker и Docker Compose.

```bash
docker compose up --build
```

- API: http://localhost:8000
- Документация: http://localhost:8000/docs
- Проверка: http://localhost:8000/health

Пароли в `docker-compose.yml` только для локальной разработки. Схема и демо-остановки применяются при первом старте Postgres (`infra/postgres/init.sql`). После правки схемы:

```bash
docker compose down -v
docker compose up --build
```

Проверить ленту:

```bash
curl -s http://localhost:8000/api/v1/meta
curl -s "http://localhost:8000/api/v1/stops/nearby?lat=55.758&lon=37.620&radius_m=3000"
curl -s http://localhost:8000/api/v1/vehicles
```

Избранное:

```bash
curl -s -H "X-Device-Id: demo" -X PUT http://localhost:8000/api/v1/favorites/4
curl -s -H "X-Device-Id: demo" http://localhost:8000/api/v1/favorites
```

Сокет: `ws://localhost:8000/ws/vehicles`.

## Почта и расписание

Письмо подтверждения уходит только если задан `SMTP_HOST`. Ссылка в письме собирается из `PUBLIC_BASE_URL` и ведёт на `GET /api/v1/auth/confirm?token=...`. Без SMTP регистрация проходит, а в лог пишется предупреждение и сама ссылка.

Проверить, что запасное расписание уже можно спрашивать:

```bash
curl -s http://127.0.0.1:8096/api/v1/schedule/status
```

`loading` — импорт ещё не записал отправления. `partial` — прогноз уже есть по самым частым маршрутам. `ready` — файл GTFS разобран целиком. Пока статус не `ready`, экран поездки пишет «Расписание загружается…».

## Тесты

Из корня репозитория:

```bash
make test-backend
```

Клиент (нужен Flutter 3.50):

```bash
make test-mobile
```

`make test` запускает оба набора. Backend-тесты не поднимают Docker. Сценарный прогон на телефоне или эмуляторе:

```bash
cd mobile && flutter test integration_test/smoke_test.dart
```

GitHub Actions на pull request гоняет pytest, сборку образа backend, `flutter analyze`, `flutter test` и debug APK.

## Деплой на VPS

На общем VPS порты 80 и 443 уже занимает Caddy (`/home/valera/gameforge/Caddyfile`). SmartTransit не занимает их сам: API публикуется на `8096`, а домен `agentbi.online` проксируется туда блоком из `infra/caddy/agentbi.caddy`. Postgres и Redis портов не публикуют. Контейнеры перезапускаются сами (`restart: unless-stopped`), а unit `smarttransit.service` поднимает compose после перезагрузки. Логи Docker режутся по 10 МБ × 5 файлов. Каждую минуту `smarttransit-feed.timer` спрашивает `/health` и `/api/v1/feed/status` и пишет в syslog, если фид просел.

Файлы: `docker-compose.prod.yml`, `infra/nginx/smarttransit.conf`, `infra/systemd/`, `infra/monitor/feed-watch.sh`.

```bash
sudo mkdir -p /opt/smarttransit
sudo rsync -a --exclude .venv --exclude build --exclude .git ./ /opt/smarttransit/
cd /opt/smarttransit
printf 'POSTGRES_PASSWORD=%s\nPUBLIC_BASE_URL=http://<IP сервера>\n' "$(openssl rand -hex 16)" | sudo tee .env
sudo docker compose -f docker-compose.prod.yml up -d --build
sudo cp infra/systemd/smarttransit.service infra/systemd/smarttransit-feed.service infra/systemd/smarttransit-feed.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now smarttransit.service smarttransit-feed.timer
```

Первый старт скачивает GTFS Петербурга, поэтому `/health` может отвечать не сразу. Проверка: `curl -s http://127.0.0.1/health` и `curl -s http://127.0.0.1/api/v1/feed/status`.

Пароль root в репозиторий не кладётся. После первого входа его лучше сменить и зайти по SSH-ключу: `ssh-copy-id`, затем в `sshd_config` отключить `PasswordAuthentication`. HTTPS перед nginx ставится отдельно, когда будет домен.

Тесты доменной логики, без Docker:

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
pytest
```

## Сборка Android в Android Studio (Windows)

Так же, как «Поиск животных»: открывать корень Flutter-проекта, не папку `android`. Для SmartTransit это каталог `mobile`. Flutter тот же, что у «Поиска животных»: 3.50 (Dart 3.14) в `C:\flutter-3.50.0`. Общий `C:\flutter` не использовать. Android SDK: `C:\Users\valer\AppData\Local\Android\sdk`.

`mobile/android/local.properties` уже указывает на эти пути и в git не входит. Пакет: `ru.smarttransit.smart_transit`.

Ключ подписи создаётся один раз. Файлы `*.jks` и `key.properties` в репозиторий не класть.

```bat
cd C:\Users\valer\AndroidStudioProjects\smart_transit\android
& "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe" -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias smarttransit
```

Скопируйте `android\key.properties.example` в `android\key.properties` и впишите пароли. Пока файла нет, release подписывается debug-ключом.

```bat
cd C:\Users\valer\AndroidStudioProjects\smart_transit
C:\flutter-3.50.0\bin\flutter.bat pub get
C:\flutter-3.50.0\bin\flutter.bat build appbundle --release
```

Готовый файл: `build\app\outputs\bundle\release\app-release.aab`.

Рабочая копия для Android Studio лежит рядом с «Поиском животных»: `C:\Users\valer\AndroidStudioProjects\smart_transit`. Исходники в репозитории — `mobile`. Перед сборкой копируйте `mobile` в эту папку, если правили код в WSL.

Адрес API для эмулятора и телефона:

| Где запущено приложение | Адрес |
| --- | --- |
| Эмулятор Android | `http://10.0.2.2:8000` |
| Телефон в той же сети | `http://<IP компьютера>:8000` |

```bat
C:\flutter-3.50.0\bin\flutter.bat run --dart-define=API_BASE=http://10.0.2.2:8000
```

Cleartext для локального HTTP уже включён в манифесте. Кнопка компаса на карте возвращает камеру к демо-маршрутам, если геолокация уехала в другой город и остановок рядом нет.

## API

| Метод | Путь | Назначение |
| --- | --- | --- |
| GET | `/api/v1/meta` | Время сервера и пороги свежести |
| GET | `/api/v1/routes` | Маршруты и остановки для линий на карте |
| GET | `/api/v1/vehicles` | Снимок машин. При сбое Redis — 200 и `degraded: true` |
| GET | `/api/v1/stops/nearby` | Остановки в радиусе и ближайшие прибытия |
| GET | `/api/v1/stops/{id}/arrivals` | Прогноз по остановке |
| GET/PUT/DELETE | `/api/v1/favorites` | Избранное устройства |
| WS | `/ws/vehicles` | Снимки и heartbeat |

Прогноз живого фида — это ответ портала, а не догадка по спрятанной траектории. Пока машина молчит, на карте стареет последняя известная точка.

## Структура

```
backend/app/core/freshness.py     пороги свежести
backend/app/services/simulator.py движение и обрывы телеметрии
backend/app/services/predictions.py прогноз прибытия
backend/app/api/stream.py         WebSocket
mobile/lib/features/map           карта и список остановок
mobile/lib/features/vehicles      сокет, запасной опрос, кэш
mobile/lib/features/favorites     избранные остановки
infra/postgres/init.sql           схема PostGIS и демо-остановки
```

## Ограничения

- Один процесс backend: Redis pub/sub уже стоит в тракте, горизонтальное масштабирование сокетов ещё не разведено.
- У Москвы в этом репозитории демо-симулятор, не живые координаты.
