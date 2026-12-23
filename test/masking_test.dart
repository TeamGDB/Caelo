import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:caelo/core/app_storage.dart';
import 'package:caelo/core/access_network.dart';
import 'package:caelo/core/config_store.dart';
import 'package:caelo/core/mask_picker.dart';
import 'package:caelo/core/masking.dart';
import 'package:caelo/core/server_catalog.dart';
import 'package:caelo/core/settings_store.dart';
import 'package:caelo/l10n/generated/app_localizations.dart';
import 'package:caelo/theme/app_theme.dart';
import 'package:caelo/theme/palette.dart';
import 'package:caelo/ui/masking_screen.dart';
import 'package:caelo/ui/widgets/caelo_surface.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_server_catalog.dart';

class _Catalog extends FakeServerCatalog implements MaskingCatalog {
  final measurements = <Completer<int?>>[];
  bool hold = false;
  int? checks;
  MaskProfile? profile;
  final exactTests = <String>[];
  final saved = <String, MaskProfile>{};
  @override
  Future<ServerProfiles> profilesFor(ServerOption server) async {
    final list = await MaskProfile.load();
    return ServerProfiles(
      list.where((p) => p.transport == MaskTransport.udp).toList(),
      saved: saved[server.id],
    );
  }

  @override
  Future<int?> measureLatency(
    ServerOption server, {
    MaskSearch search = MaskSearch.single,
    MaskProfile? exact,
    bool Function()? cancelled,
    void Function(MaskAttempt)? onAttempt,
  }) {
    if (exact != null) exactTests.add(exact.id);
    final used = exact ?? profile;
    if (used != null && (search == MaskSearch.full || exact != null)) {
      onAttempt?.call((
        profile: used,
        number: exact == null ? 2 : 1,
        total: exact == null ? 36 : 1,
        checks: checks,
      ));
    }
    final attempt = Completer<int?>();
    measurements.add(attempt);
    if (!hold) attempt.complete(37);
    return attempt.future.then((value) {
      if (value != null && used != null && !(cancelled?.call() ?? false)) {
        saved[server.id] = used;
      }
      return value;
    });
  }
}

