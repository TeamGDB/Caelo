import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum MaskTransport { udp, tcp }

/// A local preference, independent of subscription keys and server IDs.
/// Each connection gets one snapshot. The core picks its own transport.
@immutable
class MaskSelection {
  const MaskSelection({
    this.enabled = false,
    this.automatic = false,
    this.verifyStability = false,
    this.udp = defaultUdp,
    this.tcp = defaultTcp,
  });

  static const off = 'off';
  static const defaultUdp = 'udplen-jumbo-late';
  static const defaultTcp = 'tcp-split';
  static const legacyUdp = 'udplen-jumbo-only-delay';

  final bool enabled;
  final bool automatic;
  final bool verifyStability;
  bool get autoEnabled => enabled && automatic;
  bool get stabilityEnabled => autoEnabled && verifyStability;
  final String udp;
  final String tcp;

  String profile(MaskTransport transport) =>
      transport == MaskTransport.udp ? udp : tcp;

  MaskSelection _copy({
    bool? enabled,
    bool? automatic,
    bool? verifyStability,
    String? udp,
    String? tcp,
  }) => MaskSelection(
    enabled: enabled ?? this.enabled,
    automatic: automatic ?? this.automatic,
    verifyStability: verifyStability ?? this.verifyStability,
    udp: udp ?? this.udp,
    tcp: tcp ?? this.tcp,
  );

  MaskSelection toggle(bool on) => on && udp == off && tcp == off
      ? _copy(enabled: true, udp: defaultUdp, tcp: defaultTcp)
      : _copy(enabled: on);

  MaskSelection withAutomatic(bool on) => _copy(automatic: on);
  MaskSelection withStability(bool on) => _copy(verifyStability: on);
  MaskSelection resetProfiles() => _copy(udp: defaultUdp, tcp: defaultTcp);

  MaskSelection choose(MaskTransport transport, String id) {
    final u = transport == MaskTransport.udp ? id : udp;
    final t = transport == MaskTransport.tcp ? id : tcp;
    return _copy(enabled: u != off || t != off, udp: u, tcp: t);
  }

  static final _id = RegExp(r'^[a-z0-9-]{1,48}$');
  factory MaskSelection.fromSettings(Map<String, dynamic> data) {
    final saved = data['masking'];
    if (saved is! Map) {
      // Previously only UDP had a toggle. Leave stream links unchanged.
      return data['awgStartup'] == true
          ? const MaskSelection(enabled: true, udp: legacyUdp, tcp: off)
          : const MaskSelection();
    }
    final u = saved['udp'];
    final t = saved['tcp'];
    if (u is! String || t is! String || !_id.hasMatch(u) || !_id.hasMatch(t)) {
      return const MaskSelection();
    }
    return MaskSelection(
      enabled: saved['enabled'] == true && (u != off || t != off),
      automatic: saved['automatic'] == true,
      verifyStability: saved['verifyStability'] == true,
      udp: u,
      tcp: t,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'automatic': automatic,
    'verifyStability': verifyStability,
    'udp': udp,
    'tcp': tcp,
  };

  String apply(String text) {
    if (text.startsWith('caelo-mask/') || text.startsWith('caelo-awg-start/')) {
      throw const FormatException('unexpected local connection marker');
    }
    if (!enabled) return text;
    if (!_id.hasMatch(udp) || !_id.hasMatch(tcp)) {
      throw const FormatException('invalid mask profile');
    }
    return 'caelo-mask/1 $udp $tcp\n$text';
  }
}

/// The very same manifest is embedded in Go. Only its IDs cross the
/// local service boundary, never options or user-provided programs.
class MaskProfile {
  MaskProfile._(this._data);
  final Map<String, dynamic> _data;
  String get id => _data['id'] as String;
  MaskTransport get transport =>
      _data.containsKey('udp') ? MaskTransport.udp : MaskTransport.tcp;
  String title(bool russian) => _data[russian ? 'ru' : 'en'] as String;
  Map<String, dynamic> get options =>
      _data[transport.name] as Map<String, dynamic>;

  static List<MaskProfile>? _catalog;
  static Future<List<MaskProfile>> load() async => _catalog ??= await _read();
  static Future<List<MaskProfile>> _read() async {
    final text = await rootBundle.loadString(
      'core/internal/zapret2/profiles.json',
    );
    return (jsonDecode(text) as List)
        .cast<Map<String, dynamic>>()
        .map(MaskProfile._)
        .toList(growable: false);
  }
}
