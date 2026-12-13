# Деплой SmartTransit

Продакшен живёт на VPS `147.45.236.228`, домен `agentbi.online`. Код стоит в `/opt/smarttransit`. На этой машине есть другие проекты. Порты 80 и 443 занимает их Caddy (`gameforge-caddy-1`, конфиг `/home/valera/gameforge/Caddyfile`). Свой Caddy SmartTransit слушает только `agentbi.online` и эти порты не публикует, пока их не освободят. API по-прежнему на `8096`.

## Как это устроено

```
браузер → порты 80/443 (пока чужой Caddy)
API: 127.0.0.1:8096 → контейнер backend (APP_ROLE=api)
свой Caddy → backend:8000, только agentbi.online, порты наружу не опубликованы
контейнер worker (APP_ROLE=worker) опрашивает портал и пишет снимок в Redis
```

Конфиг своего Caddy — `infra/caddy/Caddyfile`. В нём один сайт. Явный `http://agentbi.online` редиректится на `https://agentbi.online`. Журнал доступа выключен. Пока 80 и 443 у чужого Caddy, внешний HTTPS на этот домен свой контейнер не принимает.

`worker` фид не отдаёт наружу. `backend` только читает Redis и держит HTTP и WebSocket. Один опросчик дополнительно держит ключ `feed:leader`.

Файлы на сервере, которых нет в git: `.env`. Его нельзя затирать при обновлении.

Postgres и Redis этого сервиса работают на этом VPS в России. В Redis нет почты и избранного, только снимок транспорта. Аккаунты лежат в Postgres. Резервные копии диска, если их делает панель хостера, тоже нужно оставлять в России. Тайлы и пеший OSRM уже на этом VPS. Уведомление в Роскомнадзор не подано: [docs/legal/rkn-plan.md](docs/legal/rkn-plan.md).

При публичном использовании GTFS Санкт-Петербурга обязательна атрибуция источника. Формулировка: «Данные предоставлены Комитетом по транспорту Санкт-Петербурга (transport.orgp.spb.ru)». Текст отдаёт `GET /api/v1/meta`. Подробнее: [ATTRIBUTION.md](ATTRIBUTION.md).

## Обновить бэкенд

На сервере, из каталога, который уже клонирован:

```bash
cd /opt/smarttransit
sudo sh infra/deploy/update.sh
```

Скрипт делает `git pull --ff-only`, собирает образы и пересоздаёт контейнеры. Пока идёт сборка, старый API продолжает отвечать. Обрыв — несколько секунд, пока Docker подменяет контейнер `backend`. Caddy, Postgres и Redis при этом не останавливаются. `down` и `down -v` для обычного обновления не нужны: второй сотрёт базу и кэш GTFS.

Если pull ругается на локальные правки compose, их не коммитят на сервере. Смотрят `git status` и возвращают отслеживаемые файлы через `git checkout --` только те, что точно не нужны, затем pull повторяют.

Проверка после обновления. Её же печатает `update.sh`. Провалом считается только молчание `/health`.

```bash
curl -fsS http://127.0.0.1:8096/health
curl -fsS http://127.0.0.1:8096/api/v1/feed/status
curl -fsS http://127.0.0.1:8096/api/v1/map/status
curl -fsS http://127.0.0.1:8096/api/v1/schedule/status
curl -fsS https://agentbi.online/health
```

Что смотреть:

| Адрес | Норма | Если не норма |
| --- | --- | --- |
| `/health` | код 200, `status` ok, `redis` true, `role` api | Нет ответа — контейнер не поднялся. `degraded` — процесс жив, Redis не ответил |
| `/api/v1/feed/status` | `level` fresh или delayed, машины на линии | Портал молчит. Контейнер из-за этого не перезапускать |
| `/api/v1/map/status` | у `tiles.state` и `osrm.state` значение `ok` | `down` — сервис не ответил, `detail` говорит почему. `off` — URL не задан. Деплой из-за этого не откатывать |
| `/api/v1/schedule/status` | `state` ready, либо loading/partial во время импорта, absent если файла ещё нет | Долгий loading смотреть в логе worker, не рестартовать API |

`/health` отвечает 200, пока процесс жив, даже если портал молчит. Качество фида лежит в поле `feed` и в `/api/v1/feed/status`. Нельзя считать деградацию фида поводом перезапускать контейнер: Docker тогда будет крутить его по кругу.

