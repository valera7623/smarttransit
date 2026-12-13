#!/bin/sh
# Не запускается сам. Включает вход по ключу и выключает пароль,
# только если ключ уже лежит в authorized_keys и передан --apply.
#
# Без --apply печатает, что будет сделано, и выходит 0.
# С --apply ставит drop-in, проверяет sshd -t и перечитывает sshd.
# Если проверка не прошла, предыдущий файл возвращается на место.
# Текущую сессию не закрывать, пока новая сессия по ключу не войдёт.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Нужен root: sudo sh infra/security/harden-ssh.sh --apply" >&2
  exit 1
fi

keys=/root/.ssh/authorized_keys
ssh_dir=/root/.ssh
conf_src="$(dirname "$0")/99-smarttransit-ssh.conf"
conf_dst=/etc/ssh/sshd_config.d/99-smarttransit-ssh.conf
apply=0
if [ "${1:-}" = "--apply" ]; then
  apply=1
fi

if [ ! -s "$keys" ]; then
  echo "В $keys нет ключа. Сначала добавьте ключ и проверьте вход со второй сессии." >&2
  exit 1
fi

if [ ! -f "$conf_src" ]; then
  echo "Нет файла $conf_src" >&2
  exit 1
fi

warn_perms() {
  # sshd молча игнорирует ключ, если каталог или файл открыты группе.
  if [ -d "$ssh_dir" ]; then
    mode=$(stat -c %a "$ssh_dir" 2>/dev/null || stat -f %OLp "$ssh_dir")
    case "$mode" in
      700|600) ;;
      *) echo "Каталог $ssh_dir имеет права $mode. Нужно 700, иначе sshd может не принять ключ." ;;
    esac
  fi
  mode=$(stat -c %a "$keys" 2>/dev/null || stat -f %OLp "$keys")
  case "$mode" in
    600|400) ;;
    *) echo "Файл $keys имеет права $mode. Нужно 600." ;;
  esac
}

has_include() {
  grep -q 'sshd_config.d' /etc/ssh/sshd_config
}

warn_perms

if ! has_include; then
  echo "В /etc/ssh/sshd_config нет строки Include /etc/ssh/sshd_config.d/*.conf." >&2
  echo "Допишите её до --apply, иначе drop-in не подхватится." >&2
  exit 1
fi

if [ "$apply" -ne 1 ]; then
  echo "Ключ на месте, Include для sshd_config.d есть."
  echo "Будет установлен $conf_dst и выключен парольный вход."
  echo "Чтобы применить: sudo sh infra/security/harden-ssh.sh --apply"
  echo "Текущую SSH-сессию не закрывайте, пока новая сессия по ключу не войдёт."
  exit 0
fi

install -d -m 755 /etc/ssh/sshd_config.d
backup=""
if [ -f "$conf_dst" ]; then
  backup=$(mktemp)
  cp "$conf_dst" "$backup"
fi
install -m 644 "$conf_src" "$conf_dst"
chmod 700 "$ssh_dir"
chmod 600 "$keys"

if ! sshd -t; then
  if [ -n "$backup" ]; then
    cp "$backup" "$conf_dst"
  else
    rm -f "$conf_dst"
  fi
  echo "sshd -t не прошёл. Конфиг возвращён, sshd не перечитывался." >&2
  exit 1
fi

reloaded=0
if command -v systemctl >/dev/null 2>&1; then
  if systemctl reload ssh || systemctl reload sshd; then
    reloaded=1
  fi
else
  if service ssh reload || service sshd reload; then
    reloaded=1
  fi
fi
if [ "$reloaded" -ne 1 ]; then
  echo "Конфиг записан и sshd -t прошёл, но перечитать sshd не удалось." >&2
  echo "Сессию не закрывайте. Команда: systemctl reload ssh" >&2
  exit 1
fi
echo "Парольный вход выключен. Проверьте новую сессию, не закрывая эту."
