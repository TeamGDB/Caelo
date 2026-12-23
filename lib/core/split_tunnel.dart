import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_storage.dart';
import 'ffi/core_library.dart';

enum SplitMode { direct, only }

enum SplitError { url, download, invalid, limit, storage, lookup }

const _maxBytes = 64 * 1024 * 1024;
const _maxPrefixes = 8192;

Uri splitListUri(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      raw.length > 4096) {
    throw SplitError.url;
  }
  return uri;
}

@immutable
class SplitSource {
  const SplitSource({
    required this.name,
    required this.prefixes,
    required this.updated,
    this.url,
    this.enabled = true,
    this.failedAt,
  });

  final String name;
  final List<String> prefixes;
  final DateTime updated;
  final Uri? url;
  final bool enabled;
  final DateTime? failedAt;

  /// Только поиск по локальному списку. Фактический маршрут зависит ещё
  /// от режима, доступных семейств адресов и DNS текущего профиля.
  String? prefixFor(String input) {
    final address = InternetAddress.tryParse(input.trim());
    if (address == null || input.contains('%')) throw SplitError.invalid;
    final bytes = address.rawAddress;
    for (final prefix in prefixes) {
      final slash = prefix.lastIndexOf('/');
      if (slash < 0 || prefix.contains(':') != (bytes.length == 16)) continue;
      final network = InternetAddress.tryParse(prefix.substring(0, slash));
      final bits = int.tryParse(prefix.substring(slash + 1));
      if (network == null ||
          bits == null ||
          bits < 1 ||
          bits > bytes.length * 8) {
        continue;
      }
      final base = network.rawAddress;
      var matches = true;
      for (var i = 0; i * 8 < bits; i++) {
        final shift = (8 - (bits - i * 8)).clamp(0, 7);
        if (base[i] >> shift != bytes[i] >> shift) {
          matches = false;
          break;
        }
      }
      if (matches) return prefix;
    }
    return null;
  }

  SplitSource copy({bool? enabled, DateTime? failedAt}) => SplitSource(
    name: name,
    prefixes: prefixes,
    updated: updated,
    url: url,
    enabled: enabled ?? this.enabled,
    failedAt: failedAt ?? this.failedAt,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'prefixes': prefixes,
    'enabled': enabled,
    'updated': updated.millisecondsSinceEpoch,
    if (url != null) 'url': url.toString(),
    if (failedAt != null) 'failed': failedAt!.millisecondsSinceEpoch,
  };

  factory SplitSource.fromJson(Map<String, dynamic> json) => SplitSource(
    name: json['name'] as String,
    prefixes: List.unmodifiable((json['prefixes'] as List).cast<String>()),
    enabled: json['enabled'] as bool,
    updated: DateTime.fromMillisecondsSinceEpoch(json['updated'] as int),
    url: json['url'] == null ? null : splitListUri(json['url'] as String),
    failedAt: json['failed'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['failed'] as int),
  );
}

@immutable
class SplitSettings {
  const SplitSettings({
    this.enabled = false,
    this.mode = SplitMode.direct,
    this.automatic = true,
    this.sources = const [],
  });

  final bool enabled;
  final SplitMode mode;
  final bool automatic;
  final List<SplitSource> sources;
  bool get hasSelection => sources.any((s) => s.enabled);

  SplitSettings copy({
    bool? enabled,
    SplitMode? mode,
    bool? automatic,
    List<SplitSource>? sources,
  }) {
    final next = sources ?? this.sources;
    return SplitSettings(
      enabled: (enabled ?? this.enabled) && next.any((s) => s.enabled),
      mode: mode ?? this.mode,
      automatic: automatic ?? this.automatic,
      sources: List.unmodifiable(next),
    );
  }

