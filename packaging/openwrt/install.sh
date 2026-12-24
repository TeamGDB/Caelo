#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")"
fail() { echo "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] && [ "$(uname -m)" = aarch64 ] && [ -x /sbin/procd ] || fail 'Нужен root на OpenWrt ARM64'
start=0
case ${1:-} in --start) start=1;; '') ;; *) fail 'Неизвестный параметр';; esac
for tool in ip wg iptables iptables-restore sysctl; do command -v "$tool" >/dev/null || fail "Нужна команда $tool"; done
[ -c /dev/net/tun ] && [ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ] || fail 'Проверьте TUN и маршрутизацию IPv4'
ip netns list >/dev/null || fail 'Нужен ip-full с поддержкой netns'
d=/usr/lib/caelo-router
r=/etc/init.d/caelo-router
l=/etc/init.d/caelo-lan
u=/etc/init.d/caelo-update
for path in "$d" "$r" "$l" "$u"; do
    if [ -e "$path" ] || [ -L "$path" ]; then fail 'Caelo уже установлен. Откройте настройки обновлений.'; fi
done
if ip link show caelo-host >/dev/null 2>&1 || ip netns list |grep -q '^caelo-router\b' ||
   ip rule show |grep -q '^91:' || ip -4 route show |grep -Eq '^(169\.254\.217\.0|10\.77\.42\.0)/30 '; then
    fail 'Сеть или имя интерфейса уже заняты'
fi
# Только новые файлы Caelo. При нехватке места оставляем прежние настройки и ключи.
mkdir "$d"
cleanup() {
    for f in "$l" "$r" "$u"; do
        if [ -x "$f" ]; then "$f" stop || :; "$f" disable || :; fi
    done
    rm -f "$l" "$r" "$u" "$d/caelo-lan" "$d/caelo-agent" "$d/caelo-update" "$d/gateway" "$d/uninstall.sh"
    rmdir "$d" 2>/dev/null || :
}
trap cleanup EXIT
cp caelo-lan caelo-agent caelo-update gateway uninstall.sh "$d/"
cp caelo.init "$r"
cp caelo-update.init "$u"
cp caelo-lan.init "$l"
chmod 755 "$l" "$u" "$d"/* "$r"
if [ "$start" = 1 ]; then
    "$r" enable
    "$r" start
    echo 'Шлюз установлен и ждёт WAN. Конфигурация локального WireGuard в /etc/caelo-router/local.conf'
    if [ -x /usr/bin/ucode ] && [ -s /etc/nginx/nginx.cer ] && [ -s /etc/nginx/nginx.key ] && command -v jsonfilter >/dev/null; then
        "$l" enable
        "$l" start
        addr=$(ubus call network.interface.lan status | jsonfilter -e '@["ipv4-address"][0].address' || :)
        if [ -n "$addr" ]; then printf 'Панель Caelo в домашней сети https://%s:8792/\n' "$addr"; fi
    else
        echo 'Для управления используйте SSH-туннель из инструкции Caelo'
    fi
else
    echo 'Для запуска выполните /etc/init.d/caelo-router start'
fi
trap - EXIT
