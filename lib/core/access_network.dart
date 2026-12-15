import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Only the type of the current path. No Wi-Fi name, address or carrier ID.
enum AccessNetwork { unknown, wifi, mobile, offline }

class NetworkMonitor extends ChangeNotifier {
  static final instance = NetworkMonitor();
  static const _events = EventChannel('team.gdb.caelo/network');
  StreamSubscription<dynamic>? _subscription;
  AccessNetwork _current = AccessNetwork.unknown;
  int _revision = 0;

  AccessNetwork get current => _current;
  int get revision => _revision;

  void start() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    _subscription ??= _events.receiveBroadcastStream().listen(
      (event) => update(switch (event) {
        'wifi' => AccessNetwork.wifi,
        'mobile' => AccessNetwork.mobile,
        'offline' => AccessNetwork.offline,
        _ => AccessNetwork.unknown,
      }),
      onError: (Object _) => update(AccessNetwork.unknown),
    );
  }

  void update(AccessNetwork next) {
    if (next == _current) return;
    _current = next;
    _revision++;
    notifyListeners();
  }

  /// Android can report the old VPN path as lost after the stop command
  /// returns. Take the next probe's revision only after callbacks settle.
  /// Leave real network changes visible to every other listener.
  Future<void> settleAfterVpnStop() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final before = _revision;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (_revision == before && _current != AccessNetwork.offline) return;
    }
  }

  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }
}
