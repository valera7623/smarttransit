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

`check` проходит, если `/health` говорит `role=api` и `ingest` не `true`, фид и список машин читаются, а в логе нет запуска опроса (`feed poll skipped`, `spb feed started`, `ready: live feed`) и импорта (`schedule import started`, `skipped` или `failed`). Строка `reads Redis only; feed poll and schedule import stay on the worker` как раз норма.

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

## Применить коммиты 9f3349f, 1c7625e и 68fa70b

Живой фид при этом не гасят целиком. `docker compose down` и `down -v` не используют. Общий Caddy gameforge не правят, пока реплика отдельно не проверена. `harden-ssh.sh --apply` в этот проход не входит.

### Проверить, ничего не меняя

На сервере, из сессии, которую не закрывают:

```bash
cd /opt/smarttransit
git status -sb
git rev-parse --short HEAD
sh infra/deploy/neighbors.sh status
sh infra/deploy/neighbors.sh check
curl -fsS http://127.0.0.1:8096/health
sudo sh infra/security/harden-ssh.sh
```

`HEAD` должен стать `9f3349f` только после pull ниже. Пока он старее, потолков в работающих контейнерах ещё нет. Скрипт соседей в конце `status` печатает таблицу `docker stats`. Проверка SSH без `--apply` заканчивается фразой «Ничего не записано». Если в `check` меньше 2 ГБ свободно, перед пересозданием Postgres и тайлов сначала `pause`, потом обязательно `resume`.

### Применить потолки памяти

```bash
cd /opt/smarttransit
sudo sh infra/deploy/update.sh
```

Скрипт сам делает `git pull --ff-only`, собирает образ и пересоздаёт только `backend` и `worker`. Короткий обрыв — на замене API. Postgres, Redis, тайлы, OSRM и Caddy он не пересоздаёт, поэтому их потолки нужно включить отдельно, по одному:

```bash
docker compose -f docker-compose.prod.yml up -d --no-deps smarttransit-redis
docker compose -f docker-compose.prod.yml up -d --no-deps postgres
docker compose -f docker-compose.prod.yml up -d --no-deps osrm
docker compose -f docker-compose.prod.yml up -d --no-deps tiles
```

Redis без тома: после пересоздания снимок фида пуст, пока worker не опросит портал, обычно один цикл. Каталог Postgres остаётся в томе. Если Postgres не становится healthy, смотрят `docker compose -f docker-compose.prod.yml logs --tail=80 postgres` и возвращают прежний `command` из git, снова `up -d --no-deps postgres`.

Лимит уже в контейнере, если второе число в `MemUsage` совпало с потолком:

```bash
docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}' | grep smarttransit
```

Ожидание: tiles около 1 ГБ, osrm и worker 768 МБ, postgres и backend 512 МБ, redis и свой caddy 128 МБ. Откат потолка — убрать `mem_limit` у сервиса и снова `up -d --no-deps` только его.

Соседей, если их останавливали ради RAM, возвращают сразу. Имя с `caddy` скрипт не останавливает. После `pause` оно должно остаться в `docker ps`:

```bash
sh infra/deploy/neighbors.sh pause
docker ps --format '{{.Names}} {{.Status}}' | grep -i caddy
curl -fsS http://127.0.0.1:8096/health
sh infra/deploy/neighbors.sh resume
```

### Применить вторую копию API

Только после того, как `update.sh` собрал образ `smarttransit-backend`. Caddy не меняют.

```bash
cd /opt/smarttransit
sh infra/deploy/replica.sh start
sh infra/deploy/replica.sh check
docker ps --filter name=smarttransit-backend-2 --format '{{.Names}} {{.Status}} {{.Ports}}'
curl -fsS http://127.0.0.1:8097/health
curl -fsS --max-time 8 http://127.0.0.1:8097/api/v1/vehicles
curl -sS -D - -o /dev/null --max-time 5 \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
  http://127.0.0.1:8097/ws/vehicles
```

В `/health` поля `role` равно `api` и `ingest` равно `false`. Список машин читается с того же Redis, что и порт 8096. У сокета в ответе есть `101 Switching Protocols`. Остановка, трафик на 8096 не меняется:

```bash
sh infra/deploy/replica.sh stop
```

### SSH: проверить и, отдельно, применить

Проверка без записей на диск:

```bash
sudo sh /opt/smarttransit/infra/security/harden-ssh.sh
```

`--apply` запускают только из сессии, которую не закрывают, и только когда другое окно уже вошло ключом без пароля. Команда и откат, если новое окно не входит, — в разделе «Доступ по SSH-ключу» ниже. Этот скрипт не часть обновления фида.

