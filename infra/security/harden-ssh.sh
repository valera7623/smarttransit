#!/bin/sh
# Не запускается сам. Включает вход по ключу и выключает пароль,
# только если ключ уже лежит в authorized_keys и передан --apply.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Нужен root: sudo sh infra/security/harden-ssh.sh --apply" >&2
  exit 1
fi

keys=/root/.ssh/authorized_keys
if [ ! -s "$keys" ]; then
  echo "В $keys нет ключа. Сначала ssh-copy-id и проверка входа со второй сессии." >&2
  exit 1
fi

if [ "${1:-}" != "--apply" ]; then
  echo "Ключ на месте. Чтобы применить, запустите ещё раз с --apply."
  echo "Текущую SSH-сессию не закрывайте, пока новая сессия по ключу не войдёт."
  exit 0
fi

install -d -m 755 /etc/ssh/sshd_config.d
install -m 644 "$(dirname "$0")/99-smarttransit-ssh.conf" /etc/ssh/sshd_config.d/99-smarttransit-ssh.conf
sshd -t
if command -v systemctl >/dev/null 2>&1; then
  systemctl reload ssh || systemctl reload sshd
else
  service ssh reload || service sshd reload
fi
echo "Парольный вход выключен. Проверьте новую сессию, не закрывая эту."
