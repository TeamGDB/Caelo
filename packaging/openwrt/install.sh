#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ]
[ "$(uname -m)" = aarch64 ]
[ -x /sbin/procd ]
for tool in ip wg iptables iptables-restore sysctl; do command -v "$tool" >/dev/null; done
[ -c /dev/net/tun ]
if [ -e /etc/init.d/caelo-lan ] || [ -e /etc/init.d/caelo-update ] || [ -e /etc/init.d/caelo-router ] || [ -e /usr/lib/caelo-router ]; then
    echo 'Установка уже есть. Сначала проверьте её состояние.' >&2
    exit 1
fi
mkdir /usr/lib/caelo-router
cp caelo-lan caelo-agent caelo-update gateway /usr/lib/caelo-router/
cp caelo.init /etc/init.d/caelo-router
cp caelo-update.init /etc/init.d/caelo-update
cp caelo-lan.init /etc/init.d/caelo-lan
chmod 755 /etc/init.d/caelo-lan /etc/init.d/caelo-update /usr/lib/caelo-router/* /etc/init.d/caelo-router
echo 'Caelo установлен. Запуск вручную: /etc/init.d/caelo-router start'
