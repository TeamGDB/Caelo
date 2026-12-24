// Возвращаем только данные для списка клиентов. Секреты и имена других
// профилей не выходят из процесса, даже если правила прошивки изменились.
import { connect } from 'ubus';
import { cursor } from 'uci';
import { readfile } from 'fs';
let uci = cursor(), bus = connect();
let local = readfile('/etc/caelo-router/local.conf');
let rules = [], clients = [];
if (!bus || !local || uci.get('route_policy', 'global', 'enabled') != '1' ||
    uci.get('route_policy', 'global', 'use_fw4') != '1') exit(1);
uci.foreach('route_policy', 'rule', (r) => {
    if (r.enabled != '1') return;
    let p = uci.get_all('wireguard', 'peer_' + r.peer_id);
    let managed = r.via_type == 'wireguard' && p && p.group_id == r.group_id &&
        p.end_point == '169.254.217.2:51871' && p.address_v4 == '10.77.42.2/32' &&
        length(p.public_key) == 44 && index(local, 'PublicKey = ' + p.public_key + '\n') >= 0;
    push(rules, {managed:!!managed, id:r.tunnel_id, source:r.from,
        macs:r.from_type == 'ipset' ? r.from_mac : null, kill:r.killswitch == '1'});
});
let list = bus.call('gl-clients', 'list', {});
if (!list || !list.clients) exit(1);
for (let key, c in list.clients) {
    if (c.mac) push(clients, {mac:c.mac, ip:c.ip, name:c.name, online:!!c.online});
}
print({rules, clients});
