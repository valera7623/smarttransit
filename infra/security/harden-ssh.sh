#!/bin/sh
# Ничего не меняет без --apply.
#
# Без флага: проверяет ключ, права и Include, печатает текущий sshd -T и выходит.
# С --apply: кладёт drop-in, делает sshd -t и sshd -T. Перечитывает sshd только
# если действующие значения совпали с файлом. Иначе файл возвращается на место.
#
# Пароль сейчас может быть включён. Скрипт его не выключает, пока не передан --apply
# и вторая сессия по ключу уже не доказана человеком. Сессию, из которой запускают
# --apply, не закрывают, пока новая сессия по ключу не войдёт.
set -eu

keys=/root/.ssh/authorized_keys
ssh_dir=/root/.ssh
conf_src="$(CDPATH= cd -- "$(dirname "$0")" && pwd)/99-smarttransit-ssh.conf"
conf_dst=/etc/ssh/sshd_config.d/99-smarttransit-ssh.conf
backup_root=/var/backups/smarttransit-ssh

if [ "$(id -u)" -ne 0 ]; then
  echo "Нужен root. Проверка без изменений: sudo sh infra/security/harden-ssh.sh" >&2
  echo "Применение: sudo sh infra/security/harden-ssh.sh --apply" >&2
  exit 1
fi

if [ "$#" -gt 1 ]; then
  echo "Лишний аргумент. Запуск без флагов только проверяет, --apply применяет." >&2
  exit 1
fi
apply=0
if [ "$#" -eq 1 ]; then
  if [ "$1" != "--apply" ]; then
    echo "Неизвестный аргумент: $1. Ожидается --apply или запуск без аргументов." >&2
    exit 1
  fi
  apply=1
fi

if [ ! -s "$keys" ]; then
  echo "В $keys нет ключа. Пароль не выключаем: иначе на сервер не войти." >&2
  echo "Сначала положите публичный ключ и войдите им из второй сессии." >&2
  exit 1
fi

if [ ! -f "$conf_src" ]; then
  echo "Нет файла $conf_src" >&2
  exit 1
fi

# Первое значение в sshd побеждает. Drop-in работает, только если каталог подключён.
if ! grep -q 'sshd_config.d' /etc/ssh/sshd_config; then
  echo "В /etc/ssh/sshd_config нет Include для /etc/ssh/sshd_config.d/*.conf." >&2
  echo "Допишите эту строку в начало файла, затем снова запустите проверку без --apply." >&2
  exit 1
fi

setting() {
  key=$1
  sshd -T 2>/dev/null | awk -v k="$key" 'tolower($1)==k {print $2; exit}'
}

show_effective() {
  echo "Действующие значения sshd -T:"
  for key in passwordauthentication kbdinteractiveauthentication pubkeyauthentication permitrootlogin permitemptypasswords maxauthtries; do
    value=$(setting "$key" || true)
    if [ -n "$value" ]; then
      echo "  $key $value"
    else
      echo "  $key не прочиталось"
    fi
  done
}

echo "1. Ключ root есть: $keys"
if command -v ssh-keygen >/dev/null 2>&1; then
  ssh-keygen -lf "$keys" || echo "Отпечаток ключа не посчитался. Файл при этом не пустой."
fi

# sshd молча пропускает ключ, если каталог открыт группе или остальным.
if [ -d "$ssh_dir" ]; then
  mode=$(stat -c %a "$ssh_dir" 2>/dev/null || stat -f %OLp "$ssh_dir")
  case "$mode" in
    700|600) echo "2. Права $ssh_dir: $mode" ;;
    *) echo "2. Права $ssh_dir сейчас $mode. Для sshd нужно 700. --apply выставит их сам." ;;
  esac
fi
mode=$(stat -c %a "$keys" 2>/dev/null || stat -f %OLp "$keys")
case "$mode" in
  600|400) echo "   Права $keys: $mode" ;;
  *) echo "   Права $keys сейчас $mode. Для sshd нужно 600. --apply выставит их сам." ;;
esac

echo "3. Include для sshd_config.d есть."
show_effective

if [ "$apply" -ne 1 ]; then
  echo "4. Ничего не записано. sshd не перечитывался, пароль не выключен."
  echo "   --apply поставит $conf_dst: пароль выключен, root остаётся по ключу."
  echo "   Перед перечитыванием скрипт сверит sshd -T. Если пароль останется включён, файл вернётся на место."
  echo "   Применять только из сессии, которую не закрываете, и только после входа по ключу из другого окна."
  echo "   Команда: sudo sh infra/security/harden-ssh.sh --apply"
  exit 0
fi

stamp=$(date +%Y%m%d-%H%M%S)
backup_dir=$backup_root/$stamp
mkdir -p "$backup_dir"
if [ -f "$conf_dst" ]; then
  cp -a "$conf_dst" "$backup_dir/99-smarttransit-ssh.conf"
  echo "4. Прежний drop-in сохранён в $backup_dir"
else
  : > "$backup_dir/drop-in-was-absent"
  echo "4. Drop-in ещё не стоял. Отметка лежит в $backup_dir"
fi
sshd -T > "$backup_dir/sshd-T-before.txt" 2>/dev/null || true

restore_dropin() {
  if [ -f "$backup_dir/99-smarttransit-ssh.conf" ]; then
    cp -a "$backup_dir/99-smarttransit-ssh.conf" "$conf_dst"
  else
    rm -f "$conf_dst"
  fi
}

install -d -m 755 /etc/ssh/sshd_config.d
install -m 644 "$conf_src" "$conf_dst"
chmod 700 "$ssh_dir"
chmod 600 "$keys"
echo "5. Drop-in записан, права .ssh выставлены. sshd ещё не перечитан."

if ! sshd -t; then
  restore_dropin
  echo "sshd -t не прошёл. Drop-in возвращён, sshd не перечитывался." >&2
  echo "Копия: $backup_dir" >&2
  exit 1
fi

password=$(setting passwordauthentication || true)
pubkey=$(setting pubkeyauthentication || true)
rootlogin=$(setting permitrootlogin || true)
if [ "$password" != "no" ] || [ "$pubkey" != "yes" ] || [ "$rootlogin" != "prohibit-password" ]; then
  restore_dropin
  echo "sshd -T не совпал с drop-in. Файл возвращён, sshd не перечитывался." >&2
  echo "Прочитано: passwordauthentication=$password pubkeyauthentication=$pubkey permitrootlogin=$rootlogin" >&2
  echo "Обычно первое значение в sshd_config уже задало пароль, и drop-in его не перекрывает." >&2
  echo "Копия: $backup_dir" >&2
  exit 1
fi
echo "6. sshd -t прошёл. sshd -T: пароль выключен, ключ включён, root только по ключу."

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
  restore_dropin
  echo "Перечитать sshd не удалось. Drop-in возвращён, текущий процесс sshd не менялся." >&2
  echo "Сессию не закрывайте. Копия: $backup_dir" >&2
  exit 1
fi

echo "7. sshd перечитан. Эта сессия ещё жива, пароль для новых входов выключен."
echo "   Сейчас же откройте новое окно и войдите ключом. Это окно не закрывайте."
echo "   Если новое окно не входит, отсюда же:"
echo "   rm -f $conf_dst && systemctl reload ssh"
echo "   Копия до изменения: $backup_dir"
