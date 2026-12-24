#!/bin/sh
# Сетевые тесты получают права только внутри одноразовой сети без доступа к LAN.
set -eu
cd "$(dirname "$0")/.."
arch=$(docker info -f '{{.Architecture}}')
case "$arch" in
 aarch64|arm64) arch=arm64 ;;
 amd64|x86_64) arch=amd64 ;;
 *) exit 2 ;;
esac
docker build -q -t caelo-local-netns - <<'DOCKER'
FROM debian:trixie-slim
RUN apt-get update -qq && apt-get install -y --no-install-recommends iproute2 iptables nftables wireguard-tools ca-certificates curl procps iputils-ping
DOCKER
dir="$PWD/core/build/netns"
mkdir -p "$dir"
cp packaging/openwrt/gateway "$dir/"
(
 cd core
 export GOARCH="$arch" CGO_ENABLED=0 GOOS=linux
 go vet ./cmd/caelo-agent ./internal/system ./internal/systunnel
 go build -o "$dir/caelo-agent" ./cmd/caelo-agent
 go test -c -tags netns -o "$dir/fixture" ./cmd/caelo-agent
 go test -c -tags netns -o "$dir/sys.test" ./internal/systunnel
)
docker run --rm --network none -v "$dir:/test:ro" caelo-local-netns /test/fixture -test.skip GatewayFixture -test.v
docker run --rm --network none --cap-add=NET_ADMIN --device=/dev/net/tun -v "$dir:/test:ro" caelo-local-netns /test/sys.test -test.run 'TestNetns(SplitRoutes|LostEndpoint)'
docker run --rm --network none --cap-add=NET_ADMIN --cap-add=SYS_ADMIN --security-opt apparmor=unconfined --device=/dev/net/tun \
 -v "$dir:/test:ro" -v "$PWD/packaging/openwrt/test-gateway.sh:/check:ro" caelo-local-netns sh /check
