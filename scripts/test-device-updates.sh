#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -r "$tmp"' EXIT
cp core/build/Caelo-{SteamOS,OpenWrt-arm64}.tar.gz "$tmp/"
version=$(awk '/^version:/{split($2,v,"+");print v[1]}' pubspec.yaml)
openssl genpkey -algorithm ed25519 -out "$tmp/test.pem"
APPCAST_KEY="$(cat "$tmp/test.pem")" scripts/make-appcast.sh "$version" "$tmp" "$tmp" >/dev/null
pub=$(openssl pkey -in "$tmp/test.pem" -pubout -outform DER | tail -c 32 | openssl base64 -A)
# Временный установщик доверяет только одноразовому ключу стенда.
sed "s|FC7JiwkRA+FUJO36lY3VHWQGuQ7Mqm3e0xKbO2S98/E=|$pub|" scripts/install-device.sh > "$tmp/check.sh"
for platform in steamos-x64 openwrt-arm64; do
    sh "$tmp/check.sh" --verify-only "$platform" "$tmp"
    if sh scripts/install-device.sh --verify-only "$platform" "$tmp" >/dev/null 2>&1; then
        echo 'Установщик принял неизвестный ключ' >&2
        exit 1
    fi
done
case $(uname -s) in
 Linux) (cd core && CAELO_TEST_RELEASE="$tmp" CAELO_TEST_PUBLIC="$pub" go test -count=1 -v ./cmd/caelo-update) ;;
 *) arch=$(docker info -f '{{.Architecture}}')
    case "$arch" in aarch64) arch=arm64;; x86_64) arch=amd64;; esac
    (cd core && CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go test -c -o "$tmp/update.test" ./cmd/caelo-update)
    unlink "$tmp/test.pem"
    docker run --rm --network none -v "$tmp:/test:ro" -e CAELO_TEST_RELEASE=/test -e CAELO_TEST_PUBLIC="$pub" debian:trixie-slim /test/update.test -test.v ;;
esac
