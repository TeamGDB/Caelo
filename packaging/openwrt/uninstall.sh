#!/bin/sh
# Оставляем ключи и подписку в /etc/caelo-router. Правила прошивки
# отключает владелец, иначе Kill Switch отрежет клиентам доступ в сеть.
set -eu
d=/usr/lib/caelo-router
[ "$(id -u)" = 0 ] && [ -x "$d/caelo-agent" ] && [ ! -L "$d" ] || exit 1
if ip -n caelo-router link show caelo0 >/dev/null 2>&1; then
    echo 'Сначала отключите VPN в панели Caelo' >&2
    exit 1
fi
if command -v wg >/dev/null && wg show all endpoints |grep -qF '169.254.217.2:51871'; then
    echo 'Сначала отключите в прошивке туннель с профилем Caelo Local' >&2
    exit 1
fi
for name in caelo-update caelo-lan caelo-router; do
    f=/etc/init.d/$name
    [ -x "$f" ] || continue
    grep -qF '/usr/lib/caelo-router/' "$f" || exit 1
    "$f" stop || :
    "$f" disable || :
done
[ ! -e /var/run/netns/caelo-router ] || exit 1
rm -f /etc/init.d/caelo-lan /etc/init.d/caelo-router /etc/init.d/caelo-update
rm -f "$d/caelo-agent" "$d/caelo-lan" "$d/caelo-update" "$d/gateway" "$d/uninstall.sh" "$d/automatic" "$d/rejected.json"
rmdir "$d" 2>/dev/null || :
echo 'Службы Caelo удалены. Подписка и ключи остались в /etc/caelo-router'
