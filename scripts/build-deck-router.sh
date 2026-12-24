#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dest="$PWD/core/build"
# Убираем метаданные Finder и атрибуты файлов локальной сборки с Mac.
pack() {
 case "$(uname -s)" in
  Darwin) COPYFILE_DISABLE=1 tar --format ustar --no-xattrs -czf "$@" ;;
  *) tar --format=ustar -czf "$@" ;;
 esac
}
version=$(awk '/^version:/{split($2,v,"+"); print v[1];exit}' pubspec.yaml)
number=$(awk '/^version:/{split($2,v,"+"); print v[2];exit}' pubspec.yaml)
metadata() {
 printf '{"platform":"%s","version":"%s","build":%s}\n' "$1" "$version" "$number" > "$2/release.json"
}
build() {
 (cd core && CGO_ENABLED=0 GOOS=linux GOARCH="$1" go build -trimpath \
  -ldflags "-s -w -X github.com/TeamGDB/Caelo/core/internal/version.Version=$version -X github.com/TeamGDB/Caelo/core/internal/updateclient.Build=$number" \
  -o "$2" ./cmd/"${3:-caelo-agent}")
}
case ${1:-all} in
  deck|router|all) ;;
  *) exit 2 ;;
esac
if [ "${1:-all}" != router ]; then
 (cd packaging/decky && npm ci --ignore-scripts --no-audit --no-fund && npm run build && node test.mjs)
 out="$dest/Caelo"
 mkdir -p "$out/bin" "$out/dist"
 build amd64 "$out/bin/caelo-agent"
 build amd64 "$dest/caelo-service" caelo-service
 build amd64 "$dest/caelo-update" caelo-update
 metadata steamos-x64 "$dest"
 cp packaging/decky/caelo-update.service packaging/decky/caelo-deck.* packaging/decky/install.sh packaging/decky/uninstall.sh "$dest/"
 cp packaging/decky/main.py packaging/decky/plugin.json packaging/decky/package.json "$out/"
 node -e 'const fs=require("fs"),f=process.argv[1],j=JSON.parse(fs.readFileSync(f));j.version=process.argv[2];fs.writeFileSync(f,JSON.stringify(j,null,2)+"\n")' "$out/package.json" "$version"
 cp packaging/decky/dist/index.js "$out/dist/"
 cp LICENSE ATTRIBUTION.md "$out/"
 (cd "$dest" && rm -f Caelo-Deck.zip && zip -q Caelo-Deck.zip Caelo/main.py Caelo/plugin.json Caelo/package.json Caelo/dist/index.js Caelo/bin/caelo-agent Caelo/LICENSE Caelo/ATTRIBUTION.md)
 (cd "$dest" && pack Caelo-SteamOS.tar.gz Caelo-Deck.zip release.json caelo-update caelo-update.service caelo-service caelo-deck.service caelo-deck.socket install.sh uninstall.sh)
fi
if [ "${1:-all}" != deck ]; then
 out="$dest/caelo-router"
 mkdir -p "$out"
 build arm64 "$out/caelo-agent"
 build arm64 "$out/caelo-update" caelo-update
 build arm64 "$out/caelo-lan" caelo-lan
 metadata openwrt-arm64 "$out"
 cp packaging/openwrt/caelo-lan.init packaging/openwrt/caelo-update.init packaging/openwrt/gateway packaging/openwrt/caelo.init packaging/openwrt/install.sh packaging/openwrt/uninstall.sh LICENSE ATTRIBUTION.md "$out/"
 (cd "$dest" && pack Caelo-OpenWrt-arm64.tar.gz caelo-router/caelo-agent caelo-router/caelo-lan caelo-router/caelo-lan.init caelo-router/caelo-update caelo-router/caelo-update.init caelo-router/release.json caelo-router/gateway caelo-router/caelo.init caelo-router/install.sh caelo-router/uninstall.sh caelo-router/ATTRIBUTION.md caelo-router/LICENSE)
fi
