import 'dart:async';
import 'dart:io';

import 'build_info.dart';
import 'diagnostics.dart';
import 'node_chooser.dart';
import 'tunnel_health.dart';

/// Device requests through the active desktop routes. A captive portal,
/// redirect, HTTP denial or empty success page cannot confirm connectivity.
class Reachability {
  Reachability({
    this.url = NodeChooser.probeUrl,
    this.timeout = const Duration(seconds: 8),
    this.interval = const Duration(seconds: 20),
    Future<bool> Function()? check,
  }) : _check = check;

  final String url;
  final Duration timeout;
  final Duration interval;
  final Future<bool> Function()? _check;

  Future<bool> check() async {
    if (_check case final custom?) return custom();
    final responses = await Future.wait([
      _test(Uri.parse(url), false),
      if (url == NodeChooser.probeUrl)
        _test(Uri.parse(TunnelHealth.secondaryTarget), true),
    ]);
    return responses.any((ok) => ok);
  }

  Future<bool> _test(Uri target, bool secondary) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final clock = Stopwatch()..start();
    var stage = 'dns';
    var reason = 'failed';
    int? code;
    Future<bool> run() async {
      await InternetAddress.lookup(target.host, type: InternetAddressType.IPv4);
      stage = 'tcp';
      final request = await client.getUrl(target);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'Caelo/$appVersion');
      stage = 'http';
      final response = await request.close();
      code = response.statusCode;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        reason = 'http_status';
        return false;
      }
      stage = 'body';
      var length = 0;
      await for (final bytes in response) {
        length += bytes.length;
        if (length > 4096) {
          reason = 'invalid_body';
          return false;
        }
      }
      if (secondary ? code != 204 : length == 0) {
        reason = 'invalid_body';
        return false;
      }
      stage = 'complete';
      reason = 'ok';
      return true;
    }

    try {
      return await run().timeout(timeout);
    } on Object catch (error) {
      if (error is TlsException) stage = 'tls';
      reason = Diagnostics.reason(error);
      return false;
    } finally {
      client.close(force: true);
      Diagnostics.event('traffic_request', {
        'stage': stage,
        'target': secondary ? 'secondary' : 'hostname',
        'http': code,
        'result': reason,
        'ms': clock.elapsedMilliseconds,
      });
    }
  }
}
