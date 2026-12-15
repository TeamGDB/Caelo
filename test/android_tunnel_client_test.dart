import 'dart:async';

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
