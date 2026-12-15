import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caelo/core/apple_tunnel_client.dart';
import 'package:caelo/core/app_storage.dart';
import 'package:caelo/core/config_store.dart';
import 'package:caelo/core/settings_store.dart';
import 'package:caelo/core/split_tunnel.dart';
import 'package:caelo/core/tunnel.dart';
import 'package:caelo/core/tunnel_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('team.gdb.caelo/vpn');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('caelo-start-');
    AppStorage.testDirectory = directory;
    SettingsStore.forgetCache();
    addTearDown(() async {
      SettingsStore.forgetCache();
      AppStorage.testDirectory = null;
      await directory.delete(recursive: true);
    });
  });

  Future<void> status(String value) => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('status', value)),
    (_) {},
  );

  for (final scenario in ['success', 'failed', 'stop']) {
    test('live XHTTP check uses the selected profile on $scenario', () async {
      final requested = Completer<void>();
      late Object? request;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isRunning') return false;
        if (call.method == 'connect') {
          request = call.arguments;
          requested.complete();
        }
        return null;
      });
      var saved = 0;
      var retries = 0;
      const config = 'caelo-mask/1 off tcp-split\nvless://fixture';
      final controller = TunnelController(
        AppleTunnelClient(),
        isConfigured: () async => true,
        prepare: (_, _) async => PreparedConnection.ready(
          'pinned',
          live: (
            config: config,
            extended: true,
            remember: () async {
              saved++;
            },
            remaining: () async {
              retries++;
              return const PreparedConnection.failed(
                TunnelFailure.startupUnconfirmed,
              );
            },
          ),
        ),
      );
      addTearDown(controller.dispose);
      final outcome = controller.toggle();
      await requested.future.timeout(const Duration(seconds: 2));
      expect(request, {'config': config, 'extended': true});
      expect(controller.value.phase, TunnelPhase.connecting);
      if (scenario == 'stop') {
        await controller.toggle();
        await status('disconnected');
      } else {
        await status(scenario == 'success' ? 'connected' : 'startupFailed');
      }
      await outcome;
      expect(saved, scenario == 'success' ? 1 : 0);
      expect(retries, scenario == 'failed' ? 1 : 0);
      if (scenario == 'failed') {
        expect(controller.value.failure, TunnelFailure.startupUnconfirmed);
      }
    });
  }

  test(
    'a live profile passes the compiled routes and no import metadata',
    () async {
      final store = SplitStore.instance;
      await store.add(
        SplitSource(
          name: 'local',
          updated: DateTime.now(),
          url: Uri.parse('https://example.org/test'),
          prefixes: const ['192.0.2.0/24'],
        ),
      );
      await store.edit((s) => s.copy(enabled: true, mode: SplitMode.only));
      addTearDown(() => store.edit((_) => const SplitSettings()));
      final requested = Completer<Map>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isRunning') return false;
        if (call.method == 'connect') requested.complete(call.arguments as Map);
        return null;
      });
      final client = AppleTunnelClient();
      addTearDown(client.dispose);
      final connect = client.connectProfile('local-test', extended: true);
      final request = await requested.future.timeout(
        const Duration(seconds: 2),
      );
      expect(request['config'], 'local-test');
      expect(request['extended'], isTrue);
      expect(jsonDecode(request['split'] as String), {
        'mode': 'only',
        'prefixes': ['192.0.2.0/24'],
      });
      await status('connected');
      await connect;
    },
  );

  test('a rejected route list is distinct from a failed proxy proof', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    final client = AppleTunnelClient();
    addTearDown(client.dispose);
    await status('splitFailed');
    await status('disconnected');
    expect(client.current.failure, TunnelFailure.splitRoutes);
  });

  for (final scenario in ['manual', 'automatic', 'stop', 'settings']) {
    test('Apple handles a late startup result for $scenario', () async {
      await ConfigStore.create('local', 'vless://fixture');
      final starts = [Completer<void>(), Completer<void>()];
      var attempts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isRunning') return false;
        if (call.method == 'connect') starts[attempts++].complete();
        return null;
      });
      final client = AppleTunnelClient();
      final controller = TunnelController(
        client,
        isConfigured: () async => true,
        prepare: (tried, _) async => PreparedConnection.ready(
          tried.isEmpty ? 'first' : 'next',
          retryable: scenario != 'manual',
        ),
      );
      addTearDown(controller.dispose);
      final result = controller.toggle();
      await starts.first.future.timeout(const Duration(seconds: 2));
      await status('connecting');
      if (scenario == 'stop') await controller.toggle();
      await status('disconnecting');
      if (scenario == 'stop' || scenario == 'settings') {
        await status('disconnected');
        await result;
        expect(controller.value.phase, TunnelPhase.disconnected);
        expect(attempts, 1);
        return;
      }
      await status('startupFailed');
      if (scenario == 'automatic') {
        await starts.last.future.timeout(const Duration(seconds: 2));
        await status('connected');
        await result;
        expect(controller.value.phase, TunnelPhase.connected);
        expect(attempts, 2);
      } else {
        await result;
        await status('disconnected');
        expect(controller.value.phase, TunnelPhase.failed);
        expect(controller.value.failure, TunnelFailure.startupUnconfirmed);
        expect(attempts, 1);
      }
    });
  }

  test(
    'Apple export keeps live failure and packet counters from the host',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'log');
        return '12:00:00.000  tunnel up\n'
            '12:00:01.000  core packet guard pressure\n'
            '12:00:02.000  state (live): {"guard_dropped_packets":3}\n';
      });
      expect(await AppleTunnelClient.extensionLog(), [
        '12:00:00.000  tunnel up',
        '12:00:01.000  core packet guard pressure',
        '12:00:02.000  state (live): {"guard_dropped_packets":3}',
      ]);
    },
  );

  test(
    'clear removes the extension history as well as the application log',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      await AppleTunnelClient.clearExtensionLog();
      expect(calls, ['clearLog']);
    },
  );

  test('an iOS reassertion does not issue another connect command', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'isRunning' ? true : null;
    });
    final client = AppleTunnelClient();
    addTearDown(client.dispose);
    await Future<void>.delayed(Duration.zero);
    await status('reasserting');
    expect(client.current.phase, TunnelPhase.connecting);
    await status('connected');
    expect(client.current.phase, TunnelPhase.connected);
    expect(calls, ['isRunning']);
  });

  test('old or unavailable hosts remain compatible', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    expect(await AppleTunnelClient.extensionLog(), isEmpty);
    await AppleTunnelClient.clearExtensionLog();
  });
  test('local packet failure is shown without releasing VPN capture', () async {
    final calls = <String>[];
    var failed = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'isRunning') return true;
      if (call.method == 'tunnelStatus') {
        return failed
            ? '{"up":false,"diagnostics":{"failure":"closed descriptor"}}'
            : '{"up":true,"diagnostics":{"counters":{}}}';
      }
      return null;
    });
    final client = AppleTunnelClient();
    addTearDown(client.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(client.current.phase, TunnelPhase.connected);
    expect(await client.latency(), isNull);
    expect(client.current.phase, TunnelPhase.failed);
    expect(client.current.failure, TunnelFailure.packetTransportStopped);
    expect(calls, ['isRunning', 'tunnelStatus']);
    for (final phase in ['connected', 'connecting']) {
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('status', phase),
        ),
        (_) {},
      );
      expect(client.current.failure, TunnelFailure.packetTransportStopped);
    }
    failed = false;
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('status', 'connected'),
      ),
      (_) {},
    );
    expect(client.current.phase, TunnelPhase.connected);
    expect(client.current.failure, isNull);
    expect(calls, isNot(contains('disconnect')));
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('status', 'disconnected'),
      ),
      (_) {},
    );
    expect(client.current.phase, TunnelPhase.disconnected);
  });

  test(
    'missing diagnostics and pressure alone are not a permanent failure',
    () {
      for (final reply in [
        null,
        '',
        'bad json',
        '[]',
        '{"up":true}',
        '{"diagnostics":{"counters":{"guard_write_pressure_events":30}}}',
        '{"diagnostics":{"failure":""}}',
      ]) {
        expect(AppleTunnelClient.localFailureIn(reply), isNull);
      }
    },
  );
}
