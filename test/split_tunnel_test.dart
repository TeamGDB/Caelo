import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caelo/core/app_storage.dart';
import 'package:caelo/core/ffi/core_library.dart';
import 'package:caelo/core/split_tunnel.dart';
import 'package:caelo/l10n/generated/app_localizations.dart';
import 'package:caelo/theme/app_theme.dart';
import 'package:caelo/theme/palette.dart';
import 'package:caelo/ui/split_tunnel_screen.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Importer extends SplitImporter {
  _Importer(this.download);
  final Future<SplitSource> Function(Uri url) download;
  @override
  Future<SplitSource> fetch(Uri source) => download(source);
}

SplitSource _sample({
  bool old = false,
  bool local = false,
  String prefix = '192.0.2.0/24',
}) => SplitSource(
  name: local ? 'service.txt' : 'example.org',
  prefixes: [prefix],
  updated: DateTime.now().subtract(Duration(days: old ? 2 : 0)),
  url: local ? null : Uri.parse('https://example.org/list?key=fixture'),
);

class _FileImporter extends SplitImporter {
  @override
  Future<SplitSource> read(
    String name,
    Stream<List<int>> stream, {
    Uri? url,
  }) async {
    final text = await utf8.decoder.bind(stream).join();
    if (text == 'invalid') throw SplitError.invalid;
    return SplitSource(name: name, prefixes: [text], updated: DateTime.now());
  }
}

class _MemoryStore extends SplitStore {
  _MemoryStore(SplitImporter importer) : super(importer: importer);
  SplitSettings state = const SplitSettings();
  @override
  SplitSettings get value => state;
  @override
  Future<SplitSettings> load() async => state;
  @override
  Future<void> edit(
    SplitSettings Function(SplitSettings current) change, {
    bool reset = false,
  }) async {
    state = change(state);
    notifyListeners();
  }
}

class _BrokenStore extends SplitStore {
  SplitSettings? recovered;
  @override
  SplitSettings? get value => recovered;
  @override
  Future<SplitSettings> load() async => throw SplitError.storage;
  @override
  Future<void> edit(
    SplitSettings Function(SplitSettings current) change, {
    bool reset = false,
  }) async {
    if (!reset) throw SplitError.storage;
    recovered = change(const SplitSettings());
    notifyListeners();
  }
}

Future<void> showSplit(
  WidgetTester tester,
  SplitStore store, {
  Future<XFile?> Function()? picker,
}) async {
  const palette = CaeloPalette.light;
  await tester.pumpWidget(
    CaeloColors(
      palette: palette,
      child: CupertinoApp(
        locale: const Locale('ru'),
        theme: CaeloTheme.data(palette),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: SplitTunnelScreen(store: store, pickFile: picker),
      ),
    ),
  );
}

