// Проверку выполняет прошивка. Пароль и sid приходят через stdin, наружу
// возвращается только решение без идентификатора сессии администратора.
import { connect } from 'ubus';
import { cursor } from 'uci';
import { stdin } from 'fs';

function check() {
    let request = json(stdin.read('all'));
    let bus = connect();
    if (!bus) return 'unavailable';
    if (request.kind == 'gl') {
        let session = bus.call('gl-session', 'session', {sid:request.credential});
        return session && session.aclgroup == 'root' ? 'ok' : 'denied';
    }
    if (request.kind != 'password' || !length(request.credential)) return 'denied';
    let valid = false, accounts = 0;
    cursor().foreach('rpcd', 'login', (item) => {
        if (item.username == 'root') {
            accounts++;
            valid = item.password == '$p$root';
        }
    });
    if (accounts != 1 || !valid) return 'unavailable';
    let s = bus.call('session', 'login', {
        username:'root', password:request.credential, timeout:15
    });
    if (!s || !s.ubus_rpc_session) return 'denied';
    let sid = s.ubus_rpc_session;
    let user = bus.call('session', 'get', {ubus_rpc_session:sid, keys:['username']});
    bus.call('session', 'destroy', {ubus_rpc_session:sid});
    if (bus.error()) return 'unavailable';
    return user && user.values && user.values.username == 'root' ? 'ok' : 'denied';
}
print(check());