`map/status` у каждого из `tiles` и `osrm` отдаёт `state`, `latency_ms` (миллисекунды, либо `null` если проверка не запускалась) и `detail` (пустая строка при `ok`, иначе короткий код вроде `timeout`, `http_502`, `not_png`, `osrm_NoSegment`, `not_configured`).

## Вторая копия API

Реплика не входит в `update.sh` и не стартует от обычного `up -d`: у сервиса `backend-2` профиль `replica`. Контейнер `smarttransit-backend-2`, порт `8097`, тот же образ `smarttransit-backend`. Роль `api`. Каталог она не качает (`SKIP_CATALOG_IMPORT=true`). Postgres и Redis — сервисы основного файла, поэтому оба `-f` обязательны. `--no-deps` в скрипте не даёт пересоздать базу.

На сервере, когда первая копия уже отвечает:

```bash
cd /opt/smarttransit
sh infra/deploy/replica.sh start
sh infra/deploy/replica.sh check
```

`check` проходит, если `/health` говорит `role=api` и `ingest` не `true`, фид и список машин читаются, а в логе нет `feed poll`, `schedule import` и `ready: live feed`. Нормальная строка лога: `reads Redis only`.

Дальше руками:

```bash
curl -fsS http://127.0.0.1:8097/health
curl -fsS http://127.0.0.1:8097/api/v1/feed/status
curl -fsS http://127.0.0.1:8096/api/v1/feed/status
curl -fsS --max-time 8 http://127.0.0.1:8097/api/v1/vehicles
sh infra/deploy/replica.sh logs
```

Число машин и уровень фида на 8096 и 8097 должны совпадать: оба читают один снимок Redis. Сокет `ws://127.0.0.1:8097/ws/vehicles` сразу присылает этот снимок, дальше — публикации worker в канал `vehicles:updates`.

Логи, остановка и повторный запуск после обновления образа:

```bash
sh infra/deploy/replica.sh logs
sh infra/deploy/replica.sh stop
sh infra/deploy/replica.sh start
```

`stop` гасит только `backend-2`. Первая копия, worker, Postgres и Redis остаются.

Общий Caddy, который слушает 80 и 443, пока не трогают. Пример блока — `infra/caddy/agentbi-replica.caddy`. Шлюз сети: `docker network inspect gameforge_gamedev` (сейчас `172.19.0.1`).

1. Дождаться `check`.
2. В блоке `agentbi.online` заменить одну цель на две с `lb_policy first`: новые запросы идут на 8096. На 8097 Caddy переключается, когда `/health` первой копии не проходит (опрос каждые 10 с, снятие после 20 с неудач).
3. `docker exec gameforge-caddy-1 caddy reload --config /etc/caddy/Caddyfile`. Текущие соединения reload не рвёт.
4. Когда запас уже пожит, ту же политику меняют на `round_robin` и снова reload. Липкая сессия не нужна: сокет остаётся на той копии, которая приняла Upgrade, а снимок обе берут из Redis.
5. Откат: вернуть `reverse_proxy 172.19.0.1:8096`, reload, затем `sh infra/deploy/replica.sh stop`.

`caddy fmt --overwrite` для общего Caddyfile не используют. Свой `infra/caddy/Caddyfile` проекта по-прежнему смотрит на `backend:8000` и наружу 80/443 не публикует.

## Первый запуск

```bash
sudo mkdir -p /opt/smarttransit
sudo git clone https://github.com/valera7623/smarttransit.git /opt/smarttransit
cd /opt/smarttransit
printf 'POSTGRES_PASSWORD=%s\nPUBLIC_BASE_URL=https://agentbi.online\n' "$(openssl rand -hex 16)" | sudo tee .env
sudo chmod 600 .env
sudo docker compose -f docker-compose.prod.yml up -d --build
```

Первый старт качает GTFS, поэтому health может молчать пару минут. Postgres и Redis с хоста не видны, это специально.

Автозапуск после перезагрузки машины:

```bash
sudo cp infra/systemd/smarttransit.service infra/systemd/smarttransit-feed.service infra/systemd/smarttransit-feed.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now smarttransit.service smarttransit-feed.timer
```

## Переменные, без которых сервис ведёт себя иначе

