import 'dart:async';
import 'dart:io';
import 'package:caelo/core/access_network.dart';
import 'package:caelo/core/app_storage.dart';
import 'package:caelo/core/diagnostics.dart';
import 'package:caelo/core/ffi/core_library.dart';
import 'package:caelo/core/mask_picker.dart';
import 'package:caelo/core/masking.dart';
import 'package:caelo/core/settings_store.dart';
import 'package:caelo/core/tunnel_health.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> snapshot(
  int tx,
  int rx, {
  int since = 12345,
  bool full = true,
  bool awg = false,
}) => {
  'up': true,
  'protocol': awg ? 'AmneziaWG' : 'VLESS',
  'full_ipv4': full,
  'variant': awg ? null : 'vless-reality-xhttp',
  'mask_profile': awg ? 'ntp' : 'tcp-split',
  'since_unix': since,
  'diagnostics': {
    'counters': {
      if (awg) ...{
        'tx_bytes': tx,
        'rx_bytes': rx,
      } else ...{
        'outbound_uplink_bytes': tx,
        'outbound_downlink_bytes': rx,
        'guard_host_read_packets': tx,
        'guard_host_write_packets': rx,
      },
    },
  },
};

const ok = (stage: 'complete', error: null, http: 200);
const timeout = (stage: 'tcp', error: 'timeout', http: null);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('team.gdb.caelo/vpn');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('caelo-log-test-');
    AppStorage.testDirectory = directory;
    SettingsStore.forgetCache();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'log') {
        return '2026-12-15T12:15:05.001Z  core 192.0.2.22 [2001:db8::4]:443 https://example.invalid/sub/hidden';
      }
      return null;
    });
    await Diagnostics.setEnabled(true);
  });
  tearDown(() async {
    await Diagnostics.setEnabled(false);
    messenger.setMockMethodCallHandler(channel, null);
    NetworkMonitor.instance.update(AccessNetwork.unknown);
    AppStorage.testDirectory = null;
    SettingsStore.forgetCache();
    await directory.delete(recursive: true);
  });

  test(
    'exports the failed and winning profile in order without credentials or addresses',
    () async {
      Diagnostics.beginConnection(recovery: false);
      Diagnostics.record(
        'example.invalid:443 192.0.2.1:80 2001:db8::1 vless://user-id@host:443?pbk=hello',
      );
      Diagnostics.record(
        'private_key=supersecret token=abcdefgh https://x.invalid/secret/123?key=ok',
      );
      Diagnostics.record('UUID 12345678-1234-1234-1234-123456789abc');
      final picker = MaskPicker(
        validate: (s) => {
          'mask_profile': s
              .split(' ')[2]
              .split('\n')
              .first
              .replaceFirst('off', ''),
        },
      );
      var count = 0;
      await picker.probe(
        'raw confidential config',
        const MaskSelection(enabled: true, automatic: true),
        search: MaskSearch.connect,
        server: 'ExampleNode',
        protocol: 'VLESS',
        cancelled: () => false,
        send: (text) async {
          if (count++ == 0) {
            throw CoreFailure(
              'context deadline exceeded at https://private.test/',
            );
          }
          return {
            'status': '200 OK',
            'elapsed_ms': 452,
            'latency_ms': 62,
            'body': 'NEVER_DISPLAY',
          };
        },
      );
      final file = await Diagnostics.export();
      final text = await file.readAsString();
      for (final s in [
        'profile=tcp-split',
        'profile=tcp-multi',
        'result=failed',
        'reason=timeout',
        'server=ExampleNode',
        'http=200',
        'rtt_ms=62',
        'first_ms=452',
        'event=connection_start',
      ]) {
        expect(text, contains(s));
      }
      expect(
        text.indexOf('profile=tcp-split'),
        lessThan(text.indexOf('profile=tcp-multi')),
      );
      for (final s in [
        'supersecret',
        'abcdefgh',
        'example.invalid',
        '192.0.2',
        '2001:db8',
        'vless://',
        'https://',
        'user-id',
        'hidden',
        '12345678-',
        'raw confidential',
        'NEVER_DISPLAY',
      ]) {
        expect(text, isNot(contains(s)));
      }
      expect(text, matches(RegExp(r'T\d\d:\d\d:\d\d\.\d+Z')));
      await Diagnostics.setEnabled(false);
      Diagnostics.record('disabled');
      expect(Diagnostics.merged(), isEmpty);
      expect(await file.exists(), isFalse);
      expect(await (await AppStorage.file('diagnostic.log')).exists(), isFalse);
    },
  );

  test(
    'existing long history is bounded on restore and clear wins queued appends',
    () async {
      final file = await AppStorage.file('diagnostic.log');
      await Diagnostics.clear();
      await file.writeAsString(
        List.generate(1200, (i) => '12:00:00.001  event=$i').join('\n'),
      );
      await Diagnostics.load();
      expect((await file.readAsLines()).length, lessThanOrEqualTo(801));
      for (var i = 0; i < 15; i++) {
        Diagnostics.record('queued $i');
      }
      await Diagnostics.clear();
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'Android requires actual device traffic, even with an internal HTTP 200',
    () async {
      var n = 0, secondary = 0;
      var routed = false;
      final monitor = TunnelHealth(
        read: () async {
          final status = snapshot(n, n);
          final details = (status['diagnostics'] as Map)['counters'] as Map;
          details['tun_uplink_bytes'] = routed ? n : 0;
          details['tun_downlink_bytes'] = routed ? n : 0;
          return status;
        },
        requireTunCounters: true,
        request: (_, _) async {
          n++;
          return ok;
        },
        secondary: (_) async {
          secondary++;
          return timeout;
        },
      );
      addTearDown(monitor.dispose);
      monitor.watch(true);
      await monitor.check();
      expect(monitor.value, TrafficState.unverified);
      routed = true;
      await monitor.check();
      expect(monitor.value, TrafficState.verified);
      expect(secondary, 2);
    },
  );

  test(
    'a rejected first site can be confirmed by an independent named site',
    () async {
      var n = 0;
      final monitor = TunnelHealth(
        read: () async => snapshot(n, n, awg: true),
        request: (address, _) async {
          expect(address, isFalse);
          return (stage: 'http', error: 'http_status', http: 403);
        },
        secondary: (_) async {
          n++;
          return (stage: 'complete', error: null, http: 204);
        },
      );
      addTearDown(monitor.dispose);
      monitor.watch(true);
      await monitor.check();
      expect(monitor.value, TrafficState.verified);
      expect((await Diagnostics.render()), contains('target=secondary'));
    },
  );

  test(
    'OS connected with outbound traffic only records a separate data failure',
    () async {
      var writes = 0, calls = 0;
      final health = TunnelHealth(
        read: () async => snapshot(writes, 0),
        request: (address, stale) async {
          writes += 5;
          calls++;
          return timeout;
        },
      );
      addTearDown(health.dispose);
      health.watch(true);
      await health.check();
      expect(health.value, TrafficState.noReply);
      expect(calls, 2);
      expect(Diagnostics.lastTrafficState, 'noReply');
      final output = await Diagnostics.render();
      for (final s in [
        'tx_delta=10',
        'rx_delta=0',
        'reason=no_return_traffic',
        'stage=tcp',
        'target=hostname',
        'target=ipv4',
        'profile=tcp-split',
        'vless-reality-xhttp',
      ]) {
        expect(output, contains(s));
      }
    },
  );

  test(
    'distinguishes a name lookup failure and confirms recovery with AWG counters',
    () async {
      var n = 0, dns = true;
      final health = TunnelHealth(
        read: () async => snapshot(n, n, awg: true),
        request: (address, stale) async {
          if (!address && dns) return (stage: 'dns', error: 'dns', http: null);
          n++;
          return ok;
        },
      );
      addTearDown(health.dispose);
      health.watch(true);
      await health.check();
      expect(health.value, TrafficState.dns);
      dns = false;
      await health.check(manual: true);
      expect(health.value, TrafficState.verified);
      expect(Diagnostics.lastTrafficState, 'verified');
    },
  );

  test(
    'a successful control request never certifies the phone path or pollutes its counters',
    () async {
      var viaEngine = 0, direct = 0, checks = 0;
      final monitor = TunnelHealth(
        read: () async {
          final value = snapshot(direct, direct);
          final counters = value['diagnostics']['counters'] as Map;
          counters['guard_engine_write_packets'] = viaEngine;
          counters['peer_tcp_attempts'] = viaEngine;
          counters['peer_tcp_connected'] = direct;
          return value;
        },
        request: (ip, stale) async {
          viaEngine++;
          return timeout;
        },
        checkProxy: () async {
          checks++;
          direct++;
          return {
            'result': 'ok',
            'stage': 'complete',
            'http': 200,
            'elapsed_ms': 23,
          };
        },
      );
      addTearDown(monitor.dispose);
      monitor.watch(true);
      await monitor.check();
      expect(monitor.value, TrafficState.noReply);
      expect(Diagnostics.lastTrafficReason, 'proxy_ok_device_failed');
      final text = await Diagnostics.render();
      expect(text, contains('event=proxy_control'));
      expect(text, contains('tx_delta=0 rx_delta=0'));
      expect(text, contains('dial=2 tcp_ok=0'));
      expect(text, contains('tx_delta=1 rx_delta=1'));
      await monitor.check();
      expect(checks, 1);
      await monitor.check(manual: true);
      expect(checks, 2);
      await Diagnostics.setEnabled(false);
      await monitor.check(manual: true);
      expect(checks, 2);
    },
  );

  test('an answer only from the fallback cannot confirm full access', () async {
    var n = 0;
    final health = TunnelHealth(
      read: () async => snapshot(n, n),
      request: (address, stale) async {
        n++;
        return address ? ok : timeout;
      },
    );
    addTearDown(health.dispose);
    health.watch(true);
    await health.check();
    expect(health.value, TrafficState.fallback);
    expect(await Diagnostics.render(), contains('only_ip_responded'));
  });

  test(
    'a successful backup cannot hide a stall in the primary window',
    () async {
      var tx = 0, rx = 0;
      final monitor = TunnelHealth(
        read: () async {
          final s = snapshot(tx, rx);
          final counters = s['diagnostics']['counters'] as Map;
          counters['peer_tx_bytes'] = tx * 2;
          counters['peer_rx_bytes'] = rx * 2;
          return s;
        },
        request: (byAddress, stale) async {
          tx += 100;
          if (!byAddress) return (stage: 'http', error: 'timeout', http: null);
          rx = 200;
          return ok;
        },
      );
      addTearDown(monitor.dispose);
      monitor.watch(true);
      await monitor.check();
      expect(monitor.value, TrafficState.fallback);
      // The export repeats recent events in its summary. Only inspect the
      // timeline when counting individual requests.
      final lines = Diagnostics.merged();
      final early = lines.singleWhere(
        (l) => l.contains('event=traffic_before_fallback'),
      );
      expect(early, contains('stage=http'));
      expect(early, contains('tx_delta=100 rx_delta=0'));
      expect(early, contains('peer_tx=200 peer_rx=0'));
      final whole = lines.singleWhere((l) => l.contains('event=traffic_end'));
      expect(whole, contains('tx_delta=200 rx_delta=200'));
      expect(whole, contains('reason=only_ip_responded'));
    },
  );

  test(
    'a direct reply without tunnel traffic or on a replaced session is not proof',
    () async {
      var session = 1;
      var replace = false;
      var full = true;
      var calls = 0;
      final health = TunnelHealth(
        read: () async => snapshot(12, 9, since: session, full: full),
        request: (address, stale) async {
          if (replace) session++;
          calls++;
          return ok;
        },
      );
      addTearDown(health.dispose);
      health.watch(true);
      await health.check();
      expect(health.value, TrafficState.unverified);
      replace = true;
      await health.check();
      expect(health.value, TrafficState.unverified);
      full = false;
      await health.check();
      expect(health.value, TrafficState.partial);
      expect(calls, 2);
    },
  );

  test(
    'a late response after disconnect or network change cannot report success',
    () async {
      final pending = Completer<TrafficReply>();
      final sent = Completer<void>();
      final health = TunnelHealth(
        read: () async => snapshot(1, 1),
        request: (address, stale) {
          sent.complete();
          return pending.future;
        },
      );
      addTearDown(health.dispose);
      health.watch(true);
      final job = health.check();
      await sent.future;
      NetworkMonitor.instance.update(AccessNetwork.offline);
      pending.complete(ok);
      await job;
      expect(health.value, TrafficState.offline);
      health.watch(false);
      expect(health.value, TrafficState.idle);
    },
  );
}
