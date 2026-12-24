#!/bin/bash
set -eu
[[ $(id -u) == 0 ]]
d=/var/lib/caelo-deck
p=/home/deck/homebrew/plugins/Caelo
[[ -d $d && ! -L $d && -x $d/caelo-service ]]
if [[ -e /sys/class/net/caelo0 ]]; then
    echo 'Сначала отключите VPN' >&2
    exit 1
fi
if [[ -e $p || -L $p ]]; then
    echo 'Сначала удалите плагин Caelo через настройки Decky' >&2
    exit 1
fi
systemctl disable --now caelo-update.service caelo-deck.socket
systemctl stop caelo-deck.service
rm -f /etc/systemd/system/{caelo-update.service,caelo-deck.service,caelo-deck.socket}
systemctl daemon-reload
rm -f "$d"/{caelo-update,caelo-service,uninstall.sh,automatic,rejected.json}
rmdir "$d" 2>/dev/null || :
echo 'Службы удалены. Настройки остались в ~/.local/share/caelo-deck пользователя deck'