| Переменная | Зачем |
| --- | --- |
| `POSTGRES_PASSWORD` | Пароль базы. Менять после первого запуска нельзя без правки уже созданного тома |
| `PUBLIC_BASE_URL` | Ссылка в письме подтверждения. На сервере `https://agentbi.online` |
| `APP_ROLE` | В prod compose уже задан: `api` у backend, `worker` у worker. `all` — один процесс, как локальный compose |
| `FEED_SOURCE` | `spb` — живой Петербург. `sim` — демо Москвы |
| `ALERT_WEBHOOK_URL` | Пусто — алерты только в лог. Иначе POST при деградации и восстановлении фида |
| `SMTP_HOST` и соседние | Пустой host не ломает регистрацию: ссылка пишется в лог |
| `OSRM_BASE_URL` | Пешие маршруты. По умолчанию публичный OSRM |

Полный список с локальными значениями — `.env.example`. Пароли и SMTP в git не кладут.

## Логи и здоровье

```bash
cd /opt/smarttransit
sudo docker compose -f docker-compose.prod.yml ps
sudo docker compose -f docker-compose.prod.yml logs --tail=100 backend worker
journalctl -t smarttransit-feed --since "1 hour ago"
```

Таймер раз в минуту спрашивает health и статус фида и пишет в syslog, если уровень не `fresh` и не `delayed`. Логи контейнеров режутся: 10 МБ, 5 файлов.

С машины разработчика те же проверки: `make health`, если API проброшен на `127.0.0.1:8096`. Для удалённого сервера: `curl -fsS https://agentbi.online/health`.

## Клиент

Новый APK собирается отдельно и на VPS сам не попадает. В Android Studio открывают каталог `mobile` (или копию `C:\Users\valer\AndroidStudioProjects\smart_transit`). Адрес API по умолчанию уже `https://agentbi.online`.

## Доступ по SSH-ключу

Пароль root в репозиторий не записывают и в чат больше не копируют. Смена пароля — интерактивная, её делает человек на сервере: `passwd`.

Ключ уже используется. С этой машины IPv4 часто принимает TCP и не присылает баннер SSH. Рабочий вход — IPv6 и проверка ключа хоста по старому имени:

```bash
ssh -i C:\Users\valer\.ssh\smarttransit -o IdentitiesOnly=yes -o HostKeyAlias=147.45.236.228 root@2a03:6f01:1:2::2:ce5
```

С сети, где IPv4-баннер приходит, достаточно обычного входа. Новый ключ, если его ещё нет:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/smarttransit -C "smarttransit"
ssh-copy-id -i ~/.ssh/smarttransit.pub root@147.45.236.228
ssh -i ~/.ssh/smarttransit -o IdentitiesOnly=yes root@147.45.236.228
```

Дальше по порядку. Пароль не выключают, пока второй вход по ключу не доказан.

1. Войти на сервер той сессией, которую не будут закрывать.
2. Убедиться, что публичный ключ есть в `/root/.ssh/authorized_keys`. Каталог `.ssh` — права `700`, файл ключей — `600`. Иначе sshd ключ проигнорирует.
3. Открыть вторую сессию тем же ключом и убедиться, что пароль не спрашивается. Первую не закрывать.
4. На сервере посмотреть план без изменений: `sudo sh /opt/smarttransit/infra/security/harden-ssh.sh`. Скрипт сам ничего не пишет. Он откажется работать, если ключа нет или в `/etc/ssh/sshd_config` нет `Include` на `sshd_config.d`.
5. Если Include нет, дописать в конец `sshd_config` строку `Include /etc/ssh/sshd_config.d/*.conf` и повторить шаг 4.
6. Применить: `sudo sh /opt/smarttransit/infra/security/harden-ssh.sh --apply`. Скрипт ставит `99-smarttransit-ssh.conf`, выставляет права на `.ssh`, гоняет `sshd -t` и только потом перечитывает sshd. Если `sshd -t` не прошёл, файл возвращается и sshd не перечитывается.
7. С третьей сессии войти по ключу. Первую закрывать только после этого.
8. Откат, пока первая сессия жива: удалить `/etc/ssh/sshd_config.d/99-smarttransit-ssh.conf` и выполнить `systemctl reload ssh`. Пароль снова начнёт приниматься, если его не убрали из `sshd_config` другим файлом.

Drop-in выключает пароль и пустые пароли, оставляет root только по ключу и ставит три попытки входа. Порт и список пользователей он не трогает.

Дополнительно, без автоматизации из репозитория:

- `chmod 600 /opt/smarttransit/.env`, каталог `.ssh` — `700`, `authorized_keys` — `600`.
- Postgres и Redis наружу не публиковать.
- Обновления системы: `unattended-upgrades` для security-репозитория.
- Отдельный пользователь с sudo вместо постоянного root — следующий шаг, когда ключ уже проверен. Пока вход root по ключу хотя бы убирает пароль из обращения.
