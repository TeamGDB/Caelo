#!/bin/bash
set -euo pipefail
umask 022
cd "$(dirname "$0")"
[[ $(id -u) == 0 && $(uname -m) == x86_64 ]]
plugins=/home/deck/homebrew/plugins
d=/var/lib/caelo-deck
units=/etc/systemd/system
[[ -d $plugins ]] && systemctl is-active --quiet plugin_loader || { echo 'Сначала запустите Decky Loader' >&2; exit 1; }
for path in "$plugins/Caelo" "$d" "$units"/{caelo-update.service,caelo-deck.service,caelo-deck.socket}; do
    if [[ -e $path || -L $path ]]; then
        echo 'Установка уже есть. Используйте обновления Caelo.' >&2
        exit 1
    fi
done
stage=$(mktemp -d)
ok=0
cleanup() {
    if [[ $ok == 0 ]]; then
        systemctl disable --now caelo-update.service caelo-deck.socket 2>/dev/null || :
        systemctl stop caelo-deck.service 2>/dev/null || :
        rm -f "$units"/{caelo-update.service,caelo-deck.service,caelo-deck.socket}
        systemctl daemon-reload || :
        rm -f "$d"/{caelo-update,caelo-service,uninstall.sh}
        rmdir "$d" 2>/dev/null || :
        if [[ -e "$stage/installed" && -d "$plugins/Caelo" ]]; then
            mv -T "$plugins/Caelo" "$stage/failed" || :
            systemctl restart plugin_loader || :
        fi
    fi
    rm -r "$stage"
}
unzip -q Caelo-Deck.zip -d "$stage" || { rm -r "$stage"; exit 1; }
chmod 755 "$stage"/Caelo{,/bin,/dist,/bin/caelo-agent}
trap cleanup EXIT
install -d -m 700 "$d"
install -m 755 caelo-service caelo-update uninstall.sh "$d/"
install -m 644 caelo-update.service caelo-deck.service caelo-deck.socket "$units/"
systemctl daemon-reload
systemctl enable --now caelo-deck.socket
mv -T "$stage/Caelo" "$plugins/Caelo"
touch "$stage/installed"
systemctl restart plugin_loader
systemctl enable --now caelo-update.service
ok=1
echo 'Откройте Caelo в меню Decky'
