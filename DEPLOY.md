# Деплой SmartTransit

Продакшен живёт на VPS `147.45.236.228`, домен `agentbi.online`. Код стоит в `/opt/smarttransit`. На этой машине уже есть другие проекты, порты 80 и 443 занимает Caddy из `/home/valera/gameforge`. SmartTransit свой веб-сервер на 80 не поднимает.

## Как это устроено

```
браузер → Caddy (80/443, сертификат Let's Encrypt)
        → 172.19.0.1:8096
        → контейнер backend (APP_ROLE=api)
        → Redis и Postgres, порты наружу не опубликованы
контейнер worker (APP_ROLE=worker) опрашивает портал и пишет снимок в Redis
```

Caddy для домена описан в `infra/caddy/agentbi.caddy` и вставлен в общий Caddyfile. Явный `http://agentbi.online` перенаправляется на HTTPS, иначе общий блок `http://` уводит запрос на другой сайт.

`worker` фид не отдаёт наружу. `backend` только читает Redis и держит HTTP и WebSocket. Один опросчик дополнительно держит ключ `feed:leader`.

Файлы на сервере, которых нет в git: `.env`. Его нельзя затирать при обновлении.

Postgres и Redis этого сервиса работают на этом VPS в России. В Redis нет почты и избранного, только снимок транспорта. Аккаунты лежат в Postgres. Резервные копии диска, если их делает панель хостера, тоже нужно оставлять в России. Уведомление РКН и перенос тайлов с пешим OSRM на этот сервер запланированы на 20 декабря 2026: [docs/legal/rkn-plan.md](docs/legal/rkn-plan.md).

При публичном использовании GTFS Санкт-Петербурга обязательна атрибуция источника. Формулировка: «Данные предоставлены Комитетом по транспорту Санкт-Петербурга (transport.orgp.spb.ru)». Текст отдаёт `GET /api/v1/meta`. Подробнее: [ATTRIBUTION.md](ATTRIBUTION.md).

## Обновить бэкенд

На сервере, из каталога, который уже клонирован:

```bash
cd /opt/smarttransit
sudo sh infra/deploy/update.sh
```

Скрипт делает `git pull --ff-only`, собирает образы и пересоздаёт контейнеры. Пока идёт сборка, старый API продолжает отвечать. Обрыв — несколько секунд, пока Docker подменяет контейнер `backend`. Caddy, Postgres и Redis при этом не останавливаются. `down` и `down -v` для обычного обновления не нужны: второй сотрёт базу и кэш GTFS.

Если pull ругается на локальные правки compose, их не коммитят на сервере. Смотрят `git status` и возвращают отслеживаемые файлы через `git checkout --` только те, что точно не нужны, затем pull повторяют.

Проверка после обновления:

```bash
curl -fsS http://127.0.0.1:8096/health
curl -fsS http://127.0.0.1:8096/api/v1/feed/status
curl -fsS https://agentbi.online/health
curl -fsS https://agentbi.online/api/v1/schedule/status
```

`/health` отвечает 200, пока процесс жив, даже если портал молчит. Качество фида лежит в поле `feed` и в `/api/v1/feed/status`. Нельзя считать деградацию фида поводом перезапускать контейнер: Docker тогда будет крутить его по кругу.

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

На своём компьютере:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/smarttransit -C "smarttransit"
ssh-copy-id -i ~/.ssh/smarttransit.pub root@147.45.236.228
ssh -i ~/.ssh/smarttransit root@147.45.236.228
```

Вторую сессию открывают и убеждаются, что ключ входит, не закрывая ту, из которой ставили ключ. Только после этого на сервере:

```bash
cd /opt/smarttransit
sudo sh infra/security/harden-ssh.sh
sudo sh infra/security/harden-ssh.sh --apply
```

Скрипт откажется работать, если в `/root/.ssh/authorized_keys` пусто. С `--apply` он кладёт `infra/security/99-smarttransit-ssh.conf` в `sshd_config.d`, проверяет `sshd -t` и перечитывает sshd. Парольный вход и пароль для root выключаются, вход root по ключу остаётся. Текущую сессию не закрывают, пока новая по ключу не войдёт. На Ubuntu drop-in подхватывается строкой `Include /etc/ssh/sshd_config.d/*.conf` в `sshd_config`. Если её нет, дописывают её вручную до `--apply`.

Дополнительно, без автоматизации из репозитория:

- `chmod 600 /opt/smarttransit/.env`, каталог `.ssh` — `700`, `authorized_keys` — `600`.
- Postgres и Redis наружу не публиковать.
- Обновления системы: `unattended-upgrades` для security-репозитория.
- Отдельный пользователь с sudo вместо постоянного root — следующий шаг, когда ключ уже проверен. Пока вход root по ключу хотя бы убирает пароль из обращения.
