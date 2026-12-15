import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'access_network.dart';
import 'app_storage.dart';
import 'diagnostics.dart';
import 'ffi/core_library.dart';
import 'masking.dart';
import 'probe_trace.dart';

/// Background latency checks get one attempt. A full walk is only started
/// by the person testing one server in the masking screen.
enum MaskSearch { single, connect, full }

/// Safe to display. The endpoint and its credentials stay in the catalogue.
class ServerProfiles {
  const ServerProfiles(this.profiles, {this.saved, this.disabled = false});
  final List<MaskProfile> profiles;
  final MaskProfile? saved;
  final bool disabled;
}

typedef MaskAttempt = ({
  MaskProfile? profile,
  int number,
  int total,
  int? checks,
});
typedef MaskProbe = Future<Map<String, dynamic>> Function(String config);
typedef MaskStabilityProbe =
    Future<Map<String, dynamic>> Function(
      String config,
      bool Function() cancelled,
      void Function(int) onProgress,
    );

/// Last successful profile by exact configuration. Never write the original
/// configuration, server name, URL or the response to disk.
class MaskHistory {
  MaskHistory({this.file = AppStorage.file});

  final Future<File> Function(String) file;
  static const _name = 'mask-picks.json';
  static const _limit = 128;
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  final _entries = <String, String>{};
  Future<void>? _loading;
  Future<void>? _writing;
  int _generation = 0;

  String _key(String raw, AccessNetwork network) {
    final namespaced = switch (network) {
      AccessNetwork.wifi || AccessNetwork.mobile => '${network.name}\x00$raw',
      _ => raw, // Keep the existing desktop history.
    };
    return sha256.convert(utf8.encode(namespaced)).toString();
  }

  Future<void> _load() async {
    try {
      final source = await file(_name);
      if (!await source.exists() || await source.length() > 32768) return;
      final data = jsonDecode(await source.readAsString());
      if (data is! Map<String, dynamic>) return;
      for (final entry in data.entries) {
        if (_digest.hasMatch(entry.key) && entry.value is String) {
          _entries[entry.key] = entry.value as String;
        }
        if (_entries.length == _limit) break;
      }
    } on Object {
      // The cache is optional, including on a read-only filesystem.
    }
  }

  Future<String?> lookup(String raw) async {
    final network = NetworkMonitor.instance.current;
    final revision = NetworkMonitor.instance.revision;
    final key = _key(raw, network);
    await (_loading ??= _load());
    if (revision != NetworkMonitor.instance.revision) return null;
    // Older builds stored one pick. Offer it on the first known network
    // only, where the normal check will verify it again before connecting.
    if ((network == AccessNetwork.wifi || network == AccessNetwork.mobile) &&
        !_entries.containsKey(key)) {
      final prior = _entries.remove(_key(raw, AccessNetwork.unknown));
      if (prior != null) {
        _entries[key] = prior;
        await _flush();
      }
    }
    return _entries[key];
  }

  Future<void> remember(String raw, String? id) async {
    final generation = _generation;
    final key = _key(raw, NetworkMonitor.instance.current);
    await (_loading ??= _load());
    if (generation != _generation) return;
    if (_entries[key] == id) return;
    _entries.remove(key);
    if (id != null) _entries[key] = id;
    if (_entries.length > _limit) _entries.remove(_entries.keys.first);
    await _flush();
  }

  Future<void> clear() async {
    _generation++;
    await _loading;
    _entries.clear();
    await _flush();
    _loading = null;
  }

  // Distinct servers may answer concurrently. Serialize snapshots so the
  // last write always contains every successful choice.
  Future<void> _flush() async {
    final next = _writeAfter(_writing);
    _writing = next;
    await next;
    if (identical(_writing, next)) _writing = null;
  }

  Future<void> _writeAfter(Future<void>? previous) async {
    if (previous != null) await previous;
    try {
      final target = await file(_name);
      if (_entries.isEmpty) {
        if (await target.exists()) await target.delete();
      } else {
        await target.writeAsString(jsonEncode(_entries), flush: true);
      }
    } on Object {
      // Retain the pick in memory so the tunnel still uses the tested plan.
    }
  }
}