class _MemorySettings extends Fake implements File {
  String? content;
  @override
  Future<bool> exists() async => content != null;
  @override
  Future<File> writeAsString(
    String data, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    content = data;
    return this;
  }

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async => content!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const marker = 'caelo-mask/1 udplen-jumbo-late tcp-split\n';
  const conf = '[Interface]\nJc = 4\n[Peer]\n';
  const endpoint = '{"type":"amneziawg","jc":4}';
  late Directory directory;
  late _Catalog catalog;
  late ServerSelectionController servers;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('caelo-profiles-');
    AppStorage.testDirectory = directory;
    SettingsStore.forgetCache();
    catalog = _Catalog();
    servers = ServerSelectionController(
      catalog,
      backgroundMeasurement: false,
      readSelected: () async => null,
      writeSelected: (_) async {},
    );
    servers.servers = FakeServerCatalog.servers;
    servers.selected = servers.servers.first;
  });
  tearDown(() async {
    servers.dispose();
    NetworkMonitor.instance.update(AccessNetwork.unknown);
    SettingsStore.file = AppStorage.file;
    AppStorage.testDirectory = null;
    SettingsStore.forgetCache();
    await directory.delete(recursive: true);
  });

  test(
    'only automatic servers with automatic masks can retry a different profile',
    () async {
      final server = servers.servers.first;
      final profiles = (await MaskProfile.load())
          .where((p) => p.transport == MaskTransport.udp)
          .toList();
      servers.active = server;
      servers.activeMask = (
        profile: profiles.first,
        number: 1,
        total: 1,
        checks: 1,
      );
      await SettingsStore.setMasking(
        const MaskSelection(enabled: true, automatic: true),
      );
      expect(await servers.prepareAlternative(server.id, () => false), isNull);
      servers.selected = null;
      await SettingsStore.setMasking(const MaskSelection(enabled: true));
      expect(await servers.prepareAlternative(server.id, () => false), isNull);
      expect(catalog.exactTests, isEmpty);
      await SettingsStore.setMasking(
        const MaskSelection(enabled: true, automatic: true),
      );
      final pick = await servers.prepareAlternative(server.id, () => false);
      expect(pick?.id, server.id);
      expect(pick?.retryable, isTrue);
      expect(catalog.exactTests, [profiles[1].id]);
      expect(servers.activeMask?.profile?.id, profiles[1].id);
    },
  );

  test(
    'only runtime copies change across imported and subscription nodes',
    () async {
      await ConfigStore.create('local', conf);
      expect(await ConfigStore.readForConnection(), conf);
      await SettingsStore.setMasking(const MaskSelection(enabled: true));
      SettingsStore.forgetCache();
      expect((await SettingsStore.masking()).enabled, isTrue);
      expect(await ConfigStore.readForConnection(), '$marker$conf');
      expect(await ConfigStore.read(), conf);
      await ConfigStore.activateSubscriptionNode(endpoint);
      expect(await ConfigStore.forConnection(endpoint), '$marker$endpoint');
      expect(await ConfigStore.readForConnection(), '$marker$endpoint');
      expect(await ConfigStore.read(), endpoint);
      const link = 'vless://example.invalid';
      expect(await ConfigStore.forConnection(link), '$marker$link');
      await SettingsStore.setMasking(const MaskSelection());
      expect(await ConfigStore.readForConnection(), endpoint);
      expect(await ConfigStore.forConnection(link), link);
      for (final prefix in ['caelo-awg-start/1\n', marker, 'caelo-mask/2 ']) {
        await expectLater(
          ConfigStore.forConnection('$prefix$conf'),
          throwsFormatException,
        );
      }
    },
  );

  test('legacy setting keeps the original startup and TCP off', () async {
    await File(
      '${directory.path}/settings.json',
    ).writeAsString('{"awgStartup":true,"other":17}');
    final pref = await SettingsStore.masking();
    expect(pref.enabled, isTrue);
    expect(pref.udp, MaskSelection.legacyUdp);
    expect(pref.tcp, MaskSelection.off);
    await SettingsStore.setMasking(
      pref.choose(MaskTransport.tcp, 'tcp-compact'),
    );
    SettingsStore.forgetCache();
    expect((await SettingsStore.masking()).tcp, 'tcp-compact');
    final json =
        jsonDecode(await File('${directory.path}/settings.json').readAsString())
            as Map;
    expect(json['other'], 17);
    expect(json.containsKey('awgStartup'), isFalse);
  });

  test(
    'an old measurement never becomes the outcome for a new profile',
    () async {
      catalog.hold = true;
      final old = servers.testConnection(servers.selected!);
      expect(catalog.measurements, hasLength(1));
      await SettingsStore.setMasking(const MaskSelection(enabled: true));
      servers.maskingChanged();
      expect(servers.selected!.latencyMs, isNull);
      final fresh = servers.testConnection(servers.selected!);
      expect(catalog.measurements, hasLength(1));
      catalog.measurements.first.complete(80);
      expect(await old, isNull);
      await Future<void>.delayed(Duration.zero);
      expect(catalog.measurements, hasLength(2));
      catalog.measurements.last.complete(22);
      expect(await fresh, 22);
      expect(servers.selected!.latencyMs, 22);
      servers.tunnelActive = true;
      expect(await servers.testConnection(servers.selected!), isNull);
      expect(catalog.measurements, hasLength(2));
    },
  );

  Future<void> pumpPage(
    WidgetTester tester, {
    String language = 'ru',
    bool open = true,
  }) async {
    final settings = _MemorySettings();
    SettingsStore.file = (_) async => settings;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await MaskProfile.load();
    });
    await tester.pumpWidget(
      CaeloColors(
        palette: CaeloPalette.dark,
        child: ServerSelectionScope(
          controller: servers,
          child: CupertinoApp(
            locale: Locale(language),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: CaeloTheme.data(CaeloPalette.dark),
            home: open
                ? const MaskingScreen()
                : const Center(child: MaskingButton()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('manual test, search, save and independent transport selection', (
    tester,
  ) async {
    await pumpPage(tester);
    final toggle = find.byKey(const ValueKey('maskSwitch'));
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('Сигнатуры после паузы'), findsOneWidget);
    expect(find.text('Две части'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-udp')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CupertinoSearchTextField), 'dtls-ttl');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mask-dtls-ttl')));
    await tester.pumpAndSettle();
    expect(SettingsStore.currentMasking.udp, 'dtls-ttl');
    await tester.tap(find.byKey(const ValueKey('pick-tcp')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mask-tcp-multi')));
    await tester.pumpAndSettle();
    expect(SettingsStore.currentMasking.tcp, 'tcp-multi');
    final probe = find.byKey(const ValueKey('maskProbe'));
    await tester.ensureVisible(probe);
    await tester.pumpAndSettle();
    await tester.tap(probe);
    await tester.pumpAndSettle();
    expect(find.textContaining('37 мс'), findsOneWidget);
    expect(catalog.measurements, hasLength(1));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'auto picker shows progress, cancellation and the working profile',
    (tester) async {
      await pumpPage(tester);
      await tester.tap(find.byKey(const ValueKey('maskSwitch')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('maskAutomatic'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(SettingsStore.currentMasking.autoEnabled, isTrue);
      catalog.profile = (await MaskProfile.load()).firstWhere(
        (p) => p.id == 'quic',
      );
      catalog.hold = true;
      final probe = find.byKey(const ValueKey('maskProbe'));
      await tester.scrollUntilVisible(probe, 260);
      await tester.pumpAndSettle();
      await tester.tap(probe);
      await tester.pump();
      expect(find.text('2 из 36 · QUIC'), findsOneWidget);
      final stop = find.byKey(const ValueKey('maskStop'));
      await tester.ensureVisible(stop);
      await tester.pump();
      await tester.tap(stop);
      await tester.pump();
      expect(find.text('Завершаем попытку…'), findsOneWidget);
      catalog.measurements.single.complete(42);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('maskResult')), findsNothing);
      expect(servers.selected!.unreachable, isFalse);
      catalog.hold = false;
      await tester.ensureVisible(probe);
      await tester.pumpAndSettle();
      await tester.tap(probe);
      await tester.pumpAndSettle();
      expect(find.textContaining('37 мс'), findsOneWidget);
      expect(
        find.textContaining('сохранён для этого сервера · QUIC'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(toggle, -260);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(SettingsStore.currentMasking.autoEnabled, isFalse);
      expect(SettingsStore.currentMasking.enabled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'extended verification is opt-in and reports progress per profile',
    (tester) async {
      await pumpPage(tester);
      final check = find.byKey(const ValueKey('maskStability'));
      expect(check, findsNothing);
      for (final name in ['maskSwitch', 'maskAutomatic']) {
        await tester.tap(find.byKey(ValueKey(name)));
        await tester.pumpAndSettle();
      }
      expect(tester.widget<CupertinoSwitch>(check).value, isFalse);
      await tester.ensureVisible(check);
      await tester.pumpAndSettle();
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(SettingsStore.currentMasking.stabilityEnabled, isTrue);
      catalog.profile = (await MaskProfile.load()).first;
      catalog.hold = true;
      catalog.checks = 2;
      final probe = find.byKey(const ValueKey('maskProbe'));
      await tester.scrollUntilVisible(probe, 240);
      await tester.pumpAndSettle();
      await tester.tap(probe);
      await tester.pump();
      expect(find.textContaining('2 из 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('maskResult')), findsNothing);
      catalog.measurements.single.complete(53);
      await tester.pumpAndSettle();
      expect(find.textContaining('4 из 4 · 53 мс'), findsOneWidget);
      expect(find.textContaining('Пробные запросы'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shortcut has a 48px circle with just a mask or the auto wand', (
    tester,
  ) async {
    await pumpPage(tester, open: false);
    final button = find.byKey(const ValueKey('openMasking'));
    expect(tester.getSize(button), const Size.square(48));
    expect(tester.widget<CaeloIconButton>(button).semanticLabel, 'Маскировка');
    expect(
      find.descendant(of: button, matching: find.byType(Text)),
      findsNothing,
    );
    expect(
      tester.widget<MaskGlyph>(find.byType(MaskGlyph)).color,
      CaeloPalette.dark.muted,
    );
    await SettingsStore.setMasking(const MaskSelection(enabled: true));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaskGlyph>(find.byType(MaskGlyph)).color,
      CaeloPalette.dark.primary,
    );
    await SettingsStore.setMasking(
      const MaskSelection(enabled: true, automatic: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MaskGlyph), findsNothing);
    expect(
      tester.widget<Icon>(find.byIcon(CupertinoIcons.wand_stars)).color,
      CaeloPalette.dark.primary,
    );
    expect(tester.getSize(button), const Size.square(48));
    expect(
      find.descendant(of: button, matching: find.byType(Text)),
      findsNothing,
    );
    await SettingsStore.setMasking(SettingsStore.currentMasking.toggle(false));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaskGlyph>(find.byType(MaskGlyph)).color,
      CaeloPalette.dark.muted,
    );
  });

  testWidgets(
    'a saved profile is selected and can be changed and checked on its server',
    (tester) async {
      await pumpPage(tester);
      expect(find.text('Выключено'), findsOneWidget);
      expect(find.text('Экспериментальный режим'), findsNothing);
      final saved = (await MaskProfile.load()).firstWhere(
        (p) => p.id == 'quic',
      );
      catalog.saved[servers.selected!.id] = saved;
      for (final name in ['maskSwitch', 'maskAutomatic']) {
        await tester.tap(find.byKey(ValueKey(name)));
        await tester.pumpAndSettle();
      }
      expect(find.text('Включено'), findsOneWidget);
      final row = find.byKey(const ValueKey('maskServerProfile'));
      await tester.scrollUntilVisible(row, 190);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('QUIC')),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      final quic = find.byKey(const ValueKey('mask-quic'));
      expect(
        find.descendant(
          of: quic,
          matching: find.byIcon(CupertinoIcons.checkmark_circle_fill),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mask-off')), findsNothing);
      await tester.enterText(find.byType(CupertinoSearchTextField), 'dtls-ttl');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mask-dtls-ttl')));
      await tester.pumpAndSettle();
      expect(catalog.measurements, isEmpty);
      final verify = find.byKey(const ValueKey('maskVerify'));
      await tester.ensureVisible(verify);
      await tester.pumpAndSettle();
      catalog.hold = true;
      await tester.tap(verify);
      await tester.pump();
      expect(catalog.exactTests, ['dtls-ttl']);
      catalog.measurements.single.complete(null);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Сохранённые настройки не изменились'),
        findsOneWidget,
      );
      expect(catalog.saved[servers.selected!.id], saved);
      expect(servers.selected!.unreachable, isFalse);
      await tester.ensureVisible(verify);
      await tester.pumpAndSettle();
      catalog.hold = false;
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(catalog.saved[servers.selected!.id]?.id, 'dtls-ttl');
      expect(catalog.exactTests, ['dtls-ttl', 'dtls-ttl']);
      expect(SettingsStore.currentMasking.autoEnabled, isTrue);
      expect(SettingsStore.currentMasking.udp, MaskSelection.defaultUdp);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('home shortcut and active tunnel test guard', (tester) async {
    servers.tunnelActive = true;
    await pumpPage(tester, language: 'en', open: false);
    await tester.tap(find.byKey(const ValueKey('openMasking')));
    await tester.pumpAndSettle();
    expect(find.text('Masking'), findsOneWidget);
    expect(find.textContaining('Disconnect the VPN'), findsOneWidget);
    expect(find.byKey(const ValueKey('maskProbe')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
}
