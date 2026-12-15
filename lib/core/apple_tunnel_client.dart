import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config_store.dart';
import 'diagnostics.dart';
import 'ffi/core_library.dart';
import 'split_tunnel.dart';
import 'tunnel.dart';

/// A [TunnelClient] that asks the system to run the tunnel.
///
/// On both Apple platforms the app never touches a tunnel. It describes one, asks the system to
/// start it, and is told what happened; the tunnel itself runs in
/// CaeloPacketTunnel, in another process. So unlike every other platform, this
/// client does not drive the core at all — the extension does, and this asks
/// the extension. macOS installs that extension the first time someone
/// connects, and the system asks the user to approve it; iOS ships it inside
/// the app. Everything after that is the same.
///
/// The consequence worth knowing: the tunnel outlives the app completely. It
/// keeps running with the app closed, and the system may stop it without the
/// app being involved, which is why status arrives as a notification rather
/// than as the result of anything requested here.
class AppleTunnelClient implements TunnelClient, LiveProfileClient {
  AppleTunnelClient() {
    _channel.setMethodCallHandler(_onPlatformCall);
    unawaited(_adoptExistingTunnel());
  }

  static const _channel = MethodChannel('team.gdb.caelo/vpn');

  final _controller = StreamController<TunnelStatus>.broadcast();

  TunnelStatus _current = const TunnelStatus.disconnected();
  Completer<void>? _starting;

  /// Remembered so a status notification, which carries only a phase, can keep
  /// saying which endpoint it is about.
  String? _endpoint;
  TunnelProtocol? _protocol;

  @override
  TunnelStatus get current => _current;

  @override
  Stream<TunnelStatus> get changes => _controller.stream;

  @override
  bool get coversWholeMachine => true;

  void _emit(TunnelStatus status) {
    _current = status;
    if (!_controller.isClosed) _controller.add(status);
  }

  Future<void> _onPlatformCall(MethodCall call) async {
    if (call.method != 'status') return;

    final phase = switch (call.arguments as String?) {
      'connected' => TunnelPhase.connected,
      'connecting' || 'reasserting' => TunnelPhase.connecting,
      'disconnecting' => TunnelPhase.disconnecting,
      'startupFailed' || 'splitFailed' => TunnelPhase.failed,
      _ => TunnelPhase.disconnected,
    };

    // The provider confirms a failed proof for this start. An ordinary
    // disconnect, including a stop from Settings, must not trigger failover.
    if (phase == TunnelPhase.disconnected &&
        (_current.failure == TunnelFailure.startupUnconfirmed ||
            _current.failure == TunnelFailure.splitRoutes)) {
      return;
    }
    if (_current.failure == TunnelFailure.packetTransportStopped) {
      if (phase == TunnelPhase.connecting) return;
      if (phase == TunnelPhase.connected) {
        // A duplicate OS notification must not hide a failed bridge, but a
        // genuine restart from Settings may already have a healthy new one.
        final previous = _current;
        String? reply;
        try {
          reply = await _channel.invokeMethod<String>('tunnelStatus');
        } on Object {
          return;
        }
        if (!identical(_current, previous) ||
            _statusPayload(reply)?['up'] != true ||
            localFailureIn(reply) != null) {
          return;
        }
      }
    }
    Diagnostics.event('tunnel_state', {
      'phase': phase.name,
      'source': 'system',
      if (call.arguments == 'reasserting') 'reason': 'system_reasserting',
    });

    _emit(
      TunnelStatus(
        phase: phase,
        node: phase == TunnelPhase.connected ? _endpoint : null,
        protocol: phase == TunnelPhase.connected ? _protocol : null,
        failure: switch (call.arguments) {
          'startupFailed' => TunnelFailure.startupUnconfirmed,
          'splitFailed' => TunnelFailure.splitRoutes,
          _ => null,
        },
      ),
    );
    if (!phase.isBusy) _finishStart();
  }

  void _finishStart() {
    _starting?.complete();
    _starting = null;
  }

  Future<void> _adoptExistingTunnel() async {
    try {
      if (await _channel.invokeMethod<bool>('isRunning') == true) {
        Diagnostics.event('tunnel_state', {
          'phase': 'connected',
          'source': 'adopted',
        });
        _emit(const TunnelStatus(phase: TunnelPhase.connected));
      }
    } on Object {
      // Nothing running, or no configuration saved yet. Neither is worth
      // reporting before the user has asked for anything.
    }
  }

  @override
  Future<void> connect() => _connect();

  @override
  Future<void> connectProfile(String config, {required bool extended}) =>
      _connect(profile: config, extended: extended);

