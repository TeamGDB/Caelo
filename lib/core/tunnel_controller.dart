import 'dart:async';

import 'package:flutter/widgets.dart';

import 'access_network.dart';
import 'config_store.dart';
import 'diagnostics.dart';
import 'tunnel.dart';
import 'tunnel_health.dart';

enum ReconnectReason { serverRemoved, fasterServer, requested }

/// A pinned server may try its first profile directly in the system VPN.
/// Keep its remaining candidates local to this one press.
typedef LiveProfileTrial = ({
  String config,
  bool extended,
  Future<void> Function() remember,
  Future<PreparedConnection> Function() remaining,
});

/// What deciding where to connect came to.
@immutable
class PreparedConnection {
  /// A candidate is now the active configuration. [id] names it so a retry can
  /// skip it, and [retryable] says whether another candidate may be tried if
  /// this one does not come up — true for an automatic choice, false for a
  /// server somebody picked by hand.
  const PreparedConnection.ready(
    String this.id, {
    this.retryable = false,
    this.latencyMs,
    this.live,
  }) : failure = null;

  const PreparedConnection.failed(TunnelFailure this.failure)
    : live = null,
      id = null,
      retryable = false,
      latencyMs = null;

  /// The attempt was abandoned before anything was chosen, and there is
  /// nothing to say about it.
  const PreparedConnection.cancelled()
    : live = null,
      id = null,
      failure = null,
      retryable = false,
      latencyMs = null;

  final String? id;
  final LiveProfileTrial? live;
  final bool retryable;
  final TunnelFailure? failure;

  /// What the probe that chose it measured, if one did.
  final int? latencyMs;
}

/// Makes the next candidate the active configuration.
///
/// [tried] names what has already been attempted in this connection, so a
/// retry moves on rather than going round again. [cancelled] turns true when
/// the person pressed the button again; long work should look at it and stop.
typedef PrepareConnection =
    Future<PreparedConnection> Function(
      Set<String> tried,
      bool Function() cancelled,
    );

typedef PrepareAlternative =
    Future<PreparedConnection?> Function(
      String currentId,
      bool Function() cancelled,
    );

/// Holds the latest [TunnelStatus] and forwards user intent to the core.
///
/// The decision about *where* to connect is handed to [PrepareConnection],
/// which runs right before every connection: whatever the screen shows as the
/// choice and whatever the tunnel dials are then decided in one place, at one
/// moment, and cannot drift apart.
class TunnelController extends ValueNotifier<TunnelStatus> {
  TunnelController(
    TunnelClient client, {
    Future<bool> Function()? isConfigured,
    PrepareConnection? prepare,
    this.alternative,
    this.automaticSelected,
    this.settleAfterDisconnect,
    this.maxAttempts = 3,
    this.health,
    this.livePingInterval = const Duration(seconds: 2),
  }) : _client = client,
       _isConfigured = isConfigured ?? _configurationExists,
       _prepare = prepare,
       super(client.current) {
    // Subscribing to a broadcast stream attaches synchronously, so nothing the
    // core reports between construction and this line can slip past.
    _subscription = _client.changes.listen(_onClientStatus);
    health?.onResult = _onTraffic;
    addListener(_syncLivePing);
    _syncLivePing();
    unawaited(refreshConfiguration());
  }

  /// The round trip to the server while connected, as the tunnel measures it
  /// from the traffic it carries (#156); null when there is none, in which
  /// case the screen shows [TunnelStatus.pingMs], the probe's figure.
  ///
  /// Separate from [value] on purpose. Whatever listens to the status reacts
  /// to it — remembers the server, restarts watchdogs — and a figure that
  /// changes every two seconds must not set any of that off.
  final ValueNotifier<int?> livePingMs = ValueNotifier<int?>(null);

  /// How often [livePingMs] is asked for.
  final Duration livePingInterval;

  /// Whether the app is in front. The figure is only asked for then: nobody
  /// is looking otherwise, and a phone should be left to sleep.
  bool get foreground => _foreground;
  bool _foreground = true;
  set foreground(bool value) {
    if (value == _foreground) return;
    _foreground = value;
    _syncLivePing();
  }

  Timer? _livePingTimer;
  bool _askingLatency = false;

