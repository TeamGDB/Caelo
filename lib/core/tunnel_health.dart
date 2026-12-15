import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'access_network.dart';
import 'diagnostics.dart';
import 'node_chooser.dart';

/// The OS owns the VPN. This is separate evidence that the phone can use
/// it. A single missed probe never releases VPN routes.
enum TrafficState {
  idle,
  checking,
  verified,
  fallback,
  dns,
  noReply,
  unverified,
  offline,
  partial,
}

typedef TrafficReply = ({String stage, String? error, int? http});
typedef TrafficRequest =
    Future<TrafficReply> Function(bool byAddress, bool Function() stale);

class TunnelHealth extends ValueNotifier<TrafficState> {
  TunnelHealth({
    required this.read,
    this.checkProxy,
    this.request = _request,
    this.secondary,
    this.requireTunCounters = false,
    this.periodic = false,
    this.startDelay = const Duration(milliseconds: 600),
  }) : super(TrafficState.idle) {
    NetworkMonitor.instance.addListener(_networkChanged);
  }

  final Future<Map<String, dynamic>?> Function() read;
  final Future<Map<String, dynamic>?> Function()? checkProxy;
  final TrafficRequest request;
  final Future<TrafficReply> Function(bool Function() stale)? secondary;
  final bool requireTunCounters;
  final bool periodic;
  static const addressTarget = 'https://1.1.1.1/cdn-cgi/trace';
  static const secondaryTarget = 'https://www.gstatic.com/generate_204';
  final Duration startDelay;
  bool _active = false;
  int _revision = 0;
  bool _busy = false;
  int _round = 0;
  bool _compared = false;
  Timer? _timer;
  bool get checking => _busy;
  bool get active => _active;
  int get revision => _revision;
  // ValueNotifier coalesces identical consecutive results. A recovery decision
  // needs both rounds, including a second identical failure.
  void Function(TrafficState state)? onResult;

  void watch(bool active) {
    if (_active == active) return;
    _active = active;
    Diagnostics.event('traffic_watch', {'active': active});
    _restart();
  }

  void _networkChanged() {
    if (_active) _restart();
  }

  void _restart() {
    _timer?.cancel();
    _revision++;
    _round = 0;
    _compared = false;
    _busy = false;
    if (!_active) {
      value = TrafficState.idle;
    } else if (NetworkMonitor.instance.current == AccessNetwork.offline) {
      value = TrafficState.offline;
    } else {
      value = TrafficState.checking;
      _timer = Timer(startDelay, () => unawaited(check()));
    }
  }