  Future<void> _connect({String? profile, bool extended = false}) async {
    if (_current.phase == TunnelPhase.connecting) return;

    final start = _starting = Completer<void>();
    _emit(const TunnelStatus(phase: TunnelPhase.connecting));
    Diagnostics.record('connect requested');

    try {
      final configText = profile ?? await ConfigStore.readForConnection();
      if (_starting != start) return;
      if (configText == null) {
        // Nothing to connect to is not a failure of the tunnel.
        _emit(const TunnelStatus.disconnected());
        return;
      }

      final policy = await SplitStore.instance.connectionPolicy();
      if (_starting != start) return;
      final node = _nodeIn(configText);
      Diagnostics.tunnelStart(configText);
      _endpoint = node.endpoint;
      _protocol = node.protocol;

      // Saving the configuration is what raises the system's consent prompt.
      // The result says the system accepted and started it, not that the peer
      // answered — that arrives as a status notification.
      await _channel.invokeMethod<void>(
        'connect',
        extended || policy != null
            ? {
                'config': configText,
                if (extended) 'extended': true,
                if (policy != null) 'split': jsonEncode(policy),
              }
            : configText,
      );
      // Allow the controller's existing bounded retry to see a provider
      // rejection on automatic selection. Older hosts may omit the event.
      await start.future.timeout(
        Duration(seconds: extended ? 40 : 30),
        onTimeout: () {},
      );
    } on Object catch (error) {
      if (_starting != start) return;
      Diagnostics.record('connect failed', error: error);
      final routes =
          error is SplitError ||
          error is PlatformException && error.code == 'split';
      _emit(
        TunnelStatus(
          phase: TunnelPhase.failed,
          failure: routes ? TunnelFailure.splitRoutes : null,
        ),
      );
    } finally {
      if (_starting == start) _finishStart();
    }
  }

  @override
  Future<void> disconnect() async {
    _finishStart();
    Diagnostics.event('disconnect_request', {'source': 'app'});
    _emit(const TunnelStatus(phase: TunnelPhase.disconnecting));
    try {
      await _channel.invokeMethod<void>('disconnect');
    } on Object catch (error) {
      Diagnostics.record('disconnect failed', error: error);
    }
  }

  /// Asked of the extension, which is the process that has the tunnel. An
  /// app built before the extension answered this gets nothing back, which
  /// reads as no figure.
  @override
  Future<int?> latency() async {
    if (_current.phase != TunnelPhase.connected) return null;
    final reply = await _channel.invokeMethod<String>('tunnelStatus');
    if (_current.phase != TunnelPhase.connected) return null;
    final failure = localFailureIn(reply);
    if (failure != null) {
      Diagnostics.record(
        'local packet transport stopped; capture retained',
        error: failure,
      );
      _emit(
        TunnelStatus(
          phase: TunnelPhase.failed,
          node: _endpoint,
          protocol: _protocol,
          failure: TunnelFailure.packetTransportStopped,
        ),
      );
      return null;
    }
    return latencyIn(reply);
  }

  static Map<String, dynamic>? _statusPayload(String? reply) {
    if (reply == null || reply.isEmpty) return null;
    try {
      final decoded = jsonDecode(reply);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  @visibleForTesting
  static String? localFailureIn(String? reply) {
    final details = _statusPayload(reply)?['diagnostics'];
    if (details is! Map<String, dynamic>) return null;
    final failure = details['failure'];
    return failure is String && failure.isNotEmpty ? failure : null;
  }

  /// The figure in the extension's status reply, or null.
  @visibleForTesting
  static int? latencyIn(String? reply) {
    if (reply == null || reply.isEmpty) return null;
    try {
      return liveLatencyIn(jsonDecode(reply));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> reconnectDifferently() async {
    // There is one configuration and therefore one node. This becomes real
    // with subscriptions.
    await disconnect();
    await connect();
  }

  /// Whether this platform's tunnel is run by the system rather than by us.
  static bool get isSupported => Platform.isIOS || Platform.isMacOS;

  static Future<Map<String, dynamic>?> liveStatus() async {
    final reply = await _channel.invokeMethod<String>('tunnelStatus');
    return _statusPayload(reply);
  }

  static Future<Map<String, dynamic>?> checkProxy() async {
    final reply = await _channel.invokeMethod<String>('checkProxy');
    return _statusPayload(reply);
  }

  static Future<void> setExtensionLogging(bool on) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('setDiagnostics', on);
    } on Object {
      // Older app hosts still provide the saved log.
    }
  }

  /// The tunnel's own log, fetched from the process that has it.
  ///
  /// The two share no memory, so this is the only way the interface can show
  /// what the handshake did.
  static Future<void> clearExtensionLog() async {
    try {
      await _channel.invokeMethod<void>('clearLog');
    } on Object {
      // An older host may not implement this yet.
    }
  }

  static Future<List<String>> extensionLog() async {
    try {
      final reply = await _channel.invokeMethod<String>('log');
      if (reply == null || reply.isEmpty) return const [];
      return reply.split('\n').where((line) => line.isNotEmpty).toList();
    } on Object {
      // The extension is not running, which is an ordinary state: there is
      // simply nothing to say yet.
      return const [];
    }
  }

  /// Which server and protocol, for the status line. Asked of the core,
  /// which is linked into this process too; the extension is where the tunnel
  /// runs, but reading a configuration does not need it.
  static ({String? endpoint, TunnelProtocol? protocol}) _nodeIn(String config) {
    try {
      final described = CoreLibrary.validate(config);
      return (
        endpoint: described['endpoint'] as String?,
        protocol: TunnelProtocol.fromCore(described),
      );
    } on Object {
      // A core too old to answer, or a configuration it refused — the
      // extension will say which. The line scan is what this always did.
      for (final line in config.split('\n')) {
        if (line.trimLeft().toLowerCase().startsWith('endpoint')) {
          return (
            endpoint: line.split('=').last.trim(),
            protocol: TunnelProtocol.amneziaWg,
          );
        }
      }
      return (endpoint: null, protocol: null);
    }
  }

  @override
  Future<void> dispose() async {
    _finishStart();
    // The tunnel deliberately outlives the app: the system owns it, and
    // closing Caelo is not the same as asking to be exposed.
    await _controller.close();
  }
}
