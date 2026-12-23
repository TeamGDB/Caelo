import 'dart:async';

import 'package:caelo/core/access_network.dart';
import 'package:caelo/core/tunnel.dart';
import 'package:caelo/core/tunnel_controller.dart';
import 'package:caelo/core/tunnel_health.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tunnel_client.dart';

void main() {
  late FakeTunnelClient client;
  late TunnelController controller;

  setUp(() {
    client = FakeTunnelClient();
    controller = TunnelController(client);
  });

  tearDown(() => controller.dispose());

  test('starts disconnected', () {
    expect(controller.value.phase, TunnelPhase.disconnected);
  });

  test('adopts whatever state the core reports', () async {
    client.emit(
      const TunnelStatus(
        phase: TunnelPhase.connected,
        node: 'Frankfurt 3',
        protocol: TunnelProtocol.amneziaWg,
        pingMs: 42,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.value.phase, TunnelPhase.connected);
    expect(controller.value.node, 'Frankfurt 3');
  });

  test('notifies listeners when the core reports a change', () async {
    var notifications = 0;
    controller.addListener(() => notifications++);

    client.emit(const TunnelStatus(phase: TunnelPhase.connecting));
    await Future<void>.delayed(Duration.zero);

    expect(notifications, 1);
  });

  test('local failure keeps capture until the explicit disconnect', () async {
    final localClient = FakeTunnelClient();
    var prepared = 0;
    final localController = TunnelController(
      localClient,
      prepare: (_, _) async {
        prepared++;
        return const PreparedConnection.ready('unused', retryable: true);
      },
    );
    addTearDown(localController.dispose);
    localClient.emit(
      const TunnelStatus(
        phase: TunnelPhase.failed,
        failure: TunnelFailure.packetTransportStopped,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(localClient.calls, isEmpty);
    expect(prepared, 0);
    localController.dismissFailure();
    expect(localController.value.failure, TunnelFailure.packetTransportStopped);
    await localController.toggle();
    expect(localClient.calls, ['disconnect']);
    expect(prepared, 0);
  });

  group('toggle', () {
    Future<void> toggleFrom(TunnelPhase phase) async {
      client.emit(TunnelStatus(phase: phase));
      await Future<void>.delayed(Duration.zero);
      await controller.toggle();
    }

    test('connects when the tunnel is down', () async {
      await toggleFrom(TunnelPhase.disconnected);
      expect(client.calls, ['connect']);
    });

    test('retries after a failure', () async {
      await toggleFrom(TunnelPhase.failed);
      expect(client.calls, ['connect']);
    });

    test('disconnects when the tunnel is up', () async {
      await toggleFrom(TunnelPhase.connected);
      expect(client.calls, ['disconnect']);
    });

    test('cancels an attempt that is still in flight', () async {
      await toggleFrom(TunnelPhase.connecting);
      expect(client.calls, ['disconnect']);
    });

    test('ignores a press while tearing down (#11)', () async {
      await toggleFrom(TunnelPhase.disconnecting);
      expect(client.calls, isEmpty);
    });
  });

  group('choosing where to connect', () {
    late _ScriptedClient scripted;

    setUp(() => scripted = _ScriptedClient());

    TunnelHealth trafficMonitor() => TunnelHealth(
      startDelay: const Duration(hours: 1),
      read: () async => {
        'up': true,
        'full_ipv4': true,
        'since_unix': 10,
        'protocol': 'VLESS',
      },
      request: (_, _) async => (stage: 'tcp', error: 'timeout', http: null),
    );

    test(
      'manual selection stays put on device failure and watchdog loss',
      () async {
        final monitor = trafficMonitor();
        var attempts = 0;
        final controller = TunnelController(
          scripted,
          health: monitor,
          prepare: (_, _) async {
            attempts++;
            return const PreparedConnection.ready('pinned');
          },
          alternative: (_, _) async =>
              fail('manual choice must not try another mask'),
        );
        addTearDown(controller.dispose);
        await controller.toggle();
        for (var i = 0; i < 3; i++) {
          await monitor.check();
        }
        expect(monitor.value, TrafficState.noReply);
        expect(controller.value.phase, TunnelPhase.connected);
        expect(scripted.disconnects, 0);
        scripted.lose();
        await Future<void>.delayed(Duration.zero);
        expect(attempts, 1);
        expect(scripted.connects, 1);
        expect(controller.value.failure, TunnelFailure.connectionLost);
      },
    );

    test(
      'two failures try one alternate profile before retiring the server',
      () async {
        final monitor = trafficMonitor();
        final order = <String>[];
        final controller = TunnelController(
          scripted,
          health: monitor,
          prepare: (tried, _) async {
            final id = tried.contains('a') ? 'b' : 'a';
            order.add('server-$id');
            return PreparedConnection.ready(id, retryable: true);
          },
          alternative: (id, _) async {
            expect(scripted.current.phase, TunnelPhase.disconnected);
            order.add('profile-$id');
            return PreparedConnection.ready(id, retryable: true);
          },
        );
        addTearDown(controller.dispose);
        await controller.toggle();
        await monitor.check();
        expect(scripted.disconnects, 0);
        await monitor.check();
        await pumpEventQueue();
        expect(order, ['server-a', 'profile-a']);
        expect(scripted.connects, 2);
        await monitor.check();
        await monitor.check();
        await pumpEventQueue();
        expect(order, ['server-a', 'profile-a', 'server-b']);
        expect(scripted.connects, 3);
      },
    );

    test(
      'a recovered path, a network change and manual selection cancel escalation',
      () async {
        final monitor = trafficMonitor();
        var automatic = true;
        final controller = TunnelController(
          scripted,
          health: monitor,
          automaticSelected: () => automatic,
          prepare: (_, _) async =>
              const PreparedConnection.ready('a', retryable: true),
        );
        addTearDown(controller.dispose);
        await controller.toggle();
        await monitor.check();
        monitor.onResult!(TrafficState.verified);
        await monitor.check();
        monitor.watch(false);
        monitor.watch(true);
        await monitor.check();
        automatic = false;
        await monitor.check();
        await pumpEventQueue();
        expect(scripted.disconnects, 0);
        expect(scripted.connects, 1);
      },
    );

    test(
      'stop during recovery cancels both the alternative and subsequent server',
      () async {
        final gate = Completer<PreparedConnection?>();
        final controller = TunnelController(
          scripted,
          health: trafficMonitor(),
          prepare: (_, _) async =>
              const PreparedConnection.ready('a', retryable: true),
          alternative: (_, _) => gate.future,
        );
        addTearDown(controller.dispose);
        await controller.toggle();
        scripted.lose();
        await pumpEventQueue();
        expect(controller.value.phase, TunnelPhase.connecting);
        await controller.toggle();
        gate.complete(null);
        await pumpEventQueue();
        expect(controller.value.phase, TunnelPhase.disconnected);
        expect(scripted.connects, 1);
      },
    );

    testWidgets('automatic retry waits for the failed VPN route to disappear', (
      tester,
    ) async {
      final network = NetworkMonitor.instance;
      network.update(AccessNetwork.wifi);
      addTearDown(() => network.update(AccessNetwork.unknown));
      scripted.outcomes = [TunnelPhase.failed, TunnelPhase.connected];
      final seen = <Set<String>>[];
      final controller = TunnelController(
        scripted,
        isConfigured: () async => true,
        settleAfterDisconnect: network.settleAfterVpnStop,
        prepare: (tried, cancelled) async {
          seen.add({...tried});
          if (tried.isNotEmpty) {
            final before = network.revision;
            await Future<void>.delayed(const Duration(milliseconds: 200));
            if (network.revision != before) {
              return const PreparedConnection.cancelled();
            }
          }
          return PreparedConnection.ready('s${seen.length}', retryable: true);
        },
      );
      addTearDown(controller.dispose);
      final pending = controller.toggle();
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 55));
      network.update(AccessNetwork.offline);
      await tester.pump(const Duration(milliseconds: 59));
      network.update(AccessNetwork.wifi);
      await tester.pump(const Duration(milliseconds: 236));
      expect(seen, hasLength(1));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(Duration.zero);
      await pending;
      expect(seen, [
        <String>{},
        {'s1'},
      ]);
      expect(controller.value.phase, TunnelPhase.connected);
      expect(scripted.connects, 2);
      await controller.toggle();
      await tester.pump();
    });

    test(
      'stop during failed-start cleanup prevents an automatic retry',
      () async {
        scripted.outcomes = [TunnelPhase.failed, TunnelPhase.connected];
        final gate = Completer<void>();
        final controller = TunnelController(
          scripted,
          isConfigured: () async => true,
          prepare: (_, _) async =>
              const PreparedConnection.ready('s1', retryable: true),
          settleAfterDisconnect: () => gate.future,
        );
        addTearDown(controller.dispose);
        final pending = controller.toggle();
        await pumpEventQueue();
        expect(controller.value.phase, TunnelPhase.connecting);
        await controller.toggle();
        gate.complete();
        await pending;
        expect(scripted.connects, 1);
        expect(controller.value.phase, TunnelPhase.disconnected);
      },
    );

    test('prepares before connecting, every time', () async {
      final order = <String>[];
      final controller = TunnelController(
        scripted..onConnect = () => order.add('connect'),
        prepare: (tried, cancelled) async {
          order.add('prepare');
          return const PreparedConnection.ready('a', retryable: true);
        },
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(order, ['prepare', 'connect']);
      expect(controller.value.phase, TunnelPhase.connected);
    });

    test('shows connecting while the choice is being made', () async {
      final gate = Completer<PreparedConnection>();
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) => gate.future,
      );
      addTearDown(controller.dispose);

      final pending = controller.toggle();
      expect(controller.value.phase, TunnelPhase.connecting);
      gate.complete(const PreparedConnection.ready('a'));
      await pending;
      expect(controller.value.phase, TunnelPhase.connected);
    });

    test('moves to the next server when one does not come up', () async {
      scripted.outcomes = [TunnelPhase.failed, TunnelPhase.connected];
      final seen = <Set<String>>[];
      var n = 0;
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async {
          seen.add({...tried});
          return PreparedConnection.ready('node-${n++}', retryable: true);
        },
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(seen, [
        <String>{},
        {'node-0'},
      ]);
      expect(scripted.connects, 2);
      expect(controller.value.phase, TunnelPhase.connected);
    });

    test('does not go elsewhere when the server was picked by hand', () async {
      scripted.outcomes = [TunnelPhase.failed];
      var prepared = 0;
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async {
          prepared++;
          return const PreparedConnection.ready('manual');
        },
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(prepared, 1);
      expect(controller.value.phase, TunnelPhase.failed);
    });

    test('gives up after the attempt limit', () async {
      scripted.outcomes = List.filled(10, TunnelPhase.failed);
      var n = 0;
      final controller = TunnelController(
        scripted,
        maxAttempts: 3,
        prepare: (tried, cancelled) async =>
            PreparedConnection.ready('n${n++}', retryable: true),
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(scripted.connects, 3);
      expect(controller.value.phase, TunnelPhase.failed);
    });

    test('says why when nothing could be chosen', () async {
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async =>
            const PreparedConnection.failed(TunnelFailure.noServerReachable),
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(controller.value.phase, TunnelPhase.failed);
      expect(controller.value.failure, TunnelFailure.noServerReachable);
      expect(scripted.connects, 0);
    });

    test('a second press while choosing stops it', () async {
      final gate = Completer<PreparedConnection>();
      var sawCancel = false;
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async {
          final result = await gate.future;
          sawCancel = cancelled();
          return result;
        },
      );
      addTearDown(controller.dispose);

      final pending = controller.toggle();
      await controller.toggle();
      expect(controller.value.phase, TunnelPhase.disconnected);
      gate.complete(const PreparedConnection.ready('a'));
      await pending;
      expect(sawCancel, isTrue);
      expect(scripted.connects, 0);
      expect(controller.value.phase, TunnelPhase.disconnected);
    });

    test('shows the latency the probe measured once connected', () async {
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async =>
            const PreparedConnection.ready('a', latencyMs: 87),
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      await Future<void>.delayed(Duration.zero);
      expect(controller.value.pingMs, 87);
    });

    test(
      'reconnect goes down and comes back up, choosing again (#111)',
      () async {
        var prepared = 0;
        final controller = TunnelController(
          scripted,
          prepare: (tried, cancelled) async =>
              PreparedConnection.ready('n${prepared++}', retryable: true),
        );
        addTearDown(controller.dispose);

        await controller.toggle();
        await controller.reconnect();

        expect(prepared, 2);
        expect(scripted.connects, 2);
        expect(controller.value.phase, TunnelPhase.connected);
      },
    );

    test('reconnect leaves a tunnel that is down alone', () async {
      var prepared = 0;
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async {
          prepared++;
          return const PreparedConnection.ready('a');
        },
      );
      addTearDown(controller.dispose);

      await controller.reconnect();
      expect(prepared, 0);
      expect(scripted.connects, 0);
    });

    test('a server that stops answering is left for another (#118)', () async {
      final seen = <Set<String>>[];
      var n = 0;
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async {
          seen.add({...tried});
          return PreparedConnection.ready('n${n++}', retryable: true);
        },
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(controller.value.phase, TunnelPhase.connected);

      scripted.lose();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, [
        <String>{},
        {'n0'},
      ]);
      expect(scripted.connects, 2);
      expect(controller.value.phase, TunnelPhase.connected);
    });

    test('a prepare that throws reads as a failed attempt', () async {
      final controller = TunnelController(
        scripted,
        prepare: (tried, cancelled) async => throw StateError('disk'),
      );
      addTearDown(controller.dispose);

      await controller.toggle();
      expect(controller.value.phase, TunnelPhase.failed);
    });
  });

  test('reconnectDifferently reaches the core', () async {
    await controller.reconnectDifferently();
    expect(client.calls, ['reconnect']);
  });
}