  /// Only numeric prefixes cross the native tunnel/service boundary.
  Map<String, dynamic>? policy() {
    if (!enabled) return null;
    final prefixes = {
      for (final source in sources)
        if (source.enabled) ...source.prefixes,
    };
    if (prefixes.isEmpty) throw SplitError.invalid;
    if (prefixes.length > _maxPrefixes) throw SplitError.limit;
    return {'mode': mode.name, 'prefixes': prefixes.toList()};
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'mode': mode.name,
    'automatic': automatic,
    'sources': sources,
  };

  factory SplitSettings.fromJson(Map<String, dynamic> json) => SplitSettings(
    enabled: json['enabled'] as bool,
    mode: SplitMode.values.byName(json['mode'] as String),
    automatic: json['automatic'] as bool,
    sources: List.unmodifiable(
      (json['sources'] as List).cast<Map<String, dynamic>>().map(
        SplitSource.fromJson,
      ),
    ),
  );
}

/// Stream downloads and document-picker files through the same bounded
/// importer. Never attach credentials, subscription headers or a device ID.
class SplitImporter {
  const SplitImporter({this.parse = CoreLibrary.importSplitList});
  final Future<List<String>> Function(String path) parse;

  /// Resolve only a name typed explicitly by the user. Imported lists never
  /// trigger DNS lookups for the thousands of names in a service catalogue.
  Future<SplitSource> domain(String text) async {
    final host = text.trim().toLowerCase();
    if (host.length > 253 ||
        !host.contains('.') ||
        host
            .split('.')
            .any(
              (part) => !RegExp(
                r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
              ).hasMatch(part),
            )) {
      throw SplitError.lookup;
    }
    final List<InternetAddress> addresses;
    try {
      addresses = await InternetAddress.lookup(
        host,
      ).timeout(const Duration(seconds: 10));
    } on Object {
      throw SplitError.lookup;
    }
    if (addresses.isEmpty) throw SplitError.lookup;
    return read(
      host,
      Stream.value(utf8.encode(addresses.map((a) => a.address).join('\n'))),
    );
  }

  Future<SplitSource> read(
    String name,
    Stream<List<int>> stream, {
    Uri? url,
  }) async {
    final dir = await Directory.systemTemp.createTemp('caelo-routes-');
    try {
      final file = File('${dir.path}/list');
      var size = 0;
      final sink = file.openWrite();
      try {
        await sink.addStream(
          stream.map((bytes) {
            size += bytes.length;
            if (size > _maxBytes) throw SplitError.limit;
            return bytes;
          }),
        );
      } finally {
        await sink.close();
      }
      final List<String> prefixes;
      try {
        prefixes = await parse(file.path);
      } on CoreFailure catch (error) {
        throw error.message == 'split_limit'
            ? SplitError.limit
            : SplitError.invalid;
      }
      if (prefixes.isEmpty) throw SplitError.invalid;
      if (prefixes.length > _maxPrefixes) throw SplitError.limit;
      return SplitSource(
        name: name,
        url: url,
        prefixes: List.unmodifiable(prefixes),
        updated: DateTime.now(),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<SplitSource> fetch(Uri source) async {
    var url = splitListUri(source.toString());
    const timeout = Duration(seconds: 20);
    final client = HttpClient()..connectionTimeout = timeout;
    final timer = Timer(
      const Duration(seconds: 90),
      () => client.close(force: true),
    );
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final request = await client.getUrl(url).timeout(timeout);
        request.followRedirects = false;
        final response = await request.close().timeout(timeout);
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw SplitError.download;
          url = splitListUri(url.resolve(location).toString());
          await response.listen(null).cancel();
          continue;
        }
        if (response.statusCode != HttpStatus.ok) throw SplitError.download;
        if (response.contentLength > _maxBytes) throw SplitError.limit;
        return await read(source.host, response.timeout(timeout), url: source);
      }
      throw SplitError.download;
    } on SplitError {
      rethrow;
    } on Object {
      // Socket and HTTP errors may contain private URL query strings.
      throw SplitError.download;
    } finally {
      timer.cancel();
      client.close(force: true);
    }
  }
}

