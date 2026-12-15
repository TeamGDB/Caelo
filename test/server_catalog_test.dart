import 'dart:async';

import 'package:caelo/core/config_store.dart';
import 'package:caelo/core/server_catalog.dart';
import 'package:caelo/core/subscription.dart';
import 'package:caelo/core/subscription_fetcher.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_server_catalog.dart';

class _MeasuringCatalog implements ServerCatalog {
  static const server = ServerOption(
    id: 'user-office',
    name: 'Office',
    description: 'Work network',
    flag: '🏢',
    configId: 'office',
  );

  @override
  Future<List<ServerOption>> load() async => const [server];

  @override
  Future<int?> measureLatency(ServerOption server) async => 73;

  @override
  Future<void> activate(ServerOption server) async {}
}

class _RefreshingCatalog implements ServerCatalog {
  int measurements = 0;
  final secondMeasurement = Completer<void>();

  @override
  Future<List<ServerOption>> load() async => const [_MeasuringCatalog.server];

  @override
  Future<int?> measureLatency(ServerOption server) async {
    measurements++;
    if (measurements == 2) secondMeasurement.complete();
    return 72 + measurements;
  }

  @override
  Future<void> activate(ServerOption server) async {}
}

void main() {
  test(
    'restores and persists selection without coupling to the catalog',
    () async {
      String? saved = 'test-stockholm';
      final controller = ServerSelectionController(
        const FakeServerCatalog(),
        readSelected: () async => saved,
        writeSelected: (id) async => saved = id,
        activateConfiguration: (_) async {},
        activateNode: (_, _) async {},
      );
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.selected?.name, 'Stockholm');

      await controller.select(FakeServerCatalog.servers.last);
      expect(controller.selected?.name, 'Frankfurt');
      expect(saved, 'test-frankfurt');
    },
  );

  test('fills a missing latency after the list is already available', () async {
    final controller = ServerSelectionController(
      _MeasuringCatalog(),
      readSelected: () async => null,
      writeSelected: (_) async {},
      activateConfiguration: (_) async {},
      activateNode: (_, _) async {},
    );
    addTearDown(controller.dispose);

    // Measured because somebody opened the list (#156).
    controller.listOpen = true;
    await controller.load();
    expect(controller.servers.first.automatic, isTrue);
    expect(controller.servers.last.name, 'Office');
    await Future<void>.delayed(Duration.zero);

    expect(controller.servers.last.latencyMs, 73);
  });

  test('refreshes latency without overlapping measurement cycles', () async {
    final catalog = _RefreshingCatalog();
    final controller = ServerSelectionController(
      catalog,
      readSelected: () async => null,
      writeSelected: (_) async {},
      activateConfiguration: (_) async {},
      activateNode: (_, _) async {},
      latencyRefreshInterval: const Duration(milliseconds: 1),
    );
    addTearDown(controller.dispose);

    // Measured because somebody opened the list (#156).
    controller.listOpen = true;
    await controller.load();
    await catalog.secondMeasurement.future.timeout(const Duration(seconds: 1));
    await Future<void>.delayed(Duration.zero);

    expect(catalog.measurements, 2);
    expect(controller.servers.last.latencyMs, 74);
  });

  test('test catalog contains no endpoint or configuration material', () async {
    final servers = await const FakeServerCatalog().load();

    expect(servers, isNotEmpty);
    for (final server in servers) {
      expect(server.id, startsWith('test-'));
      expect(server.name, isNot(contains('://')));
      expect(server.description, isNot(contains('=')));
    }
  });

  test(
    'subscription catalog projects the server-owned node metadata',
    () async {
      const subscription = Subscription(
        id: 'account',
        url: 'https://example.invalid/subscription',
        nodes: [
          SubscriptionNode(
            id: 'north',
            tag: 'Aurora',
            endpoint: '<redacted>',
            position: 0,
            country: 'fi',
            description: 'Fastest available server',
          ),
        ],
      );
      final catalog = SubscriptionServerCatalog(
        loadSubscriptions: () async => const [subscription],
        loadConfigurations: () async => const [],
        probeConfiguration: (configuration) async {
          expect(configuration, '<redacted>');
          return {'latency_ms': 51};
        },
      );

      final server = (await catalog.load()).single;

      expect(server.id, 'node:account:north');
      expect(server.name, 'Aurora');
      expect(server.description, 'Fastest available server');
      expect(server.flag, '🇫🇮');
      expect(server.subscriptionId, 'account');
      expect(server.nodeId, 'north');
      expect(await catalog.measureLatency(server), 51);
    },
  );

  test(
    'selecting a subscription node activates its backend identity',
    () async {
      const node = ServerOption(
        id: 'node:account:north',
        name: 'Aurora',
        description: 'Fastest available server',
        flag: '🇫🇮',
        subscriptionId: 'account',
        nodeId: 'north',
      );
      String? activatedSubscription;
      String? activatedNode;
      final controller = ServerSelectionController(
        const FakeServerCatalog(),
        readSelected: () async => null,
        writeSelected: (_) async {},
        activateConfiguration: (_) async {},
        activateNode: (subscriptionId, nodeId) async {
          activatedSubscription = subscriptionId;
          activatedNode = nodeId;
        },
      );
      addTearDown(controller.dispose);
      controller.servers = const [node];

      await controller.select(node);

      expect(activatedSubscription, 'account');
      expect(activatedNode, 'north');
    },
  );

  test('an offer the subscription would not issue is shown, unusable and '
      'explained (#126)', () async {
    const subscription = Subscription(
      id: 'account',
      url: 'https://example.invalid/subscription',
      available: [
        AvailableServer(id: 'truffle', name: 'Truffle'),
        AvailableServer(id: 'neo', name: 'Neo'),
      ],
    );
    SubscriptionFetcher.refused.add('account:truffle');
    addTearDown(SubscriptionFetcher.refused.clear);
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [subscription],
      loadConfigurations: () async => const [],
    );

    final servers = await catalog.load();
    final truffle = servers.firstWhere((server) => server.name == 'Truffle');
    expect(truffle.available, isFalse);
    expect(truffle.reason, UnavailableReason.notIssued);
    expect(truffle.connectable, isFalse);
    expect(
      servers.firstWhere((server) => server.name == 'Neo').available,
      isTrue,
    );
  });

  test('a server issued twice is listed once (#127)', () async {
    const subscription = Subscription(
      id: 'account',
      url: 'https://example.invalid/subscription',
      nodes: [
        SubscriptionNode(
          id: 'm1',
          tag: 'ExampleNode',
          endpoint: '{}',
          position: 0,
          country: 'DE',
        ),
        SubscriptionNode(
          id: 'm2',
          tag: 'ExampleNode',
          endpoint: '{}',
          position: 1,
          country: 'DE',
        ),
        SubscriptionNode(
          id: 'b',
          tag: 'Buran',
          endpoint: '{}',
          position: 2,
          country: 'RU',
        ),
      ],
    );
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [subscription],
      loadConfigurations: () async => const [],
    );
    final names = (await catalog.load()).map((server) => server.name);
    expect(names, ['ExampleNode', 'Buran']);
  });

  test('every row says what carries it, and two kinds of connection to one '
      'server are two rows (#174)', () async {
    const subscription = Subscription(
      id: 'account',
      url: 'https://example.invalid/subscription',
      nodes: [
        SubscriptionNode(
          id: 'awg',
          tag: 'Germany',
          endpoint: '{}',
          position: 0,
          country: 'DE',
        ),
        SubscriptionNode(
          id: 'vision',
          tag: 'Germany',
          endpoint: 'vless://a',
          position: 1,
          country: 'DE',
          protocol: 'vless',
          variant: 'vless-reality-vision',
        ),
        SubscriptionNode(
          id: 'xhttp',
          tag: 'Germany',
          endpoint: 'vless://b',
          position: 2,
          country: 'DE',
          protocol: 'vless',
          variant: 'vless-tls-xhttp',
        ),
        SubscriptionNode(
          id: 'awg-again',
          tag: 'Germany',
          endpoint: '{"n":2}',
          position: 3,
          country: 'DE',
        ),
        SubscriptionNode(
          id: 'unread',
          tag: 'Finland',
          endpoint: 'vless://c',
          position: 4,
          country: 'FI',
          protocol: 'vless',
        ),
      ],
      available: [AvailableServer(id: 'kz', name: 'Kazakhstan', country: 'KZ')],
    );
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [subscription],
      loadConfigurations: () async => const [
        StoredConfig(id: 'mine', name: 'Mine'),
      ],
      protocolOfConfiguration: (config) async => 'AWG',
    );
    final servers = await catalog.load();
    expect(servers.map((server) => '${server.name} ${server.protocol}'), [
      'Germany AWG',
      'Germany VLESS · Vision',
      'Germany VLESS · XHTTP/TLS',
      'Finland VLESS',
      'Kazakhstan AWG',
      'Mine AWG',
    ]);
    expect(
      servers.map((server) => server.name),
      everyElement(isNot(contains('·'))),
      reason: 'the badge is its own element, never part of the name',
    );
  });

  test('a server issued twice connects through whichever config answers '
      '(#129)', () async {
    const subscription = Subscription(
      id: 'account',
      url: 'https://example.invalid/subscription',
      nodes: [
        SubscriptionNode(
          id: 'dead',
          tag: 'Salem',
          endpoint: 'dead',
          position: 0,
          country: 'KZ',
        ),
        SubscriptionNode(
          id: 'live',
          tag: 'Salem',
          endpoint: 'live',
          position: 1,
          country: 'KZ',
        ),
      ],
    );
    final probed = <String>[];
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [subscription],
      loadConfigurations: () async => const [],
      probeConfiguration: (endpoint) async {
        probed.add(endpoint);
        if (endpoint == 'dead') throw StateError('no answer');
        return {'latency_ms': 40};
      },
    );
    final row = (await catalog.load()).single;

    expect(await catalog.measureLatency(row), 40);
    expect(probed, ['dead', 'live']);

    probed.clear();
    expect(await catalog.measureLatency(row), 40);
    expect(probed, ['live'], reason: 'the one that worked is asked first');
  });

  test('the same server from two subscriptions is one row, with both '
      'configs behind it (#140)', () async {
    const first = Subscription(
      id: 'old',
      url: 'https://example.invalid/old',
      nodes: [
        SubscriptionNode(
          id: 'k1',
          tag: 'Kazy',
          endpoint: 'old-kazy',
          position: 0,
          country: 'KZ',
        ),
      ],
    );
    const second = Subscription(
      id: 'new',
      url: 'https://example.invalid/new',
      nodes: [
        SubscriptionNode(
          id: 'k2',
          tag: 'Kazy',
          endpoint: 'new-kazy',
          position: 0,
          country: 'KZ',
        ),
        SubscriptionNode(
          id: 'm',
          tag: 'ExampleNode',
          endpoint: 'example-node',
          position: 1,
          country: 'DE',
        ),
      ],
      available: [
        AvailableServer(id: 'example-node', name: 'ExampleNode', country: 'DE'),
      ],
    );
    final probed = <String>[];
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [first, second],
      loadConfigurations: () async => const [],
      probeConfiguration: (endpoint) async {
        probed.add(endpoint);
        if (endpoint == 'old-kazy') throw StateError('revoked');
        return {'latency_ms': 30};
      },
    );
    final rows = await catalog.load();
    expect(rows.map((row) => row.name), ['Kazy', 'ExampleNode']);
    expect(await catalog.measureLatency(rows.first), 30);
    expect(probed, ['old-kazy', 'new-kazy']);
  });

  test('a subscription its server disowned lists nothing (#140)', () async {
    const gone = Subscription(
      id: 'old',
      url: 'https://example.invalid/old',
      lastError: subscriptionGoneMessage,
      nodes: [
        SubscriptionNode(
          id: 'k1',
          tag: 'Kazy',
          endpoint: 'x',
          position: 0,
          country: 'KZ',
        ),
      ],
    );
    final catalog = SubscriptionServerCatalog(
      loadSubscriptions: () async => const [gone],
      loadConfigurations: () async => const [],
    );
    expect(await catalog.load(), isEmpty);
  });

  test('unusable servers sit below the usable ones', () async {
    final controller = ServerSelectionController(
      _ListCatalog(const [
        ServerOption(
          id: 'down',
          name: 'Down',
          description: '',
          flag: '🌐',
          nodeId: 'down',
          subscriptionId: 's',
          available: false,
          reason: UnavailableReason.maintenance,
        ),
        ServerOption(
          id: 'up',
          name: 'Up',
          description: '',
          flag: '🌐',
          nodeId: 'up',
          subscriptionId: 's',
        ),
      ]),
      readSelected: () async => null,
      writeSelected: (_) async {},
      latencyRefreshInterval: null,
    );
    addTearDown(controller.dispose);
    controller.tunnelActive = true;
    await controller.load();
    expect(controller.servers.map((s) => s.id), ['auto', 'up', 'down']);
  });
  test(
    'separate XHTTP exits and TLS variants are not merged by their label',
    () async {
      SubscriptionNode node(
        String id,
        String host,
        String variant,
        String uuid,
      ) => SubscriptionNode(
        id: id,
        tag: 'One name',
        country: 'DE',
        position: 0,
        protocol: 'vless',
        variant: variant,
        endpoint:
            'vless://$uuid@$host:443?type=xhttp&security=${variant.contains('-tls-') ? 'tls' : 'reality'}&path=%2Fx',
      );
      final catalog = SubscriptionServerCatalog(
        loadSubscriptions: () async => [
          Subscription(
            id: 's',
            url: 'https://example.invalid',
            nodes: [
              node('reality', 'one.example', 'vless-reality-xhttp', 'a'),
              node('tls', 'one.example', 'vless-tls-xhttp', 'b'),
              node('other', 'two.example', 'vless-reality-xhttp', 'c'),
              node(
                'same-exit-new-key',
                'one.example',
                'vless-reality-xhttp',
                'd',
              ),
            ],
          ),
        ],
        loadConfigurations: () async => [],
      );
      final rows = await catalog.load();
      expect(rows.map((r) => r.nodeId), ['reality', 'tls', 'other']);
      expect(rows.map((r) => r.protocol), [
        'VLESS · XHTTP',
        'VLESS · XHTTP/TLS',
        'VLESS · XHTTP',
      ]);
    },
  );
}

class _ListCatalog implements ServerCatalog {
  const _ListCatalog(this.list);
  final List<ServerOption> list;
  @override
  Future<List<ServerOption>> load() async => list;
  @override
  Future<int?> measureLatency(ServerOption server) async => null;
  @override
  Future<void> activate(ServerOption server) async {}
}