### Проверить SmartTransit после пересоздания

```bash
curl -fsS http://127.0.0.1:8096/health
curl -fsS http://127.0.0.1:8096/api/v1/feed/status
curl -fsS http://127.0.0.1:8096/api/v1/schedule/status
curl -fsS http://127.0.0.1:8096/api/v1/map/status
curl -fsS -o /dev/null -D - http://127.0.0.1:8096/api/v1/tiles/13/4786/2381.png
docker compose -f docker-compose.prod.yml logs --tail=80 backend worker
```

`/health` обязан ответить 200. У карты `tiles.state` и `osrm.state` смотрят отдельно: `down` деплой не откатывает. У тайла в заголовках `content-type: image/png`. В логе worker после рестарта Redis допустима одна пауза опроса, затем снова свежие машины.

## Работа на VPS с другими проектами

На `147.45.236.228` вместе со SmartTransit крутятся aegisai и gameforge. Машина около 3,9 ГБ RAM. Caddy gameforge слушает 80 и 443, его не останавливают. `docker compose down` и особенно `down -v` здесь не используют: `-v` удалит тома Postgres, Redis, тайлов и OSRM.

Посмотреть, кто сколько ест:

```bash
cd /opt/smarttransit
sh infra/deploy/neighbors.sh status
```

Это `free -h` и `docker stats` по всем контейнерам. Перед сборкой карты (OSRM или тайлы) нужна свободная RAM от 2 ГБ:

```bash
sh infra/deploy/neighbors.sh check
```

Если проверки не хватает, соседей останавливают без удаления томов и без Caddy:

```bash
sh infra/deploy/neighbors.sh pause
```

Скрипт пишет имена в `/var/tmp/smarttransit-neighbors-stopped.txt` и делает `docker stop`. После сборки:

```bash
sh infra/deploy/neighbors.sh resume
```

`resume` запускает только этот список. Чужие остановленные контейнеры он не включает.

Потолки памяти SmartTransit лежат в `docker-compose.prod.yml`. Это не резерв: контейнер может занять меньше, но не больше. Они включаются при пересоздании контейнера, правка файла сама процессы не трогает.

| Сервис | Потолок | Почему |
| --- | --- | --- |
| tiles | 1 ГБ | Уже работал так. Общая память 256 МБ входит в потолок, ниже резать растеризацию нельзя |
| osrm | 768 МБ | Городской граф foot уже укладывался. Сборку графа этот контейнер не делает |
| worker | 768 МБ | Опрос фида и импорт GTFS в одном процессе |
| postgres | 512 МБ | Каталог небольшой. `shared_buffers=128MB`, `max_connections=50`, чтобы не упереться в потолок |
| backend и backend-2 | 512 МБ | Граф маршрутов в памяти API. Вторая копия не безлимитная |
| redis | 128 МБ | Свои 64 МБ и политика `noeviction`: снимок фида не вытесняется |
| свой caddy | 128 МБ | Наружу почти не работает |

Следующий `update.sh` пересоздаст backend и worker, и их потолки начнут действовать. Postgres, Redis, тайлы и OSRM получат потолок только когда их пересоздадут отдельно, по одному, без `-v`:

```bash
docker compose -f docker-compose.prod.yml up -d --no-deps postgres
docker compose -f docker-compose.prod.yml up -d --no-deps smarttransit-redis
docker compose -f docker-compose.prod.yml up -d --no-deps osrm
docker compose -f docker-compose.prod.yml up -d --no-deps tiles
```

Короткий обрыв будет только у того сервиса, который пересоздаётся. Если Postgres после этого неhealthy, смотрят `docker compose logs postgres` и при нужде возвращают старый `command` из git, снова `up -d --no-deps postgres`. Данные в томе остаются.

Когда памяти не хватает прямо сейчас: `status`, затем `pause`, тяжёлая сборка, `resume`. Caddy не останавливать. `down -v` не запускать. Выносить тайлы или OSRM на другую машину пока не нужно: их потолки уже самые большие и предсказуемые, а телефон ходит только в API.

## Клиент

Новый APK собирается отдельно и на VPS сам не попадает. В Android Studio открывают каталог `mobile` (или копию `C:\Users\valer\AndroidStudioProjects\smart_transit`). Адрес API по умолчанию уже `https://agentbi.online`.

## Доступ по SSH-ключу

Пароль root в репозиторий не записывают и в чат больше не копируют. Скрипт `infra/security/harden-ssh.sh` сам ничего не пишет, пока его не запустят с `--apply`. Пароль на сервере сейчас может быть включён: это нормально, пока вторая сессия по ключу не доказана.