void main() {
  test('address lookup checks the full prefix, including partial bytes', () {
    final source = SplitSource(
      name: 'local',
      updated: DateTime.now(),
      prefixes: const [
        '192.0.2.128/25',
        '198.51.100.1/32',
        '2001:db8:8000::/33',
        '2001:db9::1/128',
      ],
    );
    expect(source.prefixFor('192.0.2.127'), isNull);
    expect(source.prefixFor(' 192.0.2.128 '), '192.0.2.128/25');
    expect(source.prefixFor('192.0.2.255'), '192.0.2.128/25');
    expect(source.prefixFor('198.51.100.1'), '198.51.100.1/32');
    expect(source.prefixFor('198.51.100.2'), isNull);
    expect(source.prefixFor('2001:db8:7fff::'), isNull);
    expect(source.prefixFor('2001:DB8:8000::1'), '2001:db8:8000::/33');
    expect(source.prefixFor('2001:db9:0::1'), '2001:db9::1/128');
    expect(() => source.prefixFor('example.org'), throwsA(SplitError.invalid));
  });

  group('local policies', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('caelo-routes-test-');
      AppStorage.testDirectory = dir;
    });
    tearDown(() async {
      AppStorage.testDirectory = null;
      await dir.delete(recursive: true);
    });

    test(
      'opt in, combine selected lists, persist the direction, disable the last source',
      () async {
        final store = SplitStore();
        expect(await store.connectionPolicy(), isNull);
        final local = _sample(local: true);
        final remote = _sample();
        await store.add(local);
        await store.add(remote);
        expect(await store.connectionPolicy(), isNull);
        await Future.wait([
          store.edit((s) => s.copy(enabled: true)),
          store.edit((s) => s.copy(mode: SplitMode.only)),
        ]);
        expect(await SplitStore().connectionPolicy(), {
          'mode': 'only',
          'prefixes': ['192.0.2.0/24'],
        });
        await store.replace(remote, remote.copy(enabled: false));
        expect(store.value!.enabled, isTrue);
        await store.replace(local, null);
        expect(await SplitStore().connectionPolicy(), isNull);
        expect(dir.listSync(), hasLength(1));
      },
    );

    test('corrupt settings cannot start a different route policy', () async {
      final file = await AppStorage.file('split-tunnel.json');
      await file.writeAsString('{"enabled":true,');
      final store = SplitStore();
      await expectLater(store.connectionPolicy(), throwsA(SplitError.storage));
      await store.refreshDue();
      expect(await file.readAsString(), '{"enabled":true,');
      await store.edit((_) => const SplitSettings(), reset: true);
      expect(await store.connectionPolicy(), isNull);
    });

    test(
      'refresh never replaces a good list on download failure and backs off',
      () async {
        var attempts = 0;
        final store = SplitStore(
          importer: _Importer((_) async {
            attempts++;
            throw SplitError.download;
          }),
        );
        await store.add(_sample(old: true));
        await store.refreshDue();
        expect(attempts, 0);
        await store.edit((s) => s.copy(enabled: true, automatic: false));
        await store.refreshDue();
        expect(attempts, 0);
        await store.edit((s) => s.copy(automatic: true));
        await store.refreshDue();
        await store.refreshDue();
        expect(attempts, 1);
        final source = (await SplitStore().load()).sources.single;
        expect(source.failedAt, isNotNull);
        expect(source.prefixes, ['192.0.2.0/24']);
      },
    );

    test(
      'refresh skips local, disabled and fresh lists and persists a new snapshot',
      () async {
        var attempts = 0;
        final store = SplitStore(
          importer: _Importer((_) async {
            attempts++;
            return _sample(prefix: '2001:db8::/32');
          }),
        );
        await store.add(_sample(old: true, local: true));
        await store.add(_sample(old: true).copy(enabled: false));
        await store.edit((s) => s.copy(enabled: true));
        await store.refreshDue();
        expect(attempts, 0);
        await store.add(_sample(old: true));
        await store.refreshDue();
        await store.refreshDue();
        expect(attempts, 1);
        expect(await SplitStore().connectionPolicy(), {
          'mode': 'direct',
          'prefixes': ['192.0.2.0/24', '2001:db8::/32'],
        });
      },
    );

    test('disabling automatic updates discards a pending download', () async {
      final started = Completer<void>();
      final result = Completer<SplitSource>();
      final store = SplitStore(
        importer: _Importer((_) {
          started.complete();
          return result.future;
        }),
      );
      final source = _sample(old: true);
      await store.add(source);
      await store.edit((s) => s.copy(enabled: true));
      final refresh = store.refreshDue();
      await started.future;
      await store.edit((s) => s.copy(automatic: false));
      result.complete(_sample(prefix: '2001:db8::/32'));
      await refresh;
      final saved = await SplitStore().load();
      expect(saved.automatic, isFalse);
      expect(saved.sources.single.prefixes, source.prefixes);
    });

    test('in-flight refresh cannot resurrect a removed source', () async {
      final started = Completer<void>();
      final result = Completer<SplitSource>();
      final store = SplitStore(
        importer: _Importer((_) {
          started.complete();
          return result.future;
        }),
      );
      final source = _sample(old: true);
      await store.add(source);
      await store.edit((s) => s.copy(enabled: true));
      final refresh = store.refreshDue();
      await started.future;
      await store.replace(source, null);
      result.complete(_sample());
      await refresh;
      expect((await SplitStore().load()).sources, isEmpty);
    });

    test('deleting the last link leaves no URL or history on disk', () async {
      final requests = <Uri>[];
      final store = SplitStore(
        importer: _Importer((url) async {
          requests.add(url);
          return _sample();
        }),
      );
      final source = _sample(old: true);
      await store.add(source);
      await store.edit((s) => s.copy(enabled: true));
      final reopened = SplitStore(importer: store.importer);
      final saved = (await reopened.load()).sources.single;
      expect(saved.url, source.url);
      await reopened.replace(saved, null);
      final file = await AppStorage.file('split-tunnel.json');
      expect(await file.readAsString(), isNot(contains(source.url!.host)));
      expect(dir.listSync(), hasLength(1));
      final empty = SplitStore(importer: store.importer);
      await empty.refreshDue();
      expect(empty.value!.sources, isEmpty);
      expect(empty.value!.enabled, isFalse);
      expect(requests, isEmpty);
    });
  });

  test('list links keep their path, filters and signed query parameters', () {
    for (final link in [
      'https://example.org/ru',
      'https://example.org/?format=json',
      'https://example.org/ru/?site=test&key=abc%2F123&site=more',
    ]) {
      expect(splitListUri('  $link  ').toString(), link);
    }
    for (final invalid in [
      'http://example.org',
      'https://user@example.org',
      'https://example.org/list#fragment',
      'file:///test',
      'hello',
    ]) {
      expect(() => splitListUri(invalid), throwsA(SplitError.url));
    }
  });

  test('file importer always removes its raw spool file', () async {
    late File spool;
    final importer = SplitImporter(
      parse: (path) async {
        spool = File(path);
        expect(await spool.readAsString(), 'invalid input');
        throw CoreFailure('invalid_split_list');
      },
    );
    await expectLater(
      importer.read('sample.txt', Stream.value(utf8.encode('invalid input'))),
      throwsA(SplitError.invalid),
    );
    expect(await spool.exists(), isFalse);
  });

  testWidgets('declining recovery keeps the reset action available', (
    tester,
  ) async {
    final store = _BrokenStore();
    await showSplit(tester, store);
    await tester.pumpAndSettle();
    final reset = find.text('Сбросить правила');
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(store.value, isNull);
    expect(reset, findsOneWidget);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(CupertinoAlertDialog), matching: reset),
    );
    await tester.pumpAndSettle();
    expect(store.value?.enabled, isFalse);
    expect(find.textContaining('Не удалось прочитать'), findsNothing);
    expect(find.text('Использовать правила'), findsOneWidget);
  });

  testWidgets(
    'a link is fetched on request and saved only after confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = <Uri>[];
      final store = _MemoryStore(
        _Importer((url) async {
          requests.add(url);
          return _sample();
        }),
      );
      await showSplit(tester, store);
      await tester.pumpAndSettle();
      final field = find.byType(CupertinoTextField);
      Future<void> enter(String link) async {
        await tester.tap(find.text('Добавить по ссылке'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoActivityIndicator), findsNothing);
        expect(find.textContaining('прямую HTTPS-ссылку'), findsOneWidget);
        final input = tester.widget<CupertinoTextField>(field);
        expect(input.enableIMEPersonalizedLearning, isFalse);
        expect(input.autofillHints, isNull);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        await tester.enterText(field, link);
      }

      final link = _sample().url!;
      await enter(link.toString());
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(store.value.sources, isEmpty);
      await enter('http://example.org/list');
      await tester.tap(find.text('Предпросмотр'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Введите HTTPS-ссылку'), findsOneWidget);
      expect(requests, isEmpty);
      await enter('  $link  ');
      expect(requests, isEmpty);
      await tester.tap(find.text('Предпросмотр'));
      await tester.pumpAndSettle();
      expect(requests, [link]);
      expect(find.text(link.host), findsOneWidget);
      expect(find.textContaining('key=fixture'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(store.value.sources, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a list is previewed before activation, with a reversible direction',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryStore(
        _Importer(
          (url) async => SplitSource(
            name: url.host,
            url: url,
            updated: DateTime.now(),
            prefixes: const ['192.0.2.0/24', '2001:db8::/32'],
          ),
        ),
      );
      await showSplit(tester, store);
      await tester.pumpAndSettle();
      expect(store.value.enabled, isFalse);
      expect(find.byIcon(CupertinoIcons.cloud_download), findsNothing);
      expect(store.value.sources, isEmpty);
      await tester.tap(find.text('Добавить по ссылке'));
      await tester.pumpAndSettle();
      const link = 'https://example.org/?format=json&site=example';
      await tester.enterText(find.byType(CupertinoTextField), link);
      await tester.tap(find.text('Предпросмотр'));
      await tester.pumpAndSettle();
      expect(find.text('192.0.2.0/24'), findsOneWidget);
      expect(store.value.sources, isEmpty);
      await tester.tap(find.byIcon(CupertinoIcons.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), '192.0.2.44');
      await tester.tap(find.text('Найти'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CupertinoAlertDialog),
          matching: find.text('192.0.2.0/24'),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(CupertinoTextField), '198.51.100.20');
      await tester.tap(find.text('Найти'));
      await tester.pumpAndSettle();
      expect(find.text('Этого адреса нет в списке.'), findsOneWidget);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      expect(store.value.sources, isEmpty);
      await tester.tap(find.text('Добавить список'));
      await tester.pumpAndSettle();
      expect(store.value.enabled, isFalse);
      expect(store.value.sources.single.url.toString(), link);
      await tester.tap(find.byKey(const ValueKey('splitEnabled')));
      await tester.pumpAndSettle();
      expect(store.value.enabled, isTrue);
      await tester.tap(find.byKey(const ValueKey('split-only')));
      await tester.pumpAndSettle();
      expect(store.value.policy()!['mode'], 'only');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a file replaces only its selected list after confirmation', (
    tester,
  ) async {
    final store = _MemoryStore(_FileImporter());
    final old = _sample(local: true).copy(enabled: false);
    await store.add(old);
    await store.add(_sample());
    await store.edit((s) => s.copy(enabled: true, mode: SplitMode.only));
    var text = 'invalid';
    await showSplit(
      tester,
      store,
      picker: () async => XFile.fromData(utf8.encode(text), name: 'new.txt'),
    );
    await tester.pumpAndSettle();
    final replace = find.text('Заменить файлом');
    Future<void> pick() async {
      await tester.ensureVisible(replace);
      await tester.tap(replace);
      await tester.pumpAndSettle();
    }

    await pick();
    expect(store.value.sources.first, same(old));
    expect(find.textContaining('Проверьте формат'), findsOneWidget);
    text = '2001:db8::/32';
    await pick();
    expect(find.text(text), findsOneWidget);
    expect(store.value.sources.first, same(old));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(store.value.sources.first, same(old));
    await pick();
    await tester.tap(find.text('Заменить список'));
    await tester.pumpAndSettle();
    final settings = store.value;
    expect(settings.sources, hasLength(2));
    expect(settings.sources.first.prefixes, [text]);
    expect(settings.sources.first.enabled, isFalse);
    expect(settings.policy(), {
      'mode': 'only',
      'prefixes': ['192.0.2.0/24'],
    });
    expect(tester.takeException(), isNull);
  });
}