/// Connection always reads a complete snapshot. Refresh performs network I/O
/// outside the write queue so a slow server cannot block edits or a start.
class SplitStore extends ChangeNotifier {
  SplitStore({this.importer = const SplitImporter()});
  static final instance = SplitStore();
  final SplitImporter importer;
  static const _fileName = 'split-tunnel.json';
  SplitSettings? _value;
  SplitSettings? get value => _value;
  bool _refreshing = false;
  Future<void> _writes = Future.value();

  Future<SplitSettings> load() async {
    if (_value != null) return _value!;
    try {
      final file = await AppStorage.file(_fileName);
      final settings = await file.exists()
          ? SplitSettings.fromJson(
              jsonDecode(await file.readAsString()) as Map<String, dynamic>,
            )
          : const SplitSettings();
      settings.policy();
      if (_value == null) {
        _value = settings;
        notifyListeners();
      }
      return _value!;
    } on Object {
      throw SplitError.storage;
    }
  }

  Future<Map<String, dynamic>?> connectionPolicy() async {
    await _writes;
    return (await load()).policy();
  }

  Future<void> edit(
    SplitSettings Function(SplitSettings current) change, {
    bool reset = false,
  }) {
    final write = _writes.then((_) async {
      final current = reset ? const SplitSettings() : await load();
      final next = change(current);
      if (!reset && identical(next, current)) return;
      next.policy();
      if (next.sources.length > 32) throw SplitError.limit;
      try {
        final file = await AppStorage.file(_fileName);
        final temp = File('${file.path}.tmp');
        try {
          await temp.create();
          await AppStorage.restrict(temp);
          await temp.writeAsString(jsonEncode(next), flush: true);
          await temp.rename(file.path);
        } finally {
          if (await temp.exists()) await temp.delete();
        }
      } on Object {
        throw SplitError.storage;
      }
      _value = next;
      notifyListeners();
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> add(SplitSource source) => edit(
    (s) => s.copy(
      sources: [
        for (final existing in s.sources)
          if (source.url == null || source.url != existing.url) existing,
        source,
      ],
    ),
  );

  Future<void> replace(
    SplitSource previous,
    SplitSource? next, {
    bool automatic = false,
  }) => edit((s) {
    // Пока шла загрузка, человек мог выключить обновления или сами правила.
    // Проверяем внутри очереди, вместе с проверкой исходного снимка.
    if (automatic && (!s.enabled || !s.automatic || !previous.enabled)) {
      return s;
    }
    if (!s.sources.contains(previous)) return s;
    return s.copy(
      sources: [
        for (final item in s.sources)
          if (item != previous) item else ?next,
      ],
    );
  });

  Future<void> refresh(SplitSource source, {bool automatic = false}) async {
    try {
      final updated = await importer.fetch(source.url!);
      await replace(
        source,
        updated.copy(enabled: source.enabled),
        automatic: automatic,
      );
    } on Object {
      await replace(
        source,
        source.copy(failedAt: DateTime.now()),
        automatic: automatic,
      );
      rethrow;
    }
  }

  Future<void> refreshDue() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final settings = await load();
      for (final source in settings.sources) {
        final latest = _value!;
        if (!latest.enabled || !latest.automatic) return;
        if (!latest.sources.contains(source) ||
            source.url == null ||
            !source.enabled) {
          continue;
        }
        final now = DateTime.now();
        if (now.difference(source.updated) < const Duration(days: 1)) continue;
        if (source.failedAt != null &&
            now.difference(source.failedAt!) < const Duration(hours: 1)) {
          continue;
        }
        try {
          await refresh(source, automatic: true);
        } on Object {
          /* Keep the last complete list. */
        }
      }
    } on Object {
      // The settings screen offers recovery. Never overwrite unreadable data.
    } finally {
      _refreshing = false;
    }
  }
}