С этой машины IPv4 часто принимает TCP и не присылает баннер SSH. Рабочий вход — IPv6 и проверка ключа хоста по старому имени:

```bash
ssh -i C:\Users\valer\.ssh\smarttransit -o IdentitiesOnly=yes -o HostKeyAlias=147.45.236.228 root@2a03:6f01:1:2::2:ce5
```

С сети, где IPv4-баннер приходит, достаточно обычного входа. Новый ключ, если его ещё нет:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/smarttransit -C "smarttransit"
ssh-copy-id -i ~/.ssh/smarttransit.pub root@147.45.236.228
ssh -i ~/.ssh/smarttransit -o IdentitiesOnly=yes root@147.45.236.228
```

### Что проверить, ничего не меняя

На сервере, из уже открытой сессии:

```bash
sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitrootlogin|maxauthtries) '
sudo sh /opt/smarttransit/infra/security/harden-ssh.sh
```

Первая команда показывает, чем sshd живёт сейчас. Вторая печатает отпечатки ключей в `/root/.ssh/authorized_keys`, права каталога и тот же `sshd -T`. В конце должно быть «Ничего не записано». Если ключа нет или в `sshd_config` нет `Include` на `sshd_config.d`, скрипт выходит с ошибкой и тоже ничего не пишет.

Отдельно, с компьютера, откройте второе окно и войдите ключом. Пароль в этом окне спрашиваться не должен. Первое окно не закрывайте. Пока второго входа нет, `--apply` не запускают: после него пароль для новых сессий перестанет подходить.

### Что применить

Только после второго входа по ключу, из первого окна:

```bash
sudo sh /opt/smarttransit/infra/security/harden-ssh.sh --apply
```

Скрипт по шагам: копирует прежний drop-in в `/var/backups/smarttransit-ssh/<дата>/`, ставит `99-smarttransit-ssh.conf`, выставляет `.ssh` в `700` и `authorized_keys` в `600`, гоняет `sshd -t`, затем читает `sshd -T`. Перечитать sshd он решается только если там уже `passwordauthentication no`, `pubkeyauthentication yes` и `permitrootlogin prohibit-password`. Если синтаксис или действующие значения не сошлись, файл возвращается и sshd не перечитывается.

Сразу после этого откройте третье окно и войдите ключом. Первое закрывают только когда третье уже внутри.

Drop-in выключает пароль, интерактивный пароль и пустые пароли, оставляет root только по ключу и ставит три попытки. Порт, `AllowUsers` и `PermitRootLogin no` он не ставит. `PermitRootLogin no` закрыл бы единственный рабочий вход: отдельного пользователя с sudo ещё нет. `AllowUsers` так же легко отрезает всех, кого в списке не написали.

### Если после --apply новое окно не входит

Пока первое окно живо, пароль для него ещё действует. Из него:

```bash
sudo rm -f /etc/ssh/sshd_config.d/99-smarttransit-ssh.conf
sudo systemctl reload ssh || sudo systemctl reload sshd
```

Прежняя копия лежит в `/var/backups/smarttransit-ssh/`. Если drop-in до этого уже был, его можно вернуть из каталога с отметкой времени и снова сделать reload.

Если первое окно тоже закрылось, те же две команды выполняют из веб-консоли хостера. Перезагрузка машины пароль не вернёт: файл drop-in переживает ребут. Консоль хостера как раз для этого случая, её не отключают до проверки третьего окна.

### Позже, отдельно от этого скрипта

Отдельный пользователь с sudo и вход только им — следующий шаг, когда ключ этого пользователя уже проверен второй сессией. До этого root по ключу остаётся. `fail2ban` репозиторий не ставит. Если ставить руками, достаточно фильтра `sshd` и осторожного порога, чтобы свой ключ не улетел в бан на опечатку:

```bash
sudo apt-get install fail2ban
sudo tee /etc/fail2ban/jail.d/sshd.local >/dev/null <<'EOF'
[sshd]
enabled = true
port = ssh
maxretry = 5
findtime = 10m
bantime = 1h
EOF
sudo systemctl enable --now fail2ban
sudo fail2ban-client status sshd
```

Снять свой адрес, если он попал в бан: `sudo fail2ban-client set sshd unbanip АДРЕС`. Это не замена ключу и не часть `--apply`.

Рядом, без автоматизации из репозитория: `chmod 600 /opt/smarttransit/.env`, Postgres и Redis наружу не публиковать, `unattended-upgrades` для security-репозитория.
