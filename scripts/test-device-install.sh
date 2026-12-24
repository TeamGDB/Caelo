#!/bin/bash
# Только одноразовый контейнер. Используем настоящие файлы выпуска,
# а запуск служб передаём тестовым systemctl и rc.common.
set -euo pipefail
[[ -e /.dockerenv && $(ls /sys/class/net) == lo && ! -e /etc/rc.common && ! -e /home/deck ]]
cd /tmp
mkdir bin deck router
export PATH="/tmp/bin:$PATH"
cat >bin/uname <<'SHELL'
#!/bin/sh
if [ "$1" = -m ]; then echo "$ARCH"; else /usr/bin/uname "$@"; fi
SHELL
cat >bin/systemctl <<'SHELL'
#!/bin/sh
echo "$*" >>/tmp/services
if [ -e /tmp/fail ] && [ "$1" = enable ]; then exit 1;fi
SHELL
chmod +x bin/*
export ARCH=x86_64
mkdir -p /home/deck/homebrew/plugins /etc/systemd/system
tar -C deck -xzf /packages/Caelo-SteamOS.tar.gz
touch /tmp/fail
if bash deck/install.sh; then exit 1; fi
test ! -e /var/lib/caelo-deck
test ! -d /home/deck/homebrew/plugins/Caelo
rm /tmp/fail
bash deck/install.sh
p=/home/deck/homebrew/plugins/Caelo
cmp "$p/main.py" /plugin/main.py
test -x "$p/bin/caelo-agent"
grep -q 'restart plugin_loader' /tmp/services
test -x /var/lib/caelo-deck/caelo-service
if bash deck/install.sh; then exit 1;fi
if bash /var/lib/caelo-deck/uninstall.sh; then exit 1; fi
mv "$p" /tmp/removed
bash /var/lib/caelo-deck/uninstall.sh
test ! -e /var/lib/caelo-deck
test ! -e /etc/systemd/system/caelo-update.service

export ARCH=aarch64
ln -s /bin/true /sbin/procd
cat >/etc/rc.common <<'SHELL'
#!/bin/sh
echo "$*" >>/tmp/services
if [ "$1" = /etc/init.d/caelo-router ] && [ "$2" = start ]; then /usr/lib/caelo-router/gateway prepare;fi
SHELL
chmod +x /etc/rc.common
tar -C router -xzf /packages/Caelo-OpenWrt-arm64.tar.gz
sh router/caelo-router/install.sh --start
test -x /usr/lib/caelo-router/caelo-agent
test -s /etc/caelo-router/local.conf
sha256sum /etc/caelo-router/local.conf >/tmp/keysum
grep -q 'caelo-router enable' /tmp/services
if sh router/caelo-router/install.sh --start;then exit 1;fi
sh /usr/lib/caelo-router/uninstall.sh
test ! -d /usr/lib/caelo-router
test ! -e /etc/init.d/caelo-router
sha256sum -c /tmp/keysum
echo 'Оба установщика проверены'