  Future<void> check({bool manual = false}) async {
    if (!_active ||
        _busy ||
        NetworkMonitor.instance.current == AccessNetwork.offline) {
      return;
    }
    _timer?.cancel();
    _busy = true;
    final revision = _revision;
    final id = Diagnostics.nextId();
    final started = Stopwatch()..start();
    bool stale() => revision != _revision || !_active;
    _round++;
    if (manual) value = TrafficState.checking;
    Diagnostics.event('traffic_start', {
      'id': id,
      'round': _round,
      'manual': manual,
    });
    var state = TrafficState.unverified;
    var cause = 'status_unavailable';
    Map<String, Object?> counters = const {};
    try {
      final before = await read();
      if (stale() || before == null) return;
      if (before['up'] != true) {
        cause = 'tunnel_down';
        return;
      }
      if (before['full_ipv4'] != true) {
        cause = 'no_default_route';
        state = TrafficState.partial;
        return;
      }
      final session = before['since_unix'];
      bool same(Map<String, dynamic>? status) =>
          status != null &&
          status['up'] == true &&
          status['full_ipv4'] == true &&
          status['since_unix'] == session &&
          status['protocol'] == before['protocol'];
      var reached = false;
      var dnsFailure = false;
      var fallbackOnly = false;
      var pathUnavailable = false;
      var previous = before;
      for (final target in [
        'hostname',
        if (secondary != null) 'secondary',
        'ipv4',
      ]) {
        if (stale()) return;
        final byAddress = target == 'ipv4';
        if (byAddress && reached) break;
        final clock = Stopwatch()..start();
        final result = target == 'secondary'
            ? await secondary!(stale)
            : await request(byAddress, stale);
        if (stale()) return;
        final elapsed = clock.elapsedMilliseconds;
        Map<String, Object?> sample = const {};
        if (requireTunCounters && Diagnostics.enabled) {
          final checkpoint = await read();
          if (stale() || !same(checkpoint)) {
            cause = 'session_changed';
            return;
          }
          sample = _delta(previous, checkpoint!);
          previous = checkpoint;
        }
        Diagnostics.event('traffic_request', {
          'id': id,
          'target': target,
          'stage': result.stage,
          'result': result.error ?? 'ok',
          'http': result.http,
          'ms': elapsed,
          ...sample,
        });
        if (result.stage == 'vpn') {
          pathUnavailable = true;
          break;
        }
        if (result.error == null &&
            result.stage == 'complete' &&
            result.http != null &&
            result.http! >= 200 &&
            result.http! < 300) {
          reached = true;
          fallbackOnly = byAddress;
          if (!byAddress) dnsFailure = false;
          if (target == 'hostname' && secondary != null) continue;
          break;
        }
        if (!byAddress && !reached) {
          dnsFailure =
              (target == 'hostname' || dnsFailure) && result.stage == 'dns';
          final checkpoint = sample.isNotEmpty ? previous : await read();
          if (stale() || !same(checkpoint)) {
            cause = 'session_changed';
            return;
          }
          // Sample the failed request before a successful fallback can
          // add bytes to the counters and obscure a gap in either direction.
          Diagnostics.event('traffic_before_fallback', {
            'id': id,
            'stage': result.stage,
            ..._delta(before, checkpoint!),
          });
        }
      }
      if (stale()) return;
      final after = await read();
      if (stale() || !same(after)) {
        cause = 'session_changed';
        return;
      }
      counters = _delta(before, after!);
      if (pathUnavailable) {
        cause = 'vpn_network_unavailable';
        return;
      }
      final flows =
          (counters['tx_delta'] as int? ?? 0) > 0 &&
          (counters['rx_delta'] as int? ?? 0) > 0 &&
          (!requireTunCounters ||
              before['protocol'] != 'VLESS' ||
              ((counters['tun_tx'] as int? ?? 0) > 0 &&
                  (counters['tun_rx'] as int? ?? 0) > 0));
      if (!reached) {
        state = TrafficState.noReply;
        cause = flows
            ? 'https_unavailable'
            : (counters['tx_delta'] as int? ?? 0) > 0
            ? 'no_return_traffic'
            : 'no_tunnel_activity';
      } else if (!flows) {
        cause = 'path_unconfirmed';
      } else if (dnsFailure) {
        state = TrafficState.dns;
        cause = 'hostname_lookup_failed';
      } else if (fallbackOnly) {
        state = TrafficState.fallback;
        cause = 'only_ip_responded';
      } else {
        state = TrafficState.verified;
        cause = 'https_and_counters';
      }
      if (state == TrafficState.noReply &&
          (counters['to_engine'] as int? ?? 0) > 0 &&
          (counters['tx_delta'] as int? ?? 0) == 0) {
        cause = 'tun_without_upstream';
      }
      // Only after taking the phone's counters, and on the same live Xray
      // instance. The control exchange cannot make the phone look online.
      final check = checkProxy;
      if (check != null &&
          Diagnostics.enabled &&
          (!_compared || manual) &&
          before['protocol'] == 'VLESS' &&
          state != TrafficState.verified) {
        _compared = true;
        try {
          final proof = await check();
          if (stale() || !Diagnostics.enabled) return;
          final end = await read();
          if (stale() || !same(end)) return;
          final control = _delta(after, end!);
          final result = proof?['result'] ?? 'unavailable';
          Diagnostics.event('proxy_control', {
            'id': id,
            'result': result,
            'stage': proof?['stage'],
            'ms': proof?['elapsed_ms'],
            'http': proof?['http'],
            ...control,
          });
          if (state == TrafficState.noReply) {
            if (result == 'ok') {
              cause = 'proxy_ok_device_failed';
            } else if (result != 'unavailable' && result != 'cancelled') {
              cause = 'proxy_and_device_failed';
            }
          }
        } on Object catch (error) {
          if (!stale()) {
            Diagnostics.event('proxy_control', {
              'id': id,
              'result': Diagnostics.reason(error),
            });
          }
        }
      }
    } on Object catch (error) {
      cause = Diagnostics.reason(error);
    } finally {
      if (!stale()) {
        Diagnostics.event('traffic_end', {
          'id': id,
          'state': state.name,
          'reason': cause,
          'elapsed_ms': started.elapsedMilliseconds,
          ...counters,
        });
        _busy = false;
        value = state;
        if (!stale()) onResult?.call(state);
        // A second pass catches paths that only carry startup packets.
        // No periodic requests when hidden. Diagnostics adds sparse samples.
        if (state != TrafficState.partial &&
            !stale() &&
            (periodic ||
                _round == 1 ||
                Diagnostics.enabled ||
                (state != TrafficState.verified && _round < 4))) {
          final delay =
              _round == 1 || (state != TrafficState.verified && _round < 4)
              ? const Duration(seconds: 12)
              : const Duration(seconds: 60);
          _timer = Timer(delay, () => unawaited(check()));
        }
      } else {
        Diagnostics.event('traffic_cancelled', {'id': id});
      }
    }
  }

