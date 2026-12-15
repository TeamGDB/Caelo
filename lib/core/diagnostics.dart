import 'dart:async';

import 'dart:io';

import 'access_network.dart';
import 'app_storage.dart';
import 'build_info.dart';
import 'ffi/core_library.dart';
import 'apple_tunnel_client.dart';
import 'settings_store.dart';

/// What the app has been doing, for when a tunnel will not come up and the
/// person it is not coming up for is somewhere you are not.
///
/// This is deliberately not `debugPrint`. That reaches a console attached to a
/// development machine, which is exactly the situation where the problem does
/// not happen. The whole point of this is release builds.
///
/// It is off by default and holds nothing until it is switched on. A tool
/// people install because their connection is already being interfered with
/// should not keep a record of their connections uninvited.
abstract final class Diagnostics {
  /// How many of the app's own lines are kept. The core keeps its own ring of
  /// a comparable size, and the two are merged only when someone reads them.
  static const _capacity = 800;

  static const _fileName = 'diagnostic.log';

  static final _lines = <String>[];
  static final _changes = StreamController<void>.broadcast();

  static bool _enabled = false;
  static int _counter = 0;
  static int _epoch = 0;
  static int _diskCount = 0;
  static String _session = 'startup';

  static String nextId() => (++_counter).toRadixString(36);
  static void tunnelStart(String config) {
    if (!_enabled) return;
    try {
      final node = CoreLibrary.validate(config);
      event('tunnel_start', {
        'protocol': node['protocol'],
        'variant': node['variant'],
        'profile': node['mask_profile'] == ''
            ? 'off'
            : node['mask_profile'] ?? 'off',
      });
    } on Object catch (error) {
      event('tunnel_start', {'validation': reason(error)});
    }
  }

  static String get session => _session;
  static void beginConnection({required bool recovery}) {
    _session = DateTime.now().toUtc().millisecondsSinceEpoch.toRadixString(36);
    event('connection_start', {'reason': recovery ? 'recovery' : 'connect'});
  }

  static void event(String name, [Map<String, Object?> fields = const {}]) {
    if (!_enabled) return;
    final metadata = <String, Object?>{
      'session': _session,
      'network': NetworkMonitor.instance.current.name,
      ...fields,
    };
    final parts = <String>[
      'event=$name',
      for (final entry in metadata.entries)
        if (entry.value != null)
          '${entry.key}=${entry.value.toString().replaceAll(RegExp(r'\s+'), '_')}',
    ];
    record(parts.join(' '));
  }

  // Avoid recording opaque endpoints, identifiers or links as friendly names.
  static String nodeLabel(String name) =>
      RegExp(r'^[A-Za-zА-Яа-яЁё0-9 _()–-]{1,40}$').hasMatch(name)
      ? _redact(name)
      : 'custom';