  void _syncLivePing() {
    final wanted = value.phase == TunnelPhase.connected && _foreground;
    health?.watch(wanted);
    if (!wanted) {
      _livePingTimer?.cancel();
      _livePingTimer = null;
      // Down, or on its way to another server: the old figure says nothing
      // about the next one.
      if (value.phase != TunnelPhase.connected) livePingMs.value = null;
      return;
    }
    if (_livePingTimer != null) return;
    _livePingTimer = Timer.periodic(livePingInterval, (_) => askLatency());
    unawaited(askLatency());
  }

  /// One look. Public so a test can drive it without waiting.
  Future<void> askLatency() async {
    if (_askingLatency) return;
    _askingLatency = true;
    try {
      int? latency;
      try {
        latency = await _client.latency();
      } on Object {
        latency = null;
      }
      // The answer may arrive after the tunnel went down or moved.
      if (value.phase != TunnelPhase.connected || _livePingTimer == null) {
        return;
      }
      // No figure keeps the last one: a quiet moment is not a reason to
      // fall back to an older, worse measurement.
      if (latency != null && latency > 0) livePingMs.value = latency;
    } finally {
      _askingLatency = false;
    }
  }

  final TunnelClient _client;
  final Future<bool> Function() _isConfigured;
  final PrepareConnection? _prepare;
  final PrepareAlternative? alternative;
  final bool Function()? automaticSelected;
  final Future<void> Function()? settleAfterDisconnect;

  /// How many candidates one press of the button may go through.
  final int maxAttempts;
  final TunnelHealth? health;

  late final StreamSubscription<TunnelStatus> _subscription;

  bool _hasConfiguration = false;

  /// Bumped by every press. An attempt that sees a different number has been
  /// superseded and stops touching state.
  int _attempt = 0;

  /// True while a candidate is being chosen, or between a failed candidate and
  /// the next one. The client's own "failed" and "disconnected" are not the
  /// outcome during that time and are not shown.
  bool _choosing = false;

  /// What the probe measured for the node in use. Shown until the tunnel
  /// reports a figure of its own.
  int? _preparedLatencyMs;

  /// The candidate the current connection went through.
  String? _connectedId;
  bool _automatic = false;
  int _trafficRevision = -1;
  int _misses = 0;
  int _successes = 0;
  int _recoveries = 0;
  final _retired = <String>{};

  bool get _mayRecover =>
      _automatic &&
      (automaticSelected?.call() ?? true) &&
      _prepare != null &&
      _connectedId != null;

  void _onTraffic(TrafficState state) {
    if (value.phase != TunnelPhase.connected || _choosing) return;
    if (_trafficRevision != health!.revision) {
      _trafficRevision = health!.revision;
      _misses = _successes = 0;
    }
    if (state == TrafficState.verified) {
      _misses = 0;
      if (++_successes >= 2) _clearRecovery();
      return;
    }
    _successes = 0;
    if (state != TrafficState.noReply &&
        state != TrafficState.dns &&
        !(health!.secondary != null && state == TrafficState.fallback)) {
      _misses = 0;
      return;
    }
    if (++_misses >= 2 && _mayRecover && _recoveries < maxAttempts) {
      unawaited(_recover());
    }
  }

  void _clearRecovery() {
    _recoveries = 0;
    _retired.clear();
  }

  // Only an automatic session can move. A second device using the same
  // peer credentials would displace the current one, so release it first.
  Future<void> _recover() async {
    final id = _connectedId!;
    final attempt = ++_attempt;
    final tryProfile = _retired.add(id);
    _recoveries++;
    _misses = _successes = 0;
    _choosing = true;
    value = const TunnelStatus(phase: TunnelPhase.connecting);
    Diagnostics.event('reconnect_request', {
      'reason': 'connectionLost',
      'attempt': _recoveries,
      'try_profile': tryProfile && alternative != null,
    });
    try {
      await _client.disconnect();
      if (_attempt != attempt) return;
      await settleAfterDisconnect?.call();
      if (_attempt != attempt) return;
      if (!_mayRecover ||
          NetworkMonitor.instance.current == AccessNetwork.offline) {
        _choosing = false;
        value = const TunnelStatus.disconnected();
        return;
      }
      await _connect(skip: {..._retired}, retryProfile: tryProfile ? id : null);
    } on Object catch (error) {
      if (_attempt != attempt) return;
      _choosing = false;
      Diagnostics.record('recovery failed', error: error);
      value = const TunnelStatus(
        phase: TunnelPhase.failed,
        failure: TunnelFailure.connectionLost,
      );
    }
  }

