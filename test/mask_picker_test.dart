import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caelo/core/app_storage.dart';
import 'package:caelo/core/access_network.dart';
import 'package:caelo/core/config_store.dart';
import 'package:caelo/core/ffi/core_library.dart';
import 'package:caelo/core/mask_picker.dart';
import 'package:caelo/core/masking.dart';
import 'package:caelo/core/server_catalog.dart';
import 'package:caelo/core/settings_store.dart';
import 'package:caelo/core/subscription.dart';
import 'package:caelo/core/tunnel.dart';
import 'package:caelo/core/tunnel_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _auto = MaskSelection(enabled: true, automatic: true);
const _awg = 'local-config-with-private-data';
const _link = 'vless://fixture';
const _ok = {'status': '200 OK', 'latency_ms': 21, 'elapsed_ms': 204};

Map<String, dynamic> _validate(String encoded) {
  final lines = encoded.split('\n');
  final fields = lines.first.split(' ');
  final tcp = lines.last.startsWith('vless:');
  final id = fields[tcp ? 2 : 1];
  if (tcp && lines.last.endsWith('h3') && id != 'off') {
    throw CoreFailure('TCP unsupported');
  }
  if (lines.last.endsWith('no-noise') && id.startsWith('udplen-jumbo')) {
    throw CoreFailure('requires junk');
  }
  return {'mask_profile': id == 'off' ? '' : id};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late MaskPicker picker;
  late List<String> sent;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('caelo-mask-search-');
    AppStorage.testDirectory = directory;
    SettingsStore.forgetCache();
    picker = MaskPicker(validate: _validate);
    sent = [];
  });

  tearDown(() async {
    NetworkMonitor.instance.update(AccessNetwork.unknown);
    SettingsStore.forgetCache();
    AppStorage.testDirectory = null;
    await directory.delete(recursive: true);
  });

  Future<Map<String, dynamic>?> search({
    String raw = _awg,
    MaskSelection choice = _auto,
    MaskSearch mode = MaskSearch.connect,
    int success = 2,
    List<MaskAttempt>? steps,
  }) => picker.probe(
    raw,
    choice,
    search: mode,
    cancelled: () => false,
    onAttempt: steps?.add,
    send: (text) async {
      sent.add(text);
      if (sent.length != success) throw CoreFailure('no reply');
      return _ok;
    },
  );

  test(
    'extended checking defaults off and survives only as a local preference',
    () async {
      expect(_auto.stabilityEnabled, isFalse);
      final old = MaskSelection.fromSettings({
        'masking': {
          'enabled': true,
          'automatic': true,
          'udp': 'dtls',
          'tcp': 'tcp-multi',
        },
      });
      expect(old.verifyStability, isFalse);
      await SettingsStore.setMasking(old.withStability(true));
      SettingsStore.forgetCache();
      final saved = await SettingsStore.masking();
      expect(saved.stabilityEnabled, isTrue);
      expect(saved.apply(_awg), old.apply(_awg));
      expect(
        saved.choose(MaskTransport.udp, 'ntp').resetProfiles().stabilityEnabled,
        isTrue,
      );
      expect(saved.withAutomatic(false).stabilityEnabled, isFalse);
      expect(saved.toggle(false).stabilityEnabled, isFalse);
      expect(saved.toggle(false).toggle(true).stabilityEnabled, isTrue);
    },
  );

  test(
    'a short-lived candidate is skipped and only the complete series is remembered',
    () async {
      final mode = _auto.withStability(true);
      final updates = <MaskAttempt>[];
      final result = await picker.probe(
        _awg,
        mode,
        search: MaskSearch.full,
        cancelled: () => false,
        onAttempt: updates.add,
        send: (_) => throw StateError('must not open a second tunnel'),
        verify: (text, stop, report) async {
          sent.add(text);
          report(1);
          expect(await picker.history.lookup(_awg), isNull);
          if (sent.length == 1) throw CoreFailure('connection lost');
          if (sent.length == 2) return {..._ok, 'stability_checks': 2};
          if (sent.length == 3) return _ok;
          if (sent.length == 4) {
            return {..._ok, 'stability_checks': 4, 'status': '502 Bad Gateway'};
          }
          report(2);
          report(3);
          return {..._ok, 'stability_checks': 4};
        },
      );
      expect(result?['latency_ms'], 21);
      expect(sent, hasLength(5));
      expect(updates.last.number, 5);
      expect(updates.last.checks, 4);
      expect(updates.where((s) => s.checks == 4), hasLength(1));
      expect(updates.where((s) => s.checks == 0), hasLength(5));
      expect(await picker.forConnection(_awg, mode), sent.last);
    },
  );

  test(
    'cached choices are rechecked on connect and a cancelled series cannot win',
    () async {
      final mode = _auto.withStability(true);
      await picker.history.remember(_link, 'tcp-compact');
      bool cancel = false;
      final result = await picker.probe(
        _link,
        mode,
        search: MaskSearch.connect,
        cancelled: () => cancel,
        send: (_) => throw StateError('unexpected short probe'),
        verify: (text, stop, report) async {
          sent.add(text);
          report(1);
          if (sent.length == 1) throw CoreFailure('timed out');
          cancel = true;
          expect(stop(), isTrue);
          return {..._ok, 'stability_checks': 4};
        },
      );
      expect(result, isNull);
      expect(sent, hasLength(2));
      expect(sent.first, contains('tcp-compact'));
      expect(await picker.history.lookup(_link), 'tcp-compact');
    },
  );

  test(
    'background samples do not promote unverified choices or start a long check',
    () async {
      final mode = _auto.withStability(true);
      expect(
        await search(choice: mode, mode: MaskSearch.single, success: 1),
        _ok,
      );
      expect(await picker.history.lookup(_awg), isNull);
      sent.clear();
      expect(
        await search(
          choice: mode.choose(MaskTransport.udp, MaskSelection.off),
          success: 1,
        ),
        _ok,
      );
      expect(sent.single, _awg);
      expect(await picker.history.lookup(_awg), isNull);
    },
  );

  test(
    'pinned XHTTP uses the live proxy first and retries only other profiles',
    () async {
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      await SettingsStore.setMasking(_auto.withStability(true));
      final config = await ConfigStore.create('local', _link);
      var reject = false;
      final catalog = SubscriptionServerCatalog(
        maskPicker: picker,
        loadSubscriptions: () async => [],
        loadConfigurations: () async => [config],
        protocolOfConfiguration: (_) async => 'VLESS · XHTTP',
        verifyConfiguration: (text, cancelled, progress) async {
          sent.add(text);
          if (reject) throw CoreFailure('timeout');
          progress(4);
          return {..._ok, 'stability_checks': 4};
        },
      );
      final controller = ServerSelectionController(
        catalog,
        liveXHttp: true,
        backgroundMeasurement: false,
        checkSubscriptions: () async => false,
      );
      addTearDown(controller.dispose);
      final node = (await catalog.load()).single;
      controller.servers = [node];
      controller.selected = node;
      Future<PreparedConnection> prepare() =>
          controller.prepareConnection({}, () => false);
      final first = await prepare();
      expect(first.live?.extended, isTrue);
      expect(first.live?.config, 'caelo-mask/1 off tcp-split\n$_link');
      expect(sent, isEmpty);
      expect(await picker.history.lookup(_link), isNull);
      NetworkMonitor.instance.update(AccessNetwork.offline);
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      await first.live!.remember();
      expect(await picker.history.lookup(_link), 'tcp-split');
      expect(controller.activeMask?.checks, MaskPicker.stabilityChecks);
      final next = await prepare();
      final retry = await next.live!.remaining();
      expect(retry.id, node.id);
      expect(retry.live, isNull);
      expect(sent.single, contains('tcp-multi'));
      expect(controller.activeMask?.profile?.id, 'tcp-multi');
      sent.clear();
      final again = await prepare();
      expect(again.live?.config, contains('tcp-multi'));
      reject = true;
      final failed = await again.live!.remaining();
      expect(failed.failure, TunnelFailure.startupUnconfirmed);
      expect(sent, hasLength(3));
      expect(sent.every((text) => !text.contains('tcp-multi')), isTrue);
      sent.clear();
      final stale = await prepare();
      NetworkMonitor.instance.update(AccessNetwork.mobile);
      expect((await stale.live!.remaining()).id, isNull);
      await stale.live!.remember();
      expect(await picker.history.lookup(_link), isNull);
      expect(sent, isEmpty);
    },
  );

  test(
    'an exact test ignores the old priority, never falls back, and commits only success',
    () async {
      await SettingsStore.setMasking(_auto);
      await picker.history.remember(_awg, 'quic');
      final config = await ConfigStore.create('local', _awg);
      var status = '503 Unavailable';
      final catalog = SubscriptionServerCatalog(
        maskPicker: picker,
        loadSubscriptions: () async => [],
        loadConfigurations: () async => [config],
        protocolOfConfiguration: (_) async => 'AWG',
        probeConfiguration: (text) async {
          sent.add(text);
          return {..._ok, 'status': status};
        },
      );
      final controller = ServerSelectionController(
        catalog,
        backgroundMeasurement: false,
      );
      addTearDown(controller.dispose);
      final node = (await catalog.load()).single.withLatency(44);
      controller.servers = [node];
      controller.selected = node;
      final options = await controller.profilesFor(node);
      expect(options.saved?.id, 'quic');
      expect(
        options.profiles.every((p) => p.transport == MaskTransport.udp),
        isTrue,
      );
      final dtls = options.profiles.firstWhere((p) => p.id == 'dtls');
      expect(await controller.testConnection(node, exact: dtls), isNull);
      expect(sent.single, 'caelo-mask/1 dtls off\n$_awg');
      expect(controller.selected!.latencyMs, 44);
      expect(controller.selected!.unreachable, isFalse);
      expect((await controller.profilesFor(node)).saved?.id, 'quic');
      status = '200 OK';
      expect(await controller.testConnection(node, exact: dtls), 21);
      expect(sent, hasLength(2));
      expect(sent.first, sent.last);
      final restarted = MaskPicker(validate: _validate);
      expect(await restarted.forConnection(_awg, _auto), sent.last);
      expect((await controller.profilesFor(node)).saved?.id, 'dtls');
      expect((await SettingsStore.masking()).udp, MaskSelection.defaultUdp);
      expect(await ConfigStore.read(), _awg);
      final incompatible = (await MaskProfile.load()).firstWhere(
        (p) => p.id == 'tcp-split',
      );
      expect(
        await controller.testConnection(node, exact: incompatible),
        isNull,
      );
      expect(sent, hasLength(2));
      expect(await picker.history.lookup(_awg), 'dtls');
    },
  );

  test(
    'exact checks honour stability and use separate histories for Wi-Fi and mobile',
    () async {
      final monitor = NetworkMonitor.instance;
      final mode = _auto.withStability(true);
      final initial = monitor.revision;
      monitor.update(AccessNetwork.wifi);
      monitor.update(AccessNetwork.wifi);
      expect(monitor.revision, initial + 1);
      await picker.history.remember(_link, 'tcp-compact');
      monitor.update(AccessNetwork.mobile);
      final options = await picker.profilesFor(_link, mode);
      expect(options.saved, isNull);
      final profile = options.profiles.firstWhere((p) => p.id == 'tcp-multi');
      final steps = <MaskAttempt>[];
      expect(
        await picker.probe(
          _link,
          mode,
          search: MaskSearch.full,
          exact: profile,
          cancelled: () => false,
          send: (_) => throw StateError('unexpected short probe'),
          onAttempt: steps.add,
          verify: (text, stop, progress) async {
            sent.add(text);
            progress(1);
            return {..._ok, 'stability_checks': 4};
          },
        ),
        isNotNull,
      );
      expect(steps.every((step) => step.total == 1), isTrue);
      expect(await picker.forConnection(_link, mode), sent.single);
      monitor.update(AccessNetwork.wifi);
      expect((await picker.profilesFor(_link, mode)).saved?.id, 'tcp-compact');
      expect(
        await picker.probe(
          _link,
          _auto,
          search: MaskSearch.full,
          exact: profile,
          cancelled: () => false,
          send: (_) async {
            monitor.update(AccessNetwork.mobile);
            monitor.update(AccessNetwork.wifi);
            return _ok;
          },
        ),
        isNull,
      );
      expect(await picker.history.lookup(_link), 'tcp-compact');
      monitor.update(AccessNetwork.offline);
      expect(await search(), isNull);
      expect(sent, hasLength(1));
      monitor.update(AccessNetwork.mobile);
      expect(await MaskHistory().lookup(_link), 'tcp-multi');
      expect(
        await File('${directory.path}/mask-picks.json').readAsString(),
        isNot(contains('mobile')),
      );
    },
  );

  test(
    'a previous app pick is adopted only by the first known network',
    () async {
      await picker.history.remember(_awg, 'quic');
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      expect(await picker.history.lookup(_awg), 'quic');
      NetworkMonitor.instance.update(AccessNetwork.mobile);
      expect(await MaskHistory().lookup(_awg), isNull);
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      expect(await MaskHistory().lookup(_awg), 'quic');
    },
  );

  test(
    'a successful plan survives restart and stays local to the exact configuration',
    () async {
      final steps = <MaskAttempt>[];
      expect(await search(steps: steps), _ok);
      expect(steps.map((s) => s.profile!.id), [
        MaskSelection.defaultUdp,
        MaskSelection.legacyUdp,
      ]);
      expect(steps.last.number, 2);
      expect(steps.last.total, MaskPicker.connectLimit);
      expect(sent.last, 'caelo-mask/1 ${MaskSelection.legacyUdp} off\n$_awg');
      final json = await File(
        '${directory.path}/mask-picks.json',
      ).readAsString();
      expect(json, isNot(contains(_awg)));
      expect(
        (jsonDecode(json) as Map).keys.single,
        matches(RegExp(r'^[a-f0-9]{64}$')),
      );
      final fresh = MaskPicker(validate: _validate);
      expect(await fresh.forConnection(_awg, _auto), sent.last);
      expect(
        await fresh.forConnection('$_awg-new-key', _auto),
        sent.first.replaceAll(_awg, '$_awg-new-key'),
      );
      expect(
        await fresh.forConnection(_awg, _auto.withAutomatic(false)),
        _auto.apply(_awg),
      );
      expect(await fresh.forConnection(_awg, _auto.toggle(false)), _awg);

      picker = fresh;
      final previous = sent.last;
      sent.clear();
      expect(await search(), _ok);
      expect(sent.first, previous);
      expect(sent.last, isNot(previous));
      expect(await picker.forConnection(_awg, _auto), sent.last);
    },
  );

  test(
    'only compatible profiles are sent, with distinct budgets, never downgrading on failure',
    () async {
      for (final (scope, count) in [
        (MaskSearch.single, 1),
        (MaskSearch.connect, 4),
        (MaskSearch.full, 57),
      ]) {
        sent.clear();
        expect(await search(mode: scope, success: 99), isNull);
        expect(sent.toSet(), hasLength(count));
        expect(sent, hasLength(count));
        expect(
          sent.every(
            (text) =>
                text.startsWith('caelo-mask/1 ') &&
                text.endsWith(' off\n$_awg'),
          ),
          isTrue,
        );
      }
      sent.clear();
      expect(await search(raw: '$_awg-no-noise', success: 1), _ok);
      expect(sent.single, isNot(contains('jumbo')));
      sent.clear();
      expect(await search(raw: '$_link-h3'), isNull);
      expect(sent, isEmpty);
      expect(
        await search(raw: _link, success: 99, mode: MaskSearch.full),
        isNull,
      );
      expect(sent, hasLength(16));
      expect(sent.every((v) => v.startsWith('caelo-mask/1 off tcp-')), isTrue);
      sent.clear();
      expect(
        await search(
          raw: _link,
          choice: _auto.choose(MaskTransport.tcp, MaskSelection.off),
          success: 1,
        ),
        _ok,
      );
      expect(sent.single, _link);
      expect(await picker.history.lookup(_link), isNull);
      await expectLater(
        search(raw: 'caelo-mask/1 off off\n$_awg'),
        throwsFormatException,
      );
    },
  );

  test('non-2xx, malformed and stale responses cannot win', () async {
    final replies = [null, '403 Forbidden', '2000 bad', '204 No Content'];
    await picker.probe(
      _awg,
      _auto,
      search: MaskSearch.connect,
      cancelled: () => false,
      send: (text) async {
        sent.add(text);
        return {'status': replies[sent.length - 1], 'latency_ms': 1};
      },
    );
    expect(sent, hasLength(4));
    expect(await picker.forConnection(_awg, _auto), sent.last);
    final old = sent.last;
    var stop = false;
    final result = await picker.probe(
      _awg,
      _auto,
      search: MaskSearch.full,
      cancelled: () => stop,
      send: (text) async {
        sent.add(text);
        if (text == old) throw CoreFailure('timeout');
        stop = true;
        return _ok;
      },
    );
    expect(result, isNull);
    expect(sent, hasLength(6));
    expect(await picker.forConnection(_awg, _auto), old);
    expect(await search(success: 99), isNull);
    expect(await picker.history.lookup(_awg), isNull);
  });

  test(
    'forgetting an account discards even a successful reply in flight',
    () async {
      final first = Completer<void>();
      final response = Completer<Map<String, dynamic>>();
      final job = picker.probe(
        _awg,
        _auto,
        search: MaskSearch.full,
        cancelled: () => false,
        send: (text) {
          first.complete();
          return response.future;
        },
      );
      await first.future;
      await picker.history.clear();
      response.complete(_ok);
      expect(await job, isNull);
      expect(await picker.history.lookup(_awg), isNull);
      expect(await File('${directory.path}/mask-picks.json').exists(), isFalse);
    },
  );

  test(
    'a read-only cache cannot change the choice handed to the tunnel',
    () async {
      picker = MaskPicker(
        validate: _validate,
        history: MaskHistory(
          file: (_) async => throw const FileSystemException('no storage'),
        ),
      );
      expect(await search(), _ok);
      expect(await picker.forConnection(_awg, _auto), sent.last);
    },
  );

  test(
    'cache writes for different endpoints are serialised and cleared on logout',
    () async {
      await Future.wait([
        picker.history.remember(_awg, 'dtls'),
        picker.history.remember(_link, 'tcp-multi'),
      ]);
      final restored = MaskHistory();
      expect(await restored.lookup(_awg), 'dtls');
      expect(await restored.lookup(_link), 'tcp-multi');
      await ConfigStore.clearAll();
      expect(await File('${directory.path}/mask-picks.json').exists(), isFalse);
      expect(await MaskPicker.local.history.lookup(_awg), isNull);
    },
  );

  test(
    'controller searches a pinned server, then dials the exact winning plan',
    () async {
      await SettingsStore.setMasking(_auto);
      const subscription = Subscription(
        id: 'demo',
        url: 'https://example.invalid/',
        nodes: [
          SubscriptionNode(id: 'test', tag: 'One', endpoint: _awg, position: 0),
        ],
      );
      final catalog = SubscriptionServerCatalog(
        maskPicker: picker,
        loadSubscriptions: () async => [subscription],
        loadConfigurations: () async => [],
        probeConfiguration: (text) async {
          sent.add(text);
          if (!text.contains('udplen-jumbo-only-delay')) {
            throw CoreFailure('timeout');
          }
          return _ok;
        },
      );
      final controller = ServerSelectionController(
        catalog,
        backgroundMeasurement: false,
        checkSubscriptions: () async => false,
        refreshSubscriptions: () => throw StateError('unexpected refresh'),
        grantServer: (_, _) => throw StateError('unexpected provisioning'),
      );
      addTearDown(controller.dispose);
      final node = (await catalog.load()).single;
      controller.servers = [node];
      controller.selected = node;
      expect(await catalog.measureLatency(node), isNull);
      expect(sent, hasLength(1));
      final ready = await controller.prepareConnection({}, () => false);
      expect(ready.id, node.id);
      expect(ready.latencyMs, 21);
      expect(controller.activeMask?.profile?.id, MaskSelection.legacyUdp);
      expect(controller.active?.id, node.id);
      expect(sent, hasLength(3));
      expect(await ConfigStore.read(), _awg);
      expect(
        await picker.forConnection(
          (await ConfigStore.read())!,
          await SettingsStore.masking(),
        ),
        sent.last,
      );
      final steps = <MaskAttempt>[];
      expect(await controller.testConnection(node, onAttempt: steps.add), 21);
      expect(steps.single.profile?.id, MaskSelection.legacyUdp);
      expect(steps.single.total, 57);
      expect(sent, hasLength(4));
      final next = await controller.prepareConnection({}, () => false);
      expect(next.id, node.id);
      expect(controller.activeMask?.profile?.id, MaskSelection.legacyUdp);
      expect(sent, hasLength(4), reason: 'just verified this endpoint');
      await controller.prepareConnection({}, () => false);
      expect(sent, hasLength(5), reason: 'a test is reusable only once');
    },
  );

  test(
    'recent verification requires the exact network, config and profile',
    () async {
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      await SettingsStore.setMasking(_auto.withStability(true));
      final config = await ConfigStore.create('local', _link);
      final catalog = SubscriptionServerCatalog(
        maskPicker: picker,
        loadSubscriptions: () async => [],
        loadConfigurations: () async => [config],
        protocolOfConfiguration: (_) async => 'VLESS · XHTTP',
        verifyConfiguration: (text, cancelled, progress) async {
          sent.add(text);
          progress(4);
          return {..._ok, 'stability_checks': 4};
        },
      );
      final controller = ServerSelectionController(
        catalog,
        backgroundMeasurement: false,
        checkSubscriptions: () async => false,
      );
      addTearDown(controller.dispose);
      final node = (await catalog.load()).single;
      controller.servers = [node];
      controller.selected = node;
      final exact = (await MaskProfile.load()).firstWhere(
        (p) => p.id == 'tcp-sni-boundaries',
      );
      Future<void> testProfile() async {
        sent.clear();
        expect(await controller.testConnection(node, exact: exact), 21);
        expect(sent, hasLength(1));
      }

      await testProfile();
      final prepared = await controller.prepareConnection({}, () => false);
      expect(prepared.latencyMs, 21);
      expect(sent, hasLength(1));
      expect(controller.activeMask?.profile?.id, exact.id);
      expect(controller.activeMask?.checks, 4);

      await testProfile();
      NetworkMonitor.instance.update(AccessNetwork.mobile);
      NetworkMonitor.instance.update(AccessNetwork.wifi);
      await controller.prepareConnection({}, () => false);
      expect(sent, hasLength(2));

      await testProfile();
      await picker.history.remember(_link, 'tcp-split');
      await controller.prepareConnection({}, () => false);
      expect(sent, hasLength(2));
      expect(controller.activeMask?.profile?.id, 'tcp-split');

      await testProfile();
      await SettingsStore.setMasking(_auto);
      await SettingsStore.setMasking(_auto.withStability(true));
      await controller.prepareConnection({}, () => false);
      expect(sent, hasLength(2));

      await testProfile();
      await ConfigStore.update(config.id, 'local', '${_link}2');
      await controller.prepareConnection({}, () => false);
      expect(sent, hasLength(2));
      expect(sent.last, endsWith('${_link}2'));
    },
  );

  test(
    'a cancelled full search releases its peer before the next check',
    () async {
      await SettingsStore.setMasking(_auto);
      final config = await ConfigStore.create('local', _awg);
      final pending = Completer<Map<String, dynamic>>();
      final started = Completer<void>();
      final catalog = SubscriptionServerCatalog(
        maskPicker: picker,
        loadSubscriptions: () async => [],
        loadConfigurations: () async => [config],
        protocolOfConfiguration: (_) async => 'AWG',
        probeConfiguration: (text) async {
          sent.add(text);
          if (sent.length > 1) return _ok;
          started.complete();
          return pending.future;
        },
      );
      final controller = ServerSelectionController(
        catalog,
        backgroundMeasurement: false,
      );
      addTearDown(controller.dispose);
      final node = (await catalog.load()).single;
      controller.servers = [node];
      var cancel = false;
      final running = controller.testConnection(node, cancelled: () => cancel);
      await started.future;
      cancel = true;
      final next = controller.testConnection(node);
      expect(sent, hasLength(1));
      pending.complete(_ok);
      expect(await running, isNull);
      expect(controller.servers.single.unreachable, isFalse);
      expect(await next, 21);
      expect(sent, hasLength(2));
    },
  );
}