/// Runs on the client. The core is the only authority for compatibility,
/// including protocol, IP family, optional noise and variable padding.
class MaskPicker {
  MaskPicker({MaskHistory? history, this.validate = CoreLibrary.validate})
    : history = history ?? MaskHistory();

  static final local = MaskPicker();
  static const connectLimit = 4;
  static const stabilityChecks = 4;
  final MaskHistory history;
  final Map<String, dynamic> Function(String) validate;

  static String _wrap(String raw, MaskProfile? profile) {
    if (profile == null) return raw;
    return MaskSelection(
      enabled: true,
      udp: profile.transport == MaskTransport.udp
          ? profile.id
          : MaskSelection.off,
      tcp: profile.transport == MaskTransport.tcp
          ? profile.id
          : MaskSelection.off,
    ).apply(raw);
  }

  Future<List<MaskProfile?>> _candidates(
    String raw,
    MaskSelection selection,
    MaskSearch search, {
    MaskProfile? exact,
  }) async {
    // Reject an input that already contains a local header before any probe.
    selection.apply(raw);
    final prior = await history.lookup(raw);
    final profiles = await MaskProfile.load();
    final byId = {for (final p in profiles) p.id: p};
    final order = exact == null
        ? <String>{?prior, selection.udp, selection.tcp, ...byId.keys}
        : <String>{exact.id};
    final count = switch (search) {
      MaskSearch.single => 1,
      MaskSearch.connect => connectLimit,
      MaskSearch.full => profiles.length,
    };
    final candidates = <MaskProfile?>[];
    final ignored = <MaskTransport>{};
    for (final id in order) {
      final profile = byId[id];
      if (profile == null ||
          ignored.contains(profile.transport) ||
          selection.profile(profile.transport) == MaskSelection.off) {
        continue;
      }
      try {
        final active = validate(_wrap(raw, profile))['mask_profile'];
        if (active == '') {
          if (exact != null) return [];
          // A valid but unused transport. Only the user's explicit "off"
          // for the other transport permits an ordinary connection.
          ignored.add(profile.transport);
          if (selection.udp == MaskSelection.off ||
              selection.tcp == MaskSelection.off) {
            return [null];
          }
        } else if (active == id) {
          candidates.add(profile);
          if (candidates.length == count) break;
        }
      } on CoreFailure {
        // For example, a noise profile for a peer without noise.
      }
    }
    return candidates;
  }

  Future<ServerProfiles> profilesFor(
    String raw,
    MaskSelection selection,
  ) async {
    final all = await _candidates(raw, selection, MaskSearch.full);
    final saved = await history.lookup(raw);
    final profiles = all.whereType<MaskProfile>().toList(growable: false);
    return ServerProfiles(
      profiles,
      saved: profiles.where((p) => p.id == saved).firstOrNull,
      disabled: all.contains(null),
    );
  }

  Future<String> forConnection(String raw, MaskSelection selection) async {
    if (!selection.autoEnabled) return selection.apply(raw);
    final network = NetworkMonitor.instance.revision;
    final choices = await _candidates(raw, selection, MaskSearch.single);
    if (network != NetworkMonitor.instance.revision) {
      throw StateError('network changed before connection');
    }
    if (choices.isEmpty) throw const FormatException('no compatible profile');
    return _wrap(raw, choices.first);
  }