  static Map<String, Object?> _delta(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) {
    int? count(Map<String, dynamic> state, String key) {
      final details = state['diagnostics'];
      final values = details is Map ? details['counters'] : null;
      final n = values is Map ? values[key] : null;
      return n is num ? n.toInt() : null;
    }

    int? diff(String key) {
      final a = count(before, key), b = count(after, key);
      return a != null && b != null && b >= a ? b - a : null;
    }

    return {
      'protocol': after['protocol'],
      'variant': after['variant'],
      'profile': after['mask_profile'] ?? 'off',
      'since': after['since_unix'],
      'last_reply': after['handshake_unix'],
      'tx_delta': diff('tx_bytes') ?? diff('outbound_uplink_bytes'),
      'rx_delta': diff('rx_bytes') ?? diff('outbound_downlink_bytes'),
      'from_phone': diff('guard_host_read_packets'),
      'to_engine': diff('guard_engine_write_packets'),
      'from_engine': diff('guard_engine_read_packets'),
      'to_phone': diff('guard_host_write_packets'),
      'dropped': diff('guard_dropped_packets'),
      'pressure': diff('guard_write_pressure_events'),
      'ipv6_filtered': diff('guard_ipv6_filtered_packets'),
      'to_peer': diff('guard_peer_packets'),
      'tcp_starts': diff('guard_tcp_starts'),
      'udp_packets': diff('guard_udp_packets'),
      'tun_tx': diff('tun_uplink_bytes'),
      'tun_rx': diff('tun_downlink_bytes'),
      'dial': diff('peer_tcp_attempts'),
      'tcp_ok': diff('peer_tcp_connected'),
      'tcp_failed': diff('peer_tcp_failed'),
      'socket_write': diff('peer_first_write'),
      'socket_read': diff('peer_first_read'),
      'socket_read_failed': diff('peer_read_failed'),
      'socket_write_failed': diff('peer_write_failed'),
      'peer_tx': diff('peer_tx_bytes'),
      'peer_rx': diff('peer_rx_bytes'),
      'peer_closed': diff('peer_closed'),
      'peer_eof': diff('peer_eof'),
      'peer_errors': diff('peer_io_errors'),
    };
  }

  /// iOS uses the system routes. Android supplies a Network-bound request.
  static Future<TrafficReply> _request(
    bool byAddress,
    bool Function() stale,
  ) async {
    final uri = Uri.parse(byAddress ? addressTarget : NodeChooser.probeUrl);
    const timeout = Duration(seconds: 6);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final clock = Stopwatch()..start();
    Duration left() {
      if (stale()) throw StateError('cancelled');
      final d = timeout - clock.elapsed;
      if (d <= Duration.zero) throw TimeoutException('deadline');
      return d;
    }

    var stage = 'dns';
    int? code;
    Socket? socket;
    try {
      final ip = byAddress
          ? InternetAddress(uri.host)
          : (await InternetAddress.lookup(
              uri.host,
              type: InternetAddressType.IPv4,
            ).timeout(left())).first;
      stage = 'tcp';
      socket = await Socket.connect(ip, uri.port, timeout: left());
      stage = 'tls';
      final secure = await SecureSocket.secure(
        socket,
        host: uri.host,
      ).timeout(left());
      socket = secure;
      client.connectionFactory = (url, proxy, port) async =>
          ConnectionTask.fromSocket<Socket>(
            Future.value(secure),
            secure.destroy,
          );
      stage = 'http';
      final req = await client.getUrl(uri).timeout(left());
      req.followRedirects = false;
      final response = await req.close().timeout(left());
      code = response.statusCode;
      if (code < 200 || code >= 300) {
        return (stage: stage, error: 'http_status', http: code);
      }
      stage = 'body';
      final bytes = await response
          .fold<int>(0, (n, b) => n + b.length)
          .timeout(left());
      return (
        stage: 'complete',
        error: bytes == 0 ? 'empty_body' : null,
        http: code,
      );
    } on Object catch (error) {
      return (stage: stage, error: Diagnostics.reason(error), http: code);
    } finally {
      client.close(force: true);
      socket?.destroy();
    }
  }

  @override
  void dispose() {
    _active = false;
    _revision++;
    _timer?.cancel();
    NetworkMonitor.instance.removeListener(_networkChanged);
    super.dispose();
  }
}
