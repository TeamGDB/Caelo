import 'access_network.dart';
import 'diagnostics.dart';

/// One local profile attempt. Only bounded metadata crosses into the log.
/// Callers keep credentials, destinations and HTTP bodies in their own scope.
class ProbeTrace {
  ProbeTrace(
    String server,
    String protocol,
    String mode,
    String profile,
    int index,
    int total,
    int requiredChecks,
  ) : _fields = {
        'id': Diagnostics.nextId(),
        'session': Diagnostics.session,
        'network': NetworkMonitor.instance.current.name,
        'server': Diagnostics.nodeLabel(server),
        'protocol': Diagnostics.nodeLabel(
          protocol.replaceAll('·', '-').replaceAll('/', '-'),
        ),
        'mode': mode,
        'profile': profile,
        'attempt': '$index/$total',
        'required': requiredChecks,
      } {
    Diagnostics.event('probe_start', _fields);
  }

  final _clock = Stopwatch()..start();
  final Map<String, Object?> _fields;
  int _completed = 0;
  bool _ended = false;

  void progress(int count) {
    if (_ended || count <= _completed) return;
    _completed = count;
    Diagnostics.event('probe_progress', {
      'id': _fields['id'],
      'session': _fields['session'],
      'replies': count,
      'ms': _clock.elapsedMilliseconds,
    });
  }

  void end(String result, {Map<String, dynamic>? reply, Object? error}) {
    if (_ended) return;
    _ended = true;
    final code = RegExp(
      r'^\d{3}\b',
    ).firstMatch(reply?['status']?.toString() ?? '')?.group(0);
    final checks = reply?['stability_checks'];
    Diagnostics.event('probe_end', {
      ..._fields,
      'result': result,
      if (error != null) 'reason': Diagnostics.reason(error),
      'ms': _clock.elapsedMilliseconds,
      'http': code,
      'replies': checks is num
          ? checks
          : _completed > 0
          ? _completed
          : code?.startsWith('2') == true
          ? 1
          : 0,
      if (reply?['elapsed_ms'] is num) 'first_ms': reply?['elapsed_ms'],
      if (reply?['latency_ms'] is num) 'rtt_ms': reply?['latency_ms'],
    });
  }
}