/// A client whose connections end the way the test says, one per call.
class _ScriptedClient implements TunnelClient {
  final _changes = StreamController<TunnelStatus>.broadcast();
  List<TunnelPhase> outcomes = [];
  int connects = 0;
  int disconnects = 0;
  void Function()? onConnect;

  @override
  TunnelStatus current = const TunnelStatus.disconnected();

  @override
  Stream<TunnelStatus> get changes => _changes.stream;

  @override
  bool get coversWholeMachine => true;

  @override
  Future<int?> latency() async => null;

  void _emit(TunnelStatus status) {
    current = status;
    _changes.add(status);
  }

  @override
  Future<void> connect() async {
    onConnect?.call();
    final outcome = connects < outcomes.length
        ? outcomes[connects]
        : TunnelPhase.connected;
    connects++;
    _emit(const TunnelStatus(phase: TunnelPhase.connecting));
    await Future<void>.delayed(Duration.zero);
    _emit(TunnelStatus(phase: outcome));
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    _emit(const TunnelStatus(phase: TunnelPhase.disconnecting));
    _emit(const TunnelStatus.disconnected());
  }

  /// The server went quiet under a live tunnel.
  void lose() => _emit(
    const TunnelStatus(
      phase: TunnelPhase.failed,
      failure: TunnelFailure.connectionLost,
    ),
  );

  @override
  Future<void> reconnectDifferently() async {}

  @override
  Future<void> dispose() => _changes.close();
}