  static String reason(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('cancel')) return 'cancelled';
    if (text.contains('new proxy stream failed')) return 'fresh_stream_failed';
    if (text.contains('no such host') ||
        text.contains('lookup') ||
        text.contains('dns')) {
      return 'dns';
    }
    if (error is TimeoutException ||
        text.contains('timeout') ||
        text.contains('timed out') ||
        text.contains('deadline exceeded')) {
      return 'timeout';
    }
    if (error is HandshakeException ||
        text.contains('certificate') ||
        text.contains('tls:')) {
      return 'tls';
    }
    if (text.contains('connection refused')) return 'refused';
    if (text.contains('reset by peer')) return 'reset';
    if (text.contains('closed') || text.contains('eof')) return 'closed';
    if (text.contains('handshake')) return 'handshake';
    if (text.contains('stability check failed')) return 'invalid_response';
    if (text.contains('unsupported') || text.contains('incompatible')) {
      return 'incompatible';
    }
    if (error is SocketException || text.contains('unreachable')) {
      return 'network';
    }
    return error.runtimeType.toString();
  }

  /// Fires whenever a line is added, so an open log screen can follow along.
  static Stream<void> get changes => _changes.stream;

  static bool get enabled => _enabled;

  static String? get lastTrafficState => _lastTrafficField('state');
  static String? get lastTrafficReason => _lastTrafficField('reason');
  static String? _lastTrafficField(String field) {
    for (final line in _lines.reversed) {
      if (line.contains(' event=traffic_end ')) {
        return RegExp(' $field=([a-zA-Z_]+)').firstMatch(line)?.group(1);
      }
    }
    return null;
  }

  /// Reads the stored preference and brings the core into line with it.
  static Future<void> load() async {
    _enabled = await SettingsStore.diagnostics();
    _applyToCore();
    await AppleTunnelClient.setExtensionLogging(_enabled);
    if (_enabled) {
      await _restore();
      event('recording_resumed', {'build': build});
    }
  }

  static Future<void> setEnabled(bool on) async {
    _enabled = on;
    await SettingsStore.setDiagnostics(on);
    _applyToCore();
    await AppleTunnelClient.setExtensionLogging(on);

    if (on) {
      event('recording_enabled', {'build': build});
    } else {
      // Switching it off throws away what was collected. Leaving the file
      // behind would mean the setting says "not recording" while a record sits
      // on disk, which is the kind of thing people are right to be angry about.
      _lines.clear();
      await clear();
    }
    _changes.add(null);
  }

  static void _applyToCore() {
    try {
      CoreLibrary.setVerbose(_enabled);
    } on Object {
      // No core loaded yet, or none at all. The app's own lines are still
      // worth keeping, and this is retried whenever the setting changes.
    }
  }

  /// Records one line. Does nothing at all when diagnostics are off.
  static void record(String message, {Object? error}) {
    if (!_enabled) return;

    final stamp = DateTime.now().toUtc().toIso8601String();
    final line = error == null
        ? '$stamp  $message'
        : '$stamp  $message reason=${reason(error)}';

    final redacted = _redact(line);
    _lines.add(redacted);
    if (_lines.length > _capacity) {
      _lines.removeRange(0, _lines.length - _capacity);
    }

    // One write at a time, in order. Unordered appends interleaved and left
    // the file with lines cut in half and others missing (#123). And the
    // redacted line, not the raw one: the file is what gets sent to people.
    final epoch = _epoch;
    _queue(
      () => epoch == _epoch && _enabled
          ? _append(redacted)
          : Future<void>.value(),
    );
    _changes.add(null);
  }

  /// Key material must never reach a file someone is about to send to a
  /// stranger. This runs on every line rather than at the call sites, because
  /// call sites are added by people and the one that forgets is the one that
  /// matters. The core redacts its own lines the same way.
  static final _secrets = RegExp(
    r'''[a-z][a-z0-9+.-]*://[^\s"']+'''
    r'''|(?:authorization|token|password|secret|uuid|endpoint|(?:private|public|preshared|headerprotection)[_ -]?key)["']?\s*(?:[=:]\s*|\s+)["']?(?:bearer\s+)?[^\s,"']+'''
    r'|\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b'
    r'|[A-Za-z0-9+/\-_]{42,}={0,2}'
    r'|\b(?:\d{1,3}\.){3}\d{1,3}\b(?::\d+)?'
    r'|\[[0-9a-f:%._-]+\](?::\d+)?|(?:[0-9a-f]{0,4}:){3,}[0-9a-f]{0,4}|[0-9a-f]{0,4}::[0-9a-f]{0,4}'
    r'|\b(?:[a-z0-9_-]+\.)+[a-z]{2,}\b(?::\d+)?',
    caseSensitive: false,
  );

  static String _redact(String text) {
    final clean = text
        .replaceAll(RegExp(r'[\r\n\x00-\x1f]'), ' ')
        .replaceAll(_secrets, '<redacted>');
    return clean.length > 1600 ? '${clean.substring(0, 1600)}…' : clean;
  }

  static Future<void>? _writing;
  static Future<void> _queue(Future<void> Function() work) {
    final previous = _writing;
    final current = previous == null ? work() : previous.then((_) => work());
    // A failed export is reported to its caller without poisoning the queue.
    final tail = current.catchError((Object _) {});
    _writing = tail;
    unawaited(
      tail.then((_) {
        if (identical(tail, _writing)) _writing = null;
      }),
    );
    return current;
  }

  static Future<void> _append(String line) async {
    try {
      final file = await AppStorage.file(_fileName);
      if (++_diskCount > _capacity + 50) {
        final saved = await file.readAsLines();
        final start = saved.length >= _capacity
            ? saved.length - _capacity + 1
            : 0;
        final kept = [...saved.skip(start).map(_redact), line];
        await file.writeAsString('${kept.join('\n')}\n', flush: true);
        _diskCount = kept.length;
      } else {
        await file.writeAsString(
          '$line\n',
          mode: FileMode.append,
          flush: false,
        );
      }
      await AppStorage.restrict(file);
    } on Object {
      // A log that cannot be written is not worth failing anything over.
    }
  }

  static Future<void> _restore() async {
    try {
      final file = await AppStorage.file(_fileName);
      if (!await file.exists()) return;

      final kept = (await file.readAsLines())
          .where((l) => l.isNotEmpty)
          .map(_redact)
          .toList();
      _lines
        ..clear()
        ..addAll(
          kept.length > _capacity
              ? kept.sublist(kept.length - _capacity)
              : kept,
        );
      _diskCount = _lines.length;
      await file.writeAsString('${_lines.join('\n')}\n', flush: true);
    } on Object {
      // Nothing to restore.
    }
  }

  static Future<void> clear() async {
    _epoch++;
    _lines.clear();
    _diskCount = 0;
    final erased = _queue(() async {
      for (final name in [_fileName, 'caelo-log.txt']) {
        try {
          final file = await AppStorage.file(name);
          if (await file.exists()) await file.delete();
        } on Object {
          /* Already gone. */
        }
      }
    });
    if (AppleTunnelClient.isSupported) {
      await AppleTunnelClient.clearExtensionLog();
      _extensionLines = const [];
    }
    try {
      CoreLibrary.clearLog();
    } on Object {
      // No core to clear.
    }
    await erased;
    _changes.add(null);
  }

  /// The app's lines and the core's, merged.
  ///
  /// Both are timestamped in UTC, so sorting on the stamp puts them in the
  /// order they actually happened rather than the order they were collected.
  static List<String> merged() {
    if (!_enabled) return const [];
    final core = <String>[];
    try {
      core.addAll(CoreLibrary.log().lines.map((line) => 'core  $line'));
    } on Object {
      core.add('core  <not loaded>');
    }

    // On Apple platforms the core the app can reach is not the one running
    // the tunnel: that one lives in the extension, in another process, and
    // everything worth reading happens there. Fetched separately, folded in.
    if (AppleTunnelClient.isSupported) {
      core.addAll(_extensionLines.map((l) => 'tun   $l'));
    }

    final lines = [
      ..._lines.map((line) => 'app   $line'),
      ...core.map(_redact),
    ];
    // Older builds saved only a time of day. Preserve those lines as a
    // separate earlier group without inventing a date on upgrade.
    final stamped = lines.indexed.map((entry) {
      final (index, line) = entry;
      final stamp = line.substring(6).split(' ').first;
      final key = stamp.contains('T')
          ? stamp
          : stamp.contains(':')
          ? '!'
          : '~';
      return (line: line, stamp: key, index: index);
    }).toList();
    stamped.sort((a, b) {
      final byTime = a.stamp.compareTo(b.stamp);
      return byTime == 0 ? a.index.compareTo(b.index) : byTime;
    });
    return stamped.map((e) => e.line).toList();
  }

  static List<String> _extensionLines = const [];

  /// Pulls the tunnel's own log across the process boundary. Apple only; on
  /// every other platform the core in this process is the one that ran it.
  static Future<void> refreshFromExtension() async {
    if (!_enabled || !AppleTunnelClient.isSupported) return;
    final epoch = _epoch;
    final lines = await AppleTunnelClient.extensionLog();
    if (epoch != _epoch || !_enabled) return;
    _extensionLines = lines;
    _changes.add(null);
  }

  /// The whole thing as text, with a header naming the build it came from.
  ///
  /// The header is what makes a pasted log answerable. Without it the first
  /// reply is always "which version?" and the person is already gone.
  static const build = String.fromEnvironment(
    'CAELO_BUILD',
    defaultValue: '$appBuild',
  );
  static Future<String> render({String? summary}) async {
    await refreshFromExtension();

    final buffer = StringBuffer()
      ..writeln('Caelo diagnostic log')
      ..writeln('collected  ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln('app        $appVersion ($build)')
      ..writeln('network    ${NetworkMonitor.instance.current.name}')
      ..writeln('recording  ${_enabled ? "on" : "off"}')
      ..writeln(
        'platform   ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      );

    try {
      final version = CoreLibrary.version();
      buffer.writeln(
        'core       ${version.core} (amneziawg-go ${version.amneziaWg})',
      );
      for (final MapEntry(:key, :value) in version.protocols.entries) {
        buffer.writeln('${key.padRight(10)} $value');
      }
    } on Object {
      buffer.writeln('core       unavailable');
    }

    buffer
      ..writeln()
      ..writeln('UTC. Keys, addresses and subscription links are redacted.')
      ..writeln(
        'Server labels, connection profiles and traffic counters may appear.',
      )
      ..writeln();

    final lines = merged();
    if (summary != null && _enabled) buffer.writeln(_redact(summary));
    final recent = _lines
        .where(
          (line) =>
              line.contains(' event=') &&
              RegExp(
                r'event=(connection_start|target|probe_end|tunnel_start|tunnel_state|traffic_end|traffic_request|proxy_control|network_change|disconnect_request|selection_failed)\b',
              ).hasMatch(line),
        )
        .toList();
    if (recent.isNotEmpty) {
      buffer.writeln('Recent connection events');
      recent
          .skip(recent.length > 12 ? recent.length - 12 : 0)
          .forEach(buffer.writeln);
      buffer.writeln();
    }
    buffer.writeln('Timeline');
    if (lines.isEmpty) {
      buffer.writeln('(nothing recorded)');
    } else {
      lines.forEach(buffer.writeln);
    }

    return buffer.toString();
  }

  /// Writes the rendered log somewhere it can be handed to someone else.
  static Future<File> export({String? summary}) async {
    final file = await AppStorage.file('caelo-log.txt');
    final epoch = _epoch;
    final text = await render(summary: summary);
    await _queue(() async {
      if (epoch != _epoch) return;
      await file.writeAsString(text, flush: true);
      await AppStorage.restrict(file);
    });
    if (epoch != _epoch) throw StateError('log cleared');
    return file;
  }
}