  /// Each probe completely releases its peer before the next one starts.
  /// Cancellation discards an outstanding native response and stops retries.
  Future<Map<String, dynamic>?> probe(
    String raw,
    MaskSelection selection, {
    required MaskProbe send,
    String server = 'local',
    String protocol = 'unknown',
    MaskStabilityProbe? verify,
    MaskProfile? exact,
    required MaskSearch search,
    required bool Function() cancelled,
    void Function(MaskAttempt)? onAttempt,
  }) async {
    if (cancelled()) return null;
    final mode = exact != null ? 'manual' : search.name;
    ProbeTrace? trace(String id, int index, int count, bool extended) =>
        Diagnostics.enabled
        ? ProbeTrace(
            server,
            protocol,
            mode,
            id,
            index,
            count,
            extended ? stabilityChecks : 1,
          )
        : null;
    if (!selection.autoEnabled) {
      if (exact != null) return null;
      final config = selection.apply(raw);
      var id = 'off';
      if (selection.enabled && Diagnostics.enabled) {
        try {
          final active = validate(config)['mask_profile'];
          if (active is String && active.isNotEmpty) id = active;
        } on Object {
          id = 'incompatible';
        }
      }
      final log = trace(id, 1, 1, false);
      try {
        final result = await send(config);
        log?.end(
          cancelled()
              ? 'cancelled'
              : result['status']?.toString().startsWith('2') == false
              ? 'http_failed'
              : 'ok',
          reply: result,
        );
        return result;
      } on Object catch (error) {
        log?.end(cancelled() ? 'cancelled' : 'failed', error: error);
        rethrow;
      }
    }
    final generation = history._generation;
    final network = NetworkMonitor.instance.revision;
    bool stopped() =>
        generation != history._generation ||
        network != NetworkMonitor.instance.revision ||
        NetworkMonitor.instance.current == AccessNetwork.offline ||
        cancelled();
    final candidates = await _candidates(raw, selection, search, exact: exact);
    if (candidates.isEmpty && !stopped()) {
      trace(exact?.id ?? 'auto', 0, 0, false)?.end('incompatible');
    }
    final extended = selection.stabilityEnabled && search != MaskSearch.single;
    for (var i = 0; i < candidates.length; i++) {
      if (stopped()) return null;
      final profile = candidates[i];
      final confirm = extended && profile != null;
      final log = trace(
        profile?.id ?? 'off',
        i + 1,
        candidates.length,
        confirm,
      );
      int? lastProgress;
      void report(int? checks) {
        if (stopped()) return;
        lastProgress = checks;
        if (checks != null) log?.progress(checks);
        onAttempt?.call((
          profile: profile,
          number: i + 1,
          total: candidates.length,
          checks: checks,
        ));
      }

      report(confirm ? 0 : null);
      if (stopped()) {
        log?.end('cancelled');
        return null;
      }
      final Map<String, dynamic> result;
      try {
        final config = _wrap(raw, profile);
        if (confirm) {
          if (verify == null) throw StateError('missing stability probe');
          result = await verify(config, stopped, report);
        } else {
          result = await send(config);
        }
      } on Object catch (error) {
        log?.end(stopped() ? 'cancelled' : 'failed', error: error);
        if (error is! CoreFailure) rethrow;
        continue;
      }
      if (stopped()) {
        log?.end('cancelled');
        return null;
      }
      if (confirm && result['stability_checks'] != stabilityChecks) {
        log?.end('incomplete', reply: result);
        continue;
      }
      final status = result['status'];
      if (status is! String || !RegExp(r'^2\d\d(?: |$)').hasMatch(status)) {
        log?.end('http_failed', reply: result);
        continue;
      }
      if (exact != null && result['latency_ms'] is! num) {
        log?.end('missing_latency', reply: result);
        continue;
      }
      // The native job can finish and release its progress counter between
      // two polls. Publish the confirmed final count before saving the pick.
      if (confirm && lastProgress != stabilityChecks) {
        report(stabilityChecks);
        if (stopped()) {
          log?.end('cancelled');
          return null;
        }
      }
      // Short background samples must not promote a profile while extended
      // verification is enabled, even if the first request succeeded.
      if (profile != null && (!selection.stabilityEnabled || confirm)) {
        await history.remember(raw, profile.id);
      }
      log?.end(stopped() ? 'cancelled' : 'ok', reply: result);
      return stopped() ? null : result;
    }
    if (exact == null &&
        !stopped() &&
        search != MaskSearch.single &&
        candidates.isNotEmpty) {
      await history.remember(raw, null);
    }
    return null;
  }
}