  void _onClientStatus(TunnelStatus status) {
    Diagnostics.event('client_state', {
      'phase': status.phase.name,
      'protocol': status.protocol?.name,
      'failure': status.failure?.name,
    });
    // The server stopped answering under a live tunnel (#118). Move to
    // another rather than leave the person on a dead connection, and skip
    // the one that just died.
    if (status.failure == TunnelFailure.connectionLost &&
        !_choosing &&
        _mayRecover &&
        _recoveries < maxAttempts &&
        value.phase == TunnelPhase.connected &&
        NetworkMonitor.instance.current != AccessNetwork.offline) {
      unawaited(_recover());
      return;
    }
    if (_choosing &&
        (status.phase == TunnelPhase.disconnecting ||
            status.phase == TunnelPhase.failed ||
            status.phase == TunnelPhase.disconnected)) {
      return;
    }
    if (status.phase == TunnelPhase.connected && status.pingMs == null) {
      value = TunnelStatus(
        phase: status.phase,
        node: status.node,
        protocol: status.protocol,
        pingMs: _preparedLatencyMs,
      );
      return;
    }
    value = status;
  }

  /// Whether "connected" means the whole machine or only this process.
  bool get coversWholeMachine => _client.coversWholeMachine;

  /// Whether there is anything to connect with.
  bool get hasConfiguration => _hasConfiguration;

  /// Re-reads whether a configuration exists. Called at startup and whenever
  /// the user comes back from a screen that could have changed it.
  Future<void> refreshConfiguration() async {
    final found = await _isConfigured().catchError((_) => false);
    if (found == _hasConfiguration) return;

    _hasConfiguration = found;
    notifyListeners();
  }

  static Future<bool> _configurationExists() async =>
      await ConfigStore.read() != null;

  /// The single action the main screen offers.
  ///
  /// Up or on its way up: take it down — mid-connect that reads as "stop
  /// trying". Down or failed: bring it up. While it is going down the button
  /// does nothing (#11): the teardown is seconds at most, and a press that
  /// queued a reconnect behind it would surprise whoever pressed it to make
  /// sure it was off.
  Future<void> toggle() {
    switch (value.phase) {
      case TunnelPhase.connected:
        return _client.disconnect();
      case TunnelPhase.connecting:
        if (_choosing) {
          _attempt++;
          _choosing = false;
          value = const TunnelStatus.disconnected();
          return Future.value();
        }
        _attempt++;
        return _client.disconnect();
      case TunnelPhase.disconnecting:
        return Future.value();
      case TunnelPhase.disconnected:
        return _connect();
      case TunnelPhase.failed:
        if (value.failure == TunnelFailure.packetTransportStopped) {
          return _client.disconnect();
        }
        return _connect();
    }
  }

