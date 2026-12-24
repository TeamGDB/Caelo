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
case $(uname -s) in
 Linux) (cd core && CAELO_TEST_RELEASE="$tmp" CAELO_TEST_PUBLIC="$pub" go test -count=1 -v ./cmd/caelo-update) ;;
 *) arch=$(docker info -f '{{.Architecture}}')
    case "$arch" in aarch64) arch=arm64;; x86_64) arch=amd64;; esac
    (cd core && CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go test -c -o "$tmp/update.test" ./cmd/caelo-update)
    unlink "$tmp/test.pem"
    docker run --rm --network none -v "$tmp:/test:ro" -e CAELO_TEST_RELEASE=/test -e CAELO_TEST_PUBLIC="$pub" debian:trixie-slim /test/update.test -test.v ;;
esac
