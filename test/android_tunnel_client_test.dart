import 'dart:async';

import 'package:caelo/core/access_network.dart';
import 'package:caelo/core/android_tunnel_client.dart';
import 'package:caelo/core/tunnel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('team.gdb.caelo/vpn');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('a late Android VPN path withdrawal settles before retry', (
    tester,
  ) async {
    final monitor = NetworkMonitor.instance;
    addTearDown(() => monitor.update(AccessNetwork.unknown));
    monitor.update(AccessNetwork.wifi);
    final initial = monitor.revision;
    var ready = false;
    final done = monitor.settleAfterVpnStop().then((_) => ready = true);
    await tester.pump(const Duration(milliseconds: 205));
    monitor.update(AccessNetwork.offline);
    await tester.pump(const Duration(milliseconds: 60));
    monitor.update(AccessNetwork.wifi);
    await tester.pump(const Duration(milliseconds: 100));
    expect(ready, isFalse);
    expect(monitor.revision, initial + 2);
    await tester.pump(const Duration(milliseconds: 350));
    await done;
    expect(ready, isTrue);
    expect(monitor.current, AccessNetwork.wifi);
  });

  testWidgets(
    'a real path change remains visible and offline waits are bounded',
    (tester) async {
      final monitor = NetworkMonitor.instance;
      addTearDown(() => monitor.update(AccessNetwork.unknown));
      monitor.update(AccessNetwork.wifi);
      final oldRevision = monitor.revision;
      final done = monitor.settleAfterVpnStop();
      monitor.update(AccessNetwork.mobile);
      await tester.pump(const Duration(milliseconds: 700));
      await done;
      expect(monitor.current, AccessNetwork.mobile);
      expect(monitor.revision, isNot(oldRevision));
      monitor.update(AccessNetwork.offline);
      final offline = monitor.settleAfterVpnStop();
      await tester.pump(const Duration(milliseconds: 1050));
      await offline;
      expect(monitor.current, AccessNetwork.offline);
    },
  );

  for (final action in ['stop', 'revoke', 'decline']) {
    test('Android ignores a late VPN permission response on $action', () async {
      final prompted = Completer<void>();
      final consent = Completer<bool>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'isRunning') return false;
        if (call.method == 'prepare') {
          prompted.complete();
          return consent.future;
        }
        return null;
      });
      final client = AndroidTunnelClient();
      addTearDown(client.dispose);
      final start = client.connectProfile('local-test', extended: true);
      await prompted.future;
      expect(client.current.phase, TunnelPhase.connecting);
      if (action == 'stop') {
        await client.disconnect();
      } else if (action == 'revoke') {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('revoked'),
          ),
          (_) {},
        );
      }
      consent.complete(action != 'decline');
      await start;
      expect(client.current.phase, TunnelPhase.disconnected);
      expect(client.current.failure, isNull);
      expect(calls.where((method) => method == 'establish'), isEmpty);
      expect(
        calls.where((method) => method == 'stop'),
        hasLength(action == 'stop' ? 1 : 0),
      );
    });
  }
}