  Future<void> _connect({
    Set<String> skip = const {},
    String? retryProfile,
  }) async {
    if (skip.isEmpty) _clearRecovery();
    Diagnostics.beginConnection(recovery: skip.isNotEmpty);
    final prepare = _prepare;
    if (prepare == null) return _client.connect();

    final attempt = ++_attempt;
    bool cancelled() => attempt != _attempt;

    _choosing = true;
    _preparedLatencyMs = null;
    value = const TunnelStatus(phase: TunnelPhase.connecting);
    final tried = <String>{...skip};
    Future<PreparedConnection> Function()? remaining;

    try {
      for (var round = 0; round < maxAttempts; round++) {
        final PreparedConnection prepared;
        try {
          PreparedConnection? retry;
          if (round == 0 && retryProfile != null && alternative != null) {
            retry = await alternative!(retryProfile, cancelled);
            if (cancelled()) return;
          }
          if (skip.isNotEmpty && !(automaticSelected?.call() ?? true)) {
            value = const TunnelStatus.disconnected();
            return;
          }
          prepared =
              retry ?? await (remaining?.call() ?? prepare(tried, cancelled));
          remaining = null;
        } on Object catch (error) {
          if (cancelled()) return;
          Diagnostics.event('selection_failed', {
            'reason': Diagnostics.reason(error),
            'round': round + 1,
          });
          value = const TunnelStatus(phase: TunnelPhase.failed);
          return;
        }
        if (cancelled()) return;

        if (prepared.failure case final failure?) {
          Diagnostics.event('selection_failed', {
            'reason': failure.name,
            'round': round + 1,
          });
          // Nothing was chosen this round. If an earlier candidate came up
          // and failed, that is the more truthful thing to report.
          value = TunnelStatus(
            phase: TunnelPhase.failed,
            failure: tried.length <= skip.length
                ? failure
                : _client.current.failure,
          );
          return;
        }
        final id = prepared.id;
        if (id == null) {
          value = const TunnelStatus.disconnected();
          return;
        }

        tried.add(id);
        _connectedId = id;
        _automatic = prepared.retryable;
        Diagnostics.event('server_selected', {
          'round': round + 1,
          'automatic': prepared.retryable,
          'rtt_ms': prepared.latencyMs,
        });
        _preparedLatencyMs = prepared.latencyMs;
        _choosing = false;
        final live = prepared.live;
        if (live != null && _client is LiveProfileClient) {
          await (_client as LiveProfileClient).connectProfile(
            live.config,
            extended: live.extended,
          );
          if (cancelled()) return;
          if (_client.current.phase == TunnelPhase.connected) {
            try {
              await live.remember();
            } on Object {
              Diagnostics.event('profile_save_failed');
            }
            if (cancelled()) return;
          } else if (_client.current.failure ==
              TunnelFailure.startupUnconfirmed) {
            remaining = live.remaining;
          }
        } else {
          await _client.connect();
        }
        if (cancelled()) return;

        final outcome = _client.current.phase;
        if (outcome != TunnelPhase.failed) {
          // The client's last event may still be on its way through the
          // stream; what it reports now is the outcome.
          _onClientStatus(_client.current);
          return;
        }
        if (_client.current.failure == TunnelFailure.splitRoutes ||
            (!prepared.retryable && remaining == null) ||
            round == maxAttempts - 1) {
          value = _client.current;
          return;
        }
        _choosing = true;
        value = const TunnelStatus(phase: TunnelPhase.connecting);
        // Android can report the old VPN disappearing after disconnect
        // returns. Let that transition finish before the next candidate
        // captures its network revision, including after an AWG timeout.
        final settle = settleAfterDisconnect;
        if (settle != null) {
          Diagnostics.event('retry_wait', {'round': round + 1});
          await settle();
          if (cancelled()) return;
          if (prepared.retryable && !(automaticSelected?.call() ?? true)) {
            value = const TunnelStatus.disconnected();
            return;
          }
        }
      }
    } finally {
      if (attempt == _attempt) _choosing = false;
    }
  }

  Future<void> reconnectDifferently() => _client.reconnectDifferently();

  /// Back to "Connect" after a failure, when the person has changed what they
  /// are connecting to: the note was about the server that failed (#125).
  void dismissFailure() {
    if (value.phase == TunnelPhase.failed &&
        value.failure != TunnelFailure.packetTransportStopped) {
      value = const TunnelStatus.disconnected();
    }
  }

  /// Takes the tunnel down and brings it up again, choosing afresh. For when
  /// the server it was using went away (#111). Does nothing unless connected:
  /// an attempt in flight will choose from the current list anyway, and a
  /// tunnel that is down was not asked to come up.
  Future<void> reconnect({
    ReconnectReason reason = ReconnectReason.requested,
  }) async {
    if (value.phase != TunnelPhase.connected) return;
    if (reason != ReconnectReason.requested && !_mayRecover) return;
    Diagnostics.event('reconnect_request', {'reason': reason.name});
    await _client.disconnect();
    await _connect();
  }

  @override
  void dispose() {
    _attempt++;
    _livePingTimer?.cancel();
    _livePingTimer = null;
    removeListener(_syncLivePing);
    health?.dispose();
    livePingMs.dispose();
    unawaited(_subscription.cancel());
    unawaited(_client.dispose());
    super.dispose();
  }
}

/// Makes the [TunnelController] reachable from the widget tree.
class TunnelScope extends InheritedNotifier<TunnelController> {
  const TunnelScope({
    required TunnelController super.notifier,
    required super.child,
    super.key,
  });

  static TunnelController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TunnelScope>();
    assert(scope != null, 'No TunnelScope above this widget');
    return scope!.notifier!;
  }
}
