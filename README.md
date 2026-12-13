# SmartTransit

Мониторинг общественного транспорта в реальном времени. Монорепозиторий: Flutter-клиент и FastAPI.

По умолчанию карта показывает живой транспорт Санкт-Петербурга: статический GTFS и GTFS-Realtime портала [transport.orgp.spb.ru](https://transport.orgp.spb.ru/Portal/transport/internalapi/gtfs). Ключ не нужен. У Москвы в открытом доступе есть только расписание, без координат машин.

## Источники данных и лицензия

Живые маршруты и координаты Санкт-Петербурга берутся из GTFS и GTFS-Realtime портала transport.orgp.spb.ru. По данным PTNA эти открытые данные распространяются на условиях Open Government Data License. Правообладатель — Комитет по транспорту Санкт-Петербурга / СПб ГКУ «Организатор перевозок».

При публичном показе нужна видимая атрибуция. Приложение берёт текст из `GET /api/v1/meta` (`data_source_name`, `data_source_url`, `data_license`, `data_attribution_text`), а не из строки, зашитой в сборку. Та же подпись приходит в первом снимке WebSocket и в heartbeat.

Где её видно:

- угол карты, поверх маршрутов и машин, при любом масштабе;
- низ экрана прибытия, в том числе когда прогноз взят из расписания;
- экран «О приложении» на вкладке аккаунта: полное имя источника, ссылка на портал и название лицензии.

Демо-Москва — учебный симулятор. Её подпись не называет комитет Санкт-Петербурга. Формулировка и требование к публичному использованию: [ATTRIBUTION.md](ATTRIBUTION.md).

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

Избранное без входа ключуется заголовком `X-Device-Id`. Это идентификатор, не аутентификация: кто знает UUID, читает и меняет гостевое избранное. Клиент пишет UUIDv4 (`Random.secure`) в настройки телефона. Другой формат сервер отвечает 400 и строку не создаёт. Переустановка создаёт новый UUID, старое гостевое избранное не возвращается. После входа оно переносится в аккаунт. На один идентификатор не больше `FAVORITE_CAP` живых остановок, маршрутов и поездок (по умолчанию 200 каждого вида) и не больше `FAVORITE_SYNC_PER_MINUTE` вызовов `POST /favorites/sync` (по умолчанию 30).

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
curl -s -H "X-Device-Id: 550e8400-e29b-41d4-a716-446655440000" -X PUT http://localhost:8000/api/v1/favorites/4
curl -s -H "X-Device-Id: 550e8400-e29b-41d4-a716-446655440000" http://localhost:8000/api/v1/favorites
```

Сокет: `ws://localhost:8000/ws/vehicles`.

## Несколько копий API

Опрос портала пишет снимок в Redis и публикует его в канал `vehicles:updates`. Каждая копия API только подписана на этот канал, поэтому клиент получает машины с любой реплики. Второго опросчика нет: ключ `feed:leader` держит один процесс.

`APP_ROLE=all` — как раньше, один процесс. В `docker-compose.prod.yml` роль разделена: `worker` опрашивает фид, `backend` отвечает на HTTP и WebSocket.

Вторая копия API — сервис `backend-2` в `docker-compose.replica.yml`. У него профиль `replica`, поэтому обычный `up -d` и `infra/deploy/update.sh` его не поднимают. Образ тот же, что у первой копии (`smarttransit-backend`), контейнер `smarttransit-backend-2`, порт хоста `8097`. Роль `api`: опрос портала и импорт расписания не стартуют, в `/health` поле `ingest` равно `false`. `SKIP_CATALOG_IMPORT=true` не даёт второй копии качать GTFS. Postgres и Redis те же, что у основного стека.

```bash
cd /opt/smarttransit
sh infra/deploy/replica.sh start
sh infra/deploy/replica.sh check
sh infra/deploy/replica.sh logs
sh infra/deploy/replica.sh stop
```

`check` смотрит `/health`, `/api/v1/feed/status` и число машин в `/api/v1/vehicles`. В логе нужна строка `reads Redis only`. Слова `feed poll` и `schedule import` внутри фразы `stay on the worker` ошибкой не считаются. Ошибкой считается запуск опроса или импорта. Сокет второй копии: `ws://127.0.0.1:8097/ws/vehicles`. Остановка не трогает 8096.

После `update.sh` образ меняется, а уже запущенная реплика остаётся на старом. Её пересоздают отдельно, когда она нужна:

```bash
sh infra/deploy/replica.sh stop
sh infra/deploy/replica.sh start
```

Порты 80 и 443 держит общий Caddy, не контейнер проекта. Пока в нём одна цель, весь трафик идёт на 8096. Пример запаса и балансировки, который в живой файл не подставляют до успешного `check`, лежит в `infra/caddy/agentbi-replica.caddy`. Сначала политика `first`: 8097 получает запросы только если 8096 не отвечает на `/health`. Потом, если запас уже проверен, `round_robin`. Перечитать без обрыва текущих соединений: `docker exec gameforge-caddy-1 caddy reload --config /etc/caddy/Caddyfile`. Откат — снова одна цель `172.19.0.1:8096` и reload. `caddy fmt --overwrite` для общего файла не используют.

Проверка после выкладки, на сервере:

```bash
curl -fsS http://127.0.0.1:8096/health
curl -fsS http://127.0.0.1:8096/api/v1/feed/status
curl -fsS http://127.0.0.1:8096/api/v1/map/status
curl -fsS http://127.0.0.1:8096/api/v1/schedule/status
```

`/health` обязан ответить. Остальные три показывают фид, карту и расписание. У тайлов и OSRM в `map/status` поля `state` (`ok`, `down`, `off`), `latency_ms` и `detail`. `down` и `off` деплой не отменяют и контейнер не перезапускают. То же делает `infra/deploy/update.sh`: без `/health` он завершается с ошибкой, без карты — только печатает предупреждение.

`/health` всегда отвечает 200, если процесс жив. Поле `feed` показывает уровень фида. Резкое падение числа машин, рост среднего возраста и переход в stale, lost или offline пишутся в лог. Если задан `ALERT_WEBHOOK_URL`, туда уходит POST с теми же полями, не чаще чем раз в `ALERT_MIN_SECONDS` (по умолчанию 300). Восстановление фида отправляется сразу.

## Персональные данные

Политика конфиденциальности и согласие — разные документы: `GET /api/v1/legal/privacy` и `GET /api/v1/legal/consent`. Регистрация сохраняет версию согласия и время. Отзыв в аккаунте обезличивает почту и удаляет избранное этого аккаунта. Уведомление в Роскомнадзор не подано: нет ИП или ООО, ИНН и адреса. Тайлы и пеший маршрут уже считаются на VPS в Петербурге. Версия текстов согласия — `2026-12-06`. Статус: [docs/legal/status.md](docs/legal/status.md), план: [docs/legal/rkn-plan.md](docs/legal/rkn-plan.md).

## Почта и расписание

Письмо подтверждения уходит только если задан `SMTP_HOST`. Порт 587 — обычное соединение и `SMTP_TLS=true` (STARTTLS). Порт 465 — SSL с первого байта: код подключается так сам, либо задайте `SMTP_SSL=true`. Пример есть в `.env.example`. Ссылка собирается из `PUBLIC_BASE_URL` и ведёт на `GET /api/v1/auth/confirm?token=...`. Без SMTP регистрация проходит, а в лог пишется предупреждение и сама ссылка. Повтор письма — `POST /api/v1/auth/resend` (не чаще раза в минуту). Смена пароля — `POST /api/v1/auth/password`: это устройство получает новый токен, остальные сессии перестают подходить.

Проверить, что запасное расписание уже можно спрашивать:

```bash
curl -s http://127.0.0.1:8096/api/v1/schedule/status
```

`loading` — импорт ещё не записал отправления. `partial` — прогноз уже есть по самым частым маршрутам. `ready` — файл GTFS разобран целиком. В ответе есть `rows` (сколько отправлений уже разобрано), `message` с числом остановок и, для отладки, `last_error`, `last_progress_at`, `batches_done`, `batches_total`. Клиент эти четыре поля не показывает. Если `loading` или `partial` не двигаются дольше `SCHEDULE_STALL_SECONDS` (по умолчанию 30 минут), worker пишет предупреждение и, когда задан `ALERT_WEBHOOK_URL`, шлёт событие `schedule_stalled`.

Избранное в `POST /api/v1/favorites/sync` не сравнивает клиентские часы. `updated_at` ставит сервер, у каждой строки есть `version`. Повтор той же правки ничего не меняет. Устаревшая `version` попадает в `conflicts` вместе с текущим состоянием. Запрос без `version` по-прежнему принимается: тогда решает порядок прихода на сервер.

## Тесты

Из корня репозитория:

```bash
make test-backend
make test-mobile
```

`make test` запускает оба набора. Backend-тесты не поднимают Docker.

Клиентские тесты покрывают свежесть и запасное расписание, маркер на карте, пустые экраны и ошибку загрузки, офлайн-очередь избранного, смену города, ручное обновление фида и пороги «Я в пути». Сценарий «карта → остановка → прогноз → избранное» лежит в `mobile/test/map_flow_test.dart` и гоняется обычным `flutter test`, без эмулятора и без живого фида.

Тот же сценарий на Android-эмуляторе:

```bash
make test-mobile-e2e
```

Короткий дымовой прогон порогов, без экранов: `mobile/integration_test/smoke_test.dart`.

GitHub Actions на pull request:

- `backend` — pytest и сборка образа;
- `mobile` — `flutter analyze`, `flutter test`, debug APK;
- `mobile-e2e` — сценарий карты на эмуляторе API 33. Он отдельным workflow, чтобы долгий эмулятор не блокировал быстрые проверки. Падение `flutter test` по-прежнему валит сборку `mobile`.

## Деплой на VPS

Пошагово: [DEPLOY.md](DEPLOY.md). Коротко: код в `/opt/smarttransit`, API на порту `8096`. Свой Caddy обслуживает только `agentbi.online` и не публикует 80/443, пока их держит чужой Caddy на том же IP. Обновление без сноса базы:

```bash
cd /opt/smarttransit
sudo sh infra/deploy/update.sh
```

Проверка с сервера: `curl -fsS http://127.0.0.1:8096/health`. Снаружи: `https://agentbi.online/health`. Логи: `docker compose -f docker-compose.prod.yml logs --tail=100 backend worker`.

Пароль root в репозиторий не кладётся. Переход на ключ описан в DEPLOY.md. `infra/security/harden-ssh.sh` без `--apply` только печатает план. С `--apply` он сначала сверяет `sshd -T` и возвращает файл, если пароль не выключился в действующем конфиге.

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

## Виджет iOS и Live Activity

Код виджета и Live Activity уже в репозитории. Собрать их может только Xcode с подписью Apple: из WSL и Android Studio это не проверяется.

Что уже лежит в проекте:

- расширение `ios/ArrivalsWidget`, точка входа `ArrivalsWidgetBundle`: виджет прибытий и Live Activity поездки;
- `NSSupportsLiveActivities` в `Runner/Info.plist` и в `ArrivalsWidget/Info.plist`;
- App Group `group.ru.smarttransit.smartTransit` в `Runner/Runner.entitlements` и `ArrivalsWidget/ArrivalsWidget.entitlements`;
- `TripActivity.swift` собирается и в приложение, и в расширение;
- Flutter пишет в группу ключи `widget_title`, `widget_body`, `widget_api_base`, `widget_city`, `widget_stops` (`refreshArrivalsBoard`) и вызывает канал `smarttransit/live_activity` методами `show` и `end`.

Что нужно включить в Xcode, иначе подпись выкинет entitlement и группа будет пустой:

1. Apple Developer: у App ID приложения и у App ID расширения одна и та же App Group `group.ru.smarttransit.smartTransit`.
2. У обоих таргетов, Runner и ArrivalsWidget, capability App Groups с этой группой. Файлы entitlements уже указывают её.
3. Профили подписи пересоздать после capability. Bundle ID расширения: `ru.smarttransit.smartTransit.ArrivalsWidget`.
4. Live Activity видна с iOS 16.2. Ниже этой версии канал отвечает успехом и ничего не показывает.
5. На симуляторе добавить виджет на домашний экран. Пока группа не подписана, виджет остаётся на тексте «Откройте приложение, чтобы увидеть прибытия».

Android-виджет ту же группу не использует.

## API

| Метод | Путь | Назначение |
| --- | --- | --- |
| GET | `/api/v1/meta` | Время сервера и пороги свежести |
| GET | `/api/v1/routes` | Маршруты и остановки для линий на карте |
| GET | `/api/v1/vehicles` | Снимок машин. При сбое Redis — 200 и `degraded: true` |
| GET | `/api/v1/map/status` | Тайлы и OSRM: `state`, `latency_ms`, `detail`. На `/health` не влияет |
| GET | `/api/v1/tiles/{z}/{x}/{y}.png` | PNG своего тайл-сервера |
| GET | `/api/v1/stops/nearby` | Остановки в радиусе и ближайшие прибытия |
| GET | `/api/v1/stops/{id}/arrivals` | Прогноз по остановке |
| GET/PUT/DELETE | `/api/v1/favorites` | Избранное устройства |
| POST | `/api/v1/auth/password` | Смена пароля. Это устройство остаётся в сети, остальные сессии сбрасываются |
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

- На проде API и опрос фида разведены ролями `api` и `worker`. Локальный compose по-прежнему один процесс, `APP_ROLE=all`.
- У Москвы в этом репозитории демо-симулятор, не живые координаты.
