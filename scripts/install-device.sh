#!/bin/sh
# Одинаковая проверка подписи на SteamOS и OpenWrt. Скрипт запускается
# из опубликованного тега, а версия и платформа входят в подписанный архив.
set -eu
umask 077
die() { echo "$*" >&2; exit 1; }
source_dir=
if [ "$#" = 3 ] && [ "$1" = --verify-only ]; then
    platform=$2
    source_dir=$(cd "$3" && pwd -P)
elif [ "$#" = 0 ]; then
    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64)
            [ -d /home/deck/homebrew/plugins ] || die 'Сначала установите Decky Loader'
            [ "$(id -un)" = deck ] || die 'Откройте Konsole от пользователя deck'
            platform=steamos-x64 ;;
        Linux-aarch64)
            [ -x /sbin/procd ] && [ "$(id -u)" = 0 ] || die 'Нужен root на OpenWrt ARM64'
            platform=openwrt-arm64 ;;
        *) die 'Поддерживаются SteamOS x86-64 и OpenWrt ARM64' ;;
    esac
else
    die 'Запустите установщик без параметров'
fi
case "$platform" in
    steamos-x64) package=Caelo-SteamOS.tar.gz; root=. ;;
    openwrt-arm64) package=Caelo-OpenWrt-arm64.tar.gz; root=caelo-router ;;
    *) die 'Неизвестная платформа' ;;
esac
for tool in curl openssl sha256sum tar; do command -v "$tool" >/dev/null || die "Нужна команда $tool"; done
if ! command -v jsonfilter >/dev/null && ! command -v python3 >/dev/null; then
    die 'Нужен jsonfilter или Python 3'
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
get() {
    if [ -n "$source_dir" ]; then
        cp "$source_dir/$2" "$2"
    else
        curl -q --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
            --max-redirs 5 --connect-timeout 12 --max-time 180 --max-filesize "$3" -o "$2" "$1"
    fi
}
field() {
    if command -v jsonfilter >/dev/null; then
        if [ "$#" = 3 ]; then jsonfilter -i "$1" -e "@.artifacts[\"$3\"].$2"
        else jsonfilter -i "$1" -e "@.$2"; fi
    else
        python3 -c 'import json,sys
data=json.load(open(sys.argv[1]))
if len(sys.argv)==4: data=data["artifacts"][sys.argv[3]]
print(data[sys.argv[2]])' "$@"
    fi
}
get 'https://teamgdb.github.io/Caelo/latest.json' latest.json 262144
version=$(field latest.json version)
build=$(field latest.json build)
printf '%s\n' "$version" | grep -Eq '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$' || die 'Ошибка версии'
printf '%s\n' "$build" | grep -Eq '^[1-9][0-9]{0,8}$' || die 'Ошибка номера сборки'
url=$(field latest.json url "$platform")
[ "$url" = "https://github.com/TeamGDB/Caelo/releases/download/v$version/$package" ] || die 'Неверный адрес пакета'
size=$(field latest.json size "$platform")
[ "$size" -gt 0 ] && [ "$size" -le 67108864 ] || die 'Неверный размер'
hash=$(field latest.json sha256 "$platform")
sig=$(field latest.json ed25519 "$platform")
printf '%s' "$sig" | openssl base64 -A -d -out signature
[ "$(wc -c <signature)" -eq 64 ] || die 'Отсутствует подпись'
echo "Caelo $version ($build) · $platform"
get "$url" "$package" "$size"
[ "$(wc -c <"$package")" -eq "$size" ] || die 'Неполная загрузка'
[ "$(sha256sum "$package" | cut -d' ' -f1)" = "$hash" ] || die 'Контрольная сумма не совпала'
verified=no
for key in \
    'FC7JiwkRA+FUJO36lY3VHWQGuQ7Mqm3e0xKbO2S98/E=' \
    'YO9ZAcc1L0Ugzn84y5DS+md61cOU7wT3lf9PQ6xkZYk='
do
    printf 'MCowBQYDK2VwAyEA%s' "$key" | openssl base64 -A -d -out public.der
    if openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey public.der -sigfile signature -in "$package" >/dev/null 2>&1; then
        verified=yes
        break
    fi
done
[ "$verified" = yes ] || die 'Не удалось проверить подпись Ed25519'
tar -xzf "$package"
meta=$root/release.json
[ "$(field "$meta" version)" = "$version" ] && [ "$(field "$meta" build)" = "$build" ] &&
    [ "$(field "$meta" platform)" = "$platform" ] || die 'Архив не соответствует выпуску'
echo 'Подпись и версия проверены'
if [ -n "$source_dir" ]; then exit 0; fi
if [ "$platform" = steamos-x64 ]; then
    sudo bash ./install.sh
else
    sh caelo-router/install.sh --start
fi
