#!/bin/sh
# Только одноразовый контейнер с --network none.
set -eu
[ -e /.dockerenv ]
[ "$(ls /sys/class/net)" = lo ]
stage=setup
trap 'rc=$?; if [ "$rc" != 0 ]; then echo "Сбой проверки шлюза на этапе $stage" >&2; fi' EXIT
ip link set lo up
ip link add testwan type dummy
ip addr add 192.0.2.1/24 dev testwan
ip link set testwan up
ip route add default via 192.0.2.254
mkdir -p /tmp/resolv.conf.d
echo 'nameserver 192.0.2.53' > /tmp/resolv.conf.d/resolv.conf.auto
r=/etc/caelo-router
# Профиль wg в Ubuntu разрешает чтение ключей в /etc/wireguard.
# Размещаем только временные данные стенда в штатном каталоге.
umask 077
mkdir -p /etc/wireguard/caelo-router "$r"
for key in client server; do
    wg genkey >"/etc/wireguard/caelo-router/$key"
    ln -s "/etc/wireguard/caelo-router/$key" "$r/$key"
done
net() { ip netns exec caelo-router "$@"; }
sha256sum /etc/resolv.conf >/tmp/resolv.before
mkdir -p /usr/share/nftables.d/chain-pre/forward
include=/usr/share/nftables.d/chain-pre/forward/92-caelo-router.nft
nft add table inet fw4
nft 'add chain inet fw4 forward { type filter hook forward priority 0; policy drop; }'
nft add rule inet fw4 forward ct state established,related accept
nft list chain inet fw4 forward >/tmp/forward.before
stage=foreign-directory
# Чужой каталог нельзя затирать даже при включённом автозапуске.
mkdir -p /etc/netns/caelo-router
dns=/etc/netns/caelo-router/resolv.conf
echo 'nameserver 192.0.2.54' >"$dns"
if /test/gateway up; then exit 1; fi
grep -qx 'nameserver 192.0.2.54' "$dns"
stage=cold-start
# В имитации холодной загрузки остаётся только старый файл в /etc.
printf '# Caelo managed resolver\nnameserver 192.0.2.54\n' >"$dns"
mkdir -p /usr/lib/caelo-router
ln -s /test/caelo-agent /usr/lib/caelo-router/caelo-agent
/test/gateway prepare
ip route del default
/test/gateway serve &
boot=$!
sleep 1
kill -0 "$boot"
if ip link show caelo-host 2>/dev/null; then exit 1; fi
ip route add default via 192.0.2.254
stage=waiting-for-wan
for i in 1 2 3 4 5 6; do
    if ! kill -0 "$boot" 2>/dev/null; then wait "$boot" || exit 1; fi
    if ip -n caelo-router link show caelo-in 2>/dev/null | grep -q 'state UNKNOWN'; then break; fi
    sleep 1
done
stage=agent-start
test -s "$r/agent.json" || sleep 1
test -s "$r/agent.json"
kill "$boot"
wait "$boot"
stage=fw4
# При переключении профиля GL.iNet заново строит цепочку forward.
test -s "$include"
/test/gateway sync-fw4
nft flush chain inet fw4 forward
nft add rule inet fw4 forward ct state established,related accept
nft -f - <<RULESET
table inet fw4 {
    chain forward {
        include "$include"
    }
}
RULESET
test "$(nft list chain inet fw4 forward |grep -c caelo-router-uplink)" = 1
nft list chain inet fw4 forward |grep -q 'iifname "caelo-host" oifname "testwan" ip saddr 169.254.217.2 accept comment "caelo-router-uplink"'
net grep -qx 'nameserver 192.0.2.53' /etc/resolv.conf
sha256sum "$r/local.conf" >/tmp/wg.before
stage=local-wg
ip link add localtest type wireguard
grep -vE '^(Address|MTU)' "$r/local.conf" > /etc/wireguard/fixture.conf
wg setconf localtest /etc/wireguard/fixture.conf
ip addr add 10.77.42.2/30 dev localtest
ip link set localtest up
ping -q -c 1 -W 2 10.77.42.1
stage=restart
# Восстановление процесса не пересоздаёт работающий WireGuard.
/test/gateway serve &
pid=$!
sleep 1
ui() { curl --fail -sS -H 'Host: 127.0.0.1:8792' -H 'Origin: http://127.0.0.1:8792' "$@" http://169.254.217.2:8792/api; }
if ui -d '{}' 2>/dev/null; then exit 1; fi
ui -H "Authorization: Bearer $(cat "$r/panel.token")" -d '{"action":"status"}' |grep -q '"up":false'
net iptables -C FORWARD -i caelo-in -o caelo0 -j ACCEPT
net iptables -S FORWARD |grep -q '^-P FORWARD DROP'
kill "$pid"
wait "$pid"
stage=traffic
/test/fixture -test.run '^TestGatewayFixture$' &
fixture=$!
for i in 1 2 3 4 5; do [ ! -s /tmp/test-state.json ] || break; sleep 1; done
mv /tmp/test-state.json "$r/agent.json"
ip route add 10.154.1.1/32 dev localtest
ip netns exec caelo-router /test/caelo-agent -router -data "$r" &
pid=$!
# Статус становится положительным лишь после проверки ТСР на следующем тике.
for i in $(seq 1 18); do
    sleep 1
    if ui -H "Authorization: Bearer $(cat "$r/panel.token")" -d '{"action":"status"}' |grep -q '"up":true'; then break; fi
    if [ "$i" = 18 ]; then echo "Проверка туннеля не прошла"; exit 1;fi
done
net ip link show caelo0 | grep -q "mtu 1376 "
net iptables -C CAELO_BYPASS -d 198.51.100.7/32 -j ACCEPT
curl -fsS --max-time 8 http://10.154.1.1/ |grep -q '10.154.1.1'
wait "$fixture"
ui -H "Authorization: Bearer $(cat "$r/panel.token")" -d '{"action":"off"}' |grep -q '"up":false'
if net iptables -S CAELO_BYPASS |grep -q '^-A'; then exit 1;fi
ping -q -c 1 -W 2 10.77.42.1
nft list chain inet fw4 forward |grep -q 'iifname "caelo-host" oifname "testwan" ip saddr 169.254.217.2 accept comment "caelo-router-uplink"'
net grep -qx 'nameserver 192.0.2.53' /etc/resolv.conf
kill "$pid"
wait "$pid"
stage=stop
/test/gateway down
[ ! -e "$include" ]
nft list chain inet fw4 forward | cmp - /tmp/forward.before
if ip link show caelo-host 2>/dev/null; then exit 1; fi
if iptables-save | grep -q caelo-host; then exit 1; fi
stage=recovery
/test/gateway up
sha256sum -c /tmp/wg.before
wg setconf localtest /etc/wireguard/fixture.conf
ping -q -c 1 -W 2 10.77.42.1 || { sleep 6; ping -q -c 1 -W 2 10.77.42.1; }
/test/gateway down
[ ! -e "$include" ]
nft list chain inet fw4 forward | cmp - /tmp/forward.before
sha256sum -c /tmp/resolv.before
