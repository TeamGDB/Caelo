#!/bin/bash
set -eu
cd "$(dirname "$0")"
test "$(id -u)" = 0
plugins=/home/deck/homebrew/plugins
test -d "$plugins"
if [ -e "$plugins/Caelo" ] && ! grep -q '"name": "Caelo"' "$plugins/Caelo/plugin.json"; then
 echo "Имя плагина занято" >&2
 exit 1
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
unzip -q Caelo-Deck.zip -d "$stage"
chmod 755 "$stage/Caelo/bin/caelo-agent"
install -d -m 700 /var/lib/caelo-deck
install -m 755 caelo-service /var/lib/caelo-deck/caelo-service
install -m 755 caelo-update /var/lib/caelo-deck/caelo-update
install -m 644 caelo-update.service caelo-deck.service caelo-deck.socket /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now caelo-deck.socket
if [ -e "$plugins/Caelo" ]; then
 mv "$plugins/Caelo" "$stage/previous"
fi
if ! mv "$stage/Caelo" "$plugins/Caelo"; then
 test ! -d "$stage/previous" || mv "$stage/previous" "$plugins/Caelo"
 exit 1
fi
systemctl restart plugin_loader
systemctl enable caelo-update.service
systemctl restart caelo-update.service
