import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import 'access_network.dart';
import 'config_store.dart';
import 'diagnostics.dart';
import 'tunnel.dart';
import 'tunnel_controller.dart';
import 'ffi/core_library.dart';
import 'mask_picker.dart';
import 'masking.dart';
import 'node_chooser.dart';
import 'settings_store.dart';
import 'subscription.dart';
import 'subscription_fetcher.dart';
import 'subscription_store.dart';

/// Why a listed server cannot be used (#126).
enum UnavailableReason {
  /// The subscription marked it as under maintenance.
  maintenance,

  /// The subscription offers it and would not issue keys for it.
  notIssued,
}

@immutable
class ServerOption {
  const ServerOption({
    required this.id,
    required this.name,
    required this.description,
    required this.flag,
    this.protocol = '',
    this.latencyMs,
    this.configId,
    this.subscriptionId,
    this.nodeId,
    this.serverId,
    this.available = true,
    this.automatic = false,
    this.unreachable = false,
    this.reason,
  });

  /// The entry that stands for "pick one that works". Not a server: it has no
  /// configuration, and its name and description are the interface's to say.
  const ServerOption.automatic()
    : id = automaticId,
      name = '',
      description = '',
      flag = '⚡️',
      protocol = '',
      latencyMs = null,
      configId = null,
      subscriptionId = null,
      nodeId = null,
      serverId = null,
      available = true,
      automatic = true,
      unreachable = false,
      reason = null;

  static const automaticId = 'auto';

  final String id;
  final String name;
  final String description;
  final String flag;

  /// The badge beside the latency: `AWG`, `VLESS · Vision` (#174). Its own
  /// element rather than part of [name], so that two connections to one
  /// server read as one name with two badges. Empty when there is nothing to
  /// say — the automatic entry, a configuration the core could not read.
  final String protocol;

  /// [protocol] for a node, from what the subscription and the core said.
  static String protocolOf(String protocol, String variant) {
    if (protocol == amneziaWgProtocol) return 'AWG';
    final name = protocol.toUpperCase();
    if (variant == 'vless-tls-vision') return '$name · Vision/TLS';
    if (variant == 'vless-tls-xhttp') return '$name · XHTTP/TLS';
    if (variant.endsWith('-vision')) return '$name · Vision';
    if (variant.endsWith('-xhttp')) return '$name · XHTTP';
    return name;
  }

  final int? latencyMs;
  final String? configId;
  final String? subscriptionId;
  final String? nodeId;

  /// Set when the subscription offers this server but has no keys for it yet.
  /// Choosing it asks for them; until then there is nothing to connect with and
  /// nothing to measure.
  final String? serverId;

  final bool available;

  /// Whether this is the automatic entry rather than a server.
  final bool automatic;

  /// Measured, and nothing came back. A result, as much as a latency is.
  final bool unreachable;

  /// Set when [available] is false, to say why in the list.
  final UnavailableReason? reason;

  /// Whether the last measurement reached a verdict either way.
  bool get measured => latencyMs != null || unreachable;

  /// Whether this can be dialled as it stands.
  bool get connectable =>
      !automatic &&
      available &&
      !needsKeys &&
      (configId != null || nodeId != null);

  /// Whether picking this costs a round trip to the subscription.
  bool get needsKeys => nodeId == null && serverId != null;

  ServerOption withLatency(int latencyMs) => _measured(latencyMs, false);

  ServerOption withUnreachable() => _measured(null, true);

  ServerOption _measured(int? latencyMs, bool unreachable) => ServerOption(
    id: id,
    name: name,
    description: description,
    flag: flag,
    protocol: protocol,
    latencyMs: latencyMs,
    configId: configId,
    subscriptionId: subscriptionId,
    nodeId: nodeId,
    serverId: serverId,
    available: available,
    automatic: automatic,
    unreachable: unreachable,
    reason: reason,
  );
}

/// Something about a subscription the server list cannot say by itself.
@immutable
class SubscriptionNote {
  /// The server answered with a subscription that has nothing in it.
  const SubscriptionNote.empty({this.title = ''})
    : empty = true,
      skipped = const [];

  /// The subscription has nodes this build cannot run; [skipped] says why,
  /// one reason per node.
  const SubscriptionNote.skipped(this.skipped, {this.title = ''})
    : empty = false;

  final bool empty;

  /// The subscription's name, when it has one to give.
  final String title;
  final List<String> skipped;

  /// The reasons, each once: "vmess", "vless: transport ws not supported".
  String get reasons => skipped.toSet().join('; ');
}

/// The server list Home consumes, independent of where its nodes are stored.
abstract interface class ServerCatalog {
  Future<List<ServerOption>> load();

  /// A latency through the server, or null if it carried nothing.
  Future<int?> measureLatency(ServerOption server);

  /// Makes [server] the configuration the tunnel will dial, without pinning
  /// it and without adding anything to the person's own configurations.
  Future<void> activate(ServerOption server);
}

abstract interface class MaskingCatalog implements ServerCatalog {
  Future<ServerProfiles> profilesFor(ServerOption server);

  @override
  Future<int?> measureLatency(
    ServerOption server, {
    MaskSearch search = MaskSearch.single,
    MaskProfile? exact,
    bool Function()? cancelled,
    void Function(MaskAttempt)? onAttempt,
  });
}

class SubscriptionServerCatalog implements MaskingCatalog {
  SubscriptionServerCatalog({
    Future<List<Subscription>> Function()? loadSubscriptions,
    Future<List<StoredConfig>> Function()? loadConfigurations,
    Future<Map<String, dynamic>> Function(String)? probeConfiguration,
    MaskStabilityProbe? verifyConfiguration,
    MaskPicker? maskPicker,
    Future<String> Function(StoredConfig)? protocolOfConfiguration,
  }) : _loadSubscriptions = loadSubscriptions ?? SubscriptionStore.all,
       _loadConfigurations = loadConfigurations ?? ConfigStore.list,
       _probeConfiguration = probeConfiguration ?? _probe,
       _verifyConfiguration =
           verifyConfiguration ?? NodeChooser.verifyStability,
       _maskPicker = maskPicker ?? MaskPicker.local,
       _protocolOfConfiguration = protocolOfConfiguration ?? _protocolOfStored;

  final Future<List<Subscription>> Function() _loadSubscriptions;
  final Future<List<StoredConfig>> Function() _loadConfigurations;
  final Future<Map<String, dynamic>> Function(String) _probeConfiguration;
  final MaskStabilityProbe _verifyConfiguration;
  final MaskPicker _maskPicker;
  final Future<String> Function(StoredConfig) _protocolOfConfiguration;

  /// Every configuration a row stands for, by row id. Usually one; a
  /// backend that issued a server twice gives two, and one of them may have
  /// no peer behind it (#129).
  final Map<String, List<String>> _endpoints = {};

  /// The configuration of a row that last carried traffic.
  final Map<String, String> _working = {};

  // Only the most recent explicit profile test may replace a preflight.
  // Never reuse a background ping, or skip the system tunnel's own check.
  ({
    String server,
    Digest endpoint,
    int network,
    int revision,
    MaskAttempt attempt,
    int latency,
    Stopwatch age,
  })?
  _tested;

  Future<(int, MaskAttempt)?> _takeTest(ServerOption server) async {
    final test = _tested;
    _tested = null;
    if (test == null || test.server != server.id) return null;
    final configId = server.configId;
    final raw = configId == null
        ? _working[server.id]
        : await ConfigStore.readById(configId);
    if (raw == null ||
        test.endpoint != sha256.convert(utf8.encode(raw)) ||
        await _maskPicker.history.lookup(raw) != test.attempt.profile?.id ||
        test.network != NetworkMonitor.instance.revision ||
        test.revision != SettingsStore.maskingChanges.value ||
        test.age.elapsed >= const Duration(minutes: 1) ||
        (configId == null && _working[server.id] != raw)) {
      return null;
    }
    return (test.latency, test.attempt);
  }

  @override
  Future<List<ServerOption>> load() async {
    final configs = await _loadConfigurations();
    // A subscription its server has disowned lists nothing: its cached nodes
    // have no peers behind them any more (#140).
    final subscriptions = [
      for (final subscription in await _loadSubscriptions())
        if (!subscription.isGone) subscription,
    ];
    // One row per server (#127), across every subscription (#140): a second
    // sign-in under 0.2.1 kept the first subscription, and the same server
    // from both was listed twice. A row stands for every configuration of its
    // server, and whichever answers is the one used (#129).
    //
    // Two kinds of connection to one server are two rows, though (#174):
    // Vision and XHTTP fail in different places, and somebody picking one
    // over the other is making a choice the list has to keep. The badge is
    // part of what a row is; for AmneziaWG it is the same for every node, so
    // the rows #127 merged stay merged.
    String serverOf(String name, String country, [String protocol = 'AWG']) =>
        '${name.trim().toLowerCase()}|${country.toUpperCase()}|$protocol';
    String badgeOf(SubscriptionNode node) =>
        ServerOption.protocolOf(node.protocol, node.variant);
    String identityOf(SubscriptionNode node) =>
        node.protocol == amneziaWgProtocol
        ? 'AWG'
        : '${node.protocol}|${node.variant}|${node.connectionIdentity ?? ''}';
    _endpoints.clear();
    final rowOf = <String, String>{};
    for (final subscription in subscriptions) {
      for (final node in subscription.nodes) {
        final row = rowOf.putIfAbsent(
          serverOf(node.tag, node.country, identityOf(node)),
          () => 'node:${subscription.id}:${node.id}',
        );
        _endpoints.putIfAbsent(row, () => []).add(node.endpoint);
      }
    }
    _working.removeWhere(
      (row, endpoint) => !(_endpoints[row]?.contains(endpoint) ?? false),
    );
    final listed = <String>{};
    bool firstOf(Subscription subscription, SubscriptionNode node) =>
        listed.add(serverOf(node.tag, node.country, identityOf(node)));
    bool newOffer(AvailableServer server) =>
        listed.add(serverOf(server.name, server.country));
    return [
      for (final subscription in subscriptions)
        for (final node in subscription.nodes)
          if (firstOf(subscription, node))
            ServerOption(
              id: 'node:${subscription.id}:${node.id}',
              name: node.tag.trim().isEmpty
                  ? 'Server ${node.position + 1}'
                  : node.tag.trim(),
              description: node.description,
              flag: node.flag.isEmpty ? '🌐' : node.flag,
              protocol: badgeOf(node),
              subscriptionId: subscription.id,
              nodeId: node.id,
              available: !node.maintenance,
              reason: node.maintenance ? UnavailableReason.maintenance : null,
            ),
      // Серверы, которые подписка может выдать, но ещё не выдала. Ключей у них
      // нет, поэтому и узла нет: он появится, когда его выберут.
      for (final subscription in subscriptions)
        for (final server in subscription.available)
          if (!server.ready && newOffer(server))
            // One the subscription would not issue is still shown, dimmed and
            // explained, rather than vanishing from a list somebody can
            // compare with the panel (#126).
            if (SubscriptionFetcher.isRefused(
              '${subscription.id}:${server.id}',
            ))
              ServerOption(
                id: 'offer:${subscription.id}:${server.id}',
                name: server.name,
                description: server.description,
                flag: server.flag.isEmpty ? '🌐' : server.flag,
                // What a subscription offers to issue is AmneziaWG: keys
                // issued on request are a WireGuard peer.
                protocol: 'AWG',
                subscriptionId: subscription.id,
                serverId: server.id,
                available: false,
                reason: UnavailableReason.notIssued,
              )
            else
              ServerOption(
                id: 'offer:${subscription.id}:${server.id}',
                name: server.name,
                description: server.description,
                flag: server.flag.isEmpty ? '🌐' : server.flag,
                // What a subscription offers to issue is AmneziaWG: keys
                // issued on request are a WireGuard peer.
                protocol: 'AWG',
                subscriptionId: subscription.id,
                serverId: server.id,
              ),
      for (final config in configs)
        ServerOption(
          id: 'user-${config.id}',
          name: config.name,
          description: config.description,
          flag: config.emoji,
          protocol: await _protocolOfConfiguration(config),
          configId: config.id,
        ),
    ];
  }

  /// The badge for somebody's own configuration, as the core reads it; none
  /// when it cannot be read, rather than a guess.
  static Future<String> _protocolOfStored(StoredConfig config) async {
    try {
      final text = await ConfigStore.readById(config.id);
      if (text == null || text.trim().isEmpty) return '';
      final described = CoreLibrary.validate(text);
      final protocol = described['protocol'];
      if (protocol is! String) return '';
      final variant = described['variant'];
      return ServerOption.protocolOf(
        protocol,
        variant is String ? variant : '',
      );
    } on Object {
      return '';
    }
  }

  Iterable<String> _orderedEndpoints(ServerOption server) {
    final all = _endpoints[server.id] ?? const <String>[];
    final known = _working[server.id];
    return [?known, ...all.where((e) => e != known)];
  }

  @override
  Future<ServerProfiles> profilesFor(ServerOption server) async {
    final configId = server.configId;
    final endpoints = configId == null
        ? _orderedEndpoints(server)
        : <String>[?await ConfigStore.readById(configId)];
    final selection = SettingsStore.currentMasking;
    final profiles = <String, MaskProfile>{};
    MaskProfile? saved;
    var disabled = false;
    for (final raw in endpoints) {
      final options = await _maskPicker.profilesFor(raw, selection);
      saved ??= options.saved;
      disabled |= options.disabled;
      for (final profile in options.profiles) {
        profiles[profile.id] = profile;
      }
    }
    return ServerProfiles(
      profiles.values.toList(),
      saved: saved,
      disabled: disabled && profiles.isEmpty,
    );
  }

  @override
  Future<int?> measureLatency(
    ServerOption server, {
    MaskSearch search = MaskSearch.single,
    MaskProfile? exact,
    bool Function()? cancelled,
    void Function(MaskAttempt)? onAttempt,
  }) async {
    if (!server.available) return null;
    if (search == MaskSearch.full || _tested?.server == server.id) {
      _tested = null;
    }
    final selection = SettingsStore.currentMasking;
    final revision = SettingsStore.maskingChanges.value;
    final network = NetworkMonitor.instance.revision;
    bool stopped() =>
        network != NetworkMonitor.instance.revision ||
        revision != SettingsStore.maskingChanges.value ||
        (cancelled?.call() ?? false);
    Future<int?> measure(String endpoint) async {
      bool stale() =>
          stopped() ||
          (server.configId == null &&
              !(_endpoints[server.id]?.contains(endpoint) ?? false));
      try {
        MaskAttempt? last;
        final result = await _maskPicker.probe(
          endpoint,
          selection,
          send: _probeConfiguration,
          server: server.name,
          protocol: server.protocol,
          verify: _verifyConfiguration,
          exact: exact,
          search: search,
          cancelled: stale,
          onAttempt: (step) {
            last = step;
            onAttempt?.call(step);
          },
        );
        if (stale()) return null;
        final latency = (result?['latency_ms'] as num?)?.round();
        if (search == MaskSearch.full &&
            latency != null &&
            last?.profile != null) {
          _tested = (
            server: server.id,
            endpoint: sha256.convert(utf8.encode(endpoint)),
            network: network,
            revision: revision,
            attempt: last!,
            latency: latency,
            age: Stopwatch()..start(),
          );
        }
        return latency;
      } on Object {
        return null;
      }
    }

    final configId = server.configId;
    if (configId != null) {
      final endpoint = await ConfigStore.readById(configId);
      if (endpoint == null || endpoint.trim().isEmpty) return null;
      return measure(endpoint);
    }
    // The one that worked last first, then the rest in the order served.
    for (final endpoint in _orderedEndpoints(server)) {
      if (endpoint.trim().isEmpty) continue;
      if (stopped()) return null;
      final latency = await measure(endpoint);
      if (latency != null) {
        _working[server.id] = endpoint;
        return latency;
      }
    }
    return null;
  }

  @override
  Future<void> activate(ServerOption server) async {
    if (server.configId case final id?) {
      await ConfigStore.select(id);
      return;
    }
    final endpoint = _working[server.id] ?? _endpoints[server.id]?.firstOrNull;
    if (endpoint == null) {
      throw StateError('the server has no configuration to activate');
    }
    await ConfigStore.activateSubscriptionNode(endpoint);
  }

  static Future<Map<String, dynamic>> _probe(String configuration) =>
      CoreLibrary.measureLatency(
        configuration,
        url: NodeChooser.probeUrl,
        timeout: NodeChooser.perNode,
      );
}

class ServerSelectionController extends ChangeNotifier {
  ServerSelectionController(
    this.catalog, {
    this.liveXHttp = false,
    this.readSelected = SettingsStore.selectedServerId,
    this.writeSelected = SettingsStore.setSelectedServerId,
    this.activateConfiguration = ConfigStore.select,
    this.grantServer = SubscriptionFetcher.enable,
    this.readSubscription = SubscriptionStore.byId,
    this.activateNode = _activateNode,
    this.refreshSubscriptions = _refreshSubscriptions,
    this.checkSubscriptions = _checkSubscriptions,
    this.provisionOffers = SubscriptionFetcher.enableAll,
    this.latencyRefreshInterval = const Duration(minutes: 5),
    this.probeConcurrency = 8,
    this.backgroundMeasurement = true,
    this.fastestGrace = const Duration(milliseconds: 1500),
    this.readLastConnected = SettingsStore.lastConnectedServerId,
    this.writeLastConnected = SettingsStore.setLastConnectedServerId,
    this.loadSubscriptions = SubscriptionStore.all,
  });

  final ServerCatalog catalog;
  final bool liveXHttp;

  /// Where [notes] are read from.
  final Future<List<Subscription>> Function() loadSubscriptions;

  /// What the list cannot show by itself: a subscription the server left
  /// empty, and one with nodes this build cannot run (#172). Read with the
  /// list, so both change together.
  List<SubscriptionNote> notes = const [];
  final Future<String?> Function() readSelected;
  final Future<void> Function(String) writeSelected;
  final Future<void> Function(String) activateConfiguration;

  /// Asks a subscription for keys on one of the servers it offers.
  final Future<Subscription?> Function(Subscription, String) grantServer;

  /// Reads a stored subscription. A seam so the picker can be driven without
  /// storage, which is what a test has instead of a filesystem.
  final Future<Subscription?> Function(String) readSubscription;
  final Future<void> Function(String, String) activateNode;

  /// Fetches every subscription again, regardless of schedule. Used once per
  /// connection, when nothing answered: the likeliest cause after "no
  /// network" is keys that were rotated on the server since the last fetch.
  ///
  /// Answers whether every subscription was refused by its server as unknown.
  final Future<bool> Function() refreshSubscriptions;

  /// Asks each subscription whether its list changed (a few hundred bytes)
  /// and fetches the ones that did. Answers whether anything changed.
  final Future<bool> Function() checkSubscriptions;

  /// Brings the list up to date with the subscription, cheaply. Run every
  /// minute while the app is open and at the start of every connect (#124).
  Future<void> syncWithSubscriptions() async {
    try {
      if (await checkSubscriptions()) {
        await load();
        // New servers come without keys. Ask now rather than at the next
        // tick, so they are usable by the time somebody looks (#131).
        if (servers.any((server) => server.needsKeys && server.available)) {
          unawaited(provisionAll());
        }
      }
    } on Object catch (error) {
      Diagnostics.record('checking the subscription failed', error: error);
    }
  }

  /// Asks for keys on every offered server without them, one request per
  /// server at a time. Answers how many were issued.
  final Future<int> Function() provisionOffers;

  /// Whether a background pass for keys is running. Rows still waiting for
  /// theirs say so instead of looking ready (#131).
  bool provisioning = false;

  Future<void> provisionAll() async {
    if (provisioning) return;
    if (!servers.any((server) => server.needsKeys && server.available)) {
      return;
    }
    provisioning = true;
    notifyListeners();
    final refusedBefore = SubscriptionFetcher.refused.length;
    var granted = 0;
    try {
      granted = await provisionOffers();
    } on Object catch (error) {
      Diagnostics.record('asking for keys failed', error: error);
    } finally {
      provisioning = false;
    }
    // New keys add servers; a refusal dims one (#126).
    if (granted > 0 || SubscriptionFetcher.refused.length != refusedBefore) {
      await load();
    } else {
      notifyListeners();
    }
  }

  /// How long to wait between re-measuring the list. Long: each measurement is
  /// a real handshake with every server, which costs battery and tells each of
  /// them the app is open.
  final Duration? latencyRefreshInterval;

  /// How many servers are probed at once when choosing automatically.
  final int probeConcurrency;

  /// Whether the list measures itself in the background. Off in tests that
  /// count probes made by connecting.
  final bool backgroundMeasurement;

  /// How long the others get once the first server has answered.
  final Duration fastestGrace;

  final Future<String?> Function() readLastConnected;
  final Future<void> Function(String) writeLastConnected;

  /// The automatic entry first, then every server.
  List<ServerOption> servers = const [];

  /// What the person chose: a server, or the automatic entry.
  ServerOption? selected;

  /// The server the last connection was actually made through. Differs from
  /// [selected] when that is the automatic entry.
  ServerOption? active;
  final _probedMasks = <String, MaskAttempt>{};
  MaskAttempt? activeMask;

  /// The server being prepared, if one is.
  ///
  /// Asking a subscription for keys takes seconds -- it provisions on a real
  /// server over SSH. Without somewhere to say so, the list went on showing the
  /// previous choice for all of it, and the obvious thing to do with a list
  /// that has not reacted is to tap something else, which connected through
  /// whatever was tapped second.
  ServerOption? preparing;

  /// Whether a choice is waiting on the subscription.
  bool get isPreparing => preparing != null;

  /// Called when a reload no longer has the server the last connection went
  /// through: the subscription removed it (#111). The tunnel is still on it,
  /// and the peer is about to disappear from under it.
  void Function(ServerOption removed)? onActiveRemoved;

  /// The name of a hand-picked server that the subscription removed, for the
  /// failure note (#128).
  String? removedChoice;

  /// Whether the automatic entry is the choice.
  bool get isAutomatic => selected?.automatic ?? true;

  int _loadGeneration = 0;

  /// Measurements in flight, by server id, so a connection can wait for one
  /// instead of probing the same server at the same moment.
  final _measuring =
      <String, ({int revision, int generation, Future<int?> result})>{};
  int _maskGeneration = 0;
  int _measureGeneration = 0;
  Timer? _latencyRefreshTimer;
  bool _tunnelActive = false;

  /// Told by the app whenever the tunnel goes up or down.
  ///
  /// Measuring while connected is not only wasted: probing the connected
  /// node is a second device with the same key, and the server hands the
  /// session to whichever handshook last — the live tunnel goes deaf until it
  /// handshakes again (#102).
  set tunnelActive(bool active) {
    if (active == _tunnelActive) return;
    _tunnelActive = active;
    _measureGeneration++;
    _latencyRefreshTimer?.cancel();
    _scheduleMeasurement(const Duration(seconds: 2));
  }

  bool get tunnelActive => _tunnelActive;

  void networkChanged() {
    Diagnostics.event('network_change', {'active': _tunnelActive});
    _maskGeneration++;
    _probedMasks.clear();
    if (catalog case final SubscriptionServerCatalog source) {
      source._working.clear();
    }
    maskingChanged();
  }

  Future<ServerProfiles> profilesFor(ServerOption server) async {
    if (!server.connectable) return const ServerProfiles([]);
    if (catalog case final MaskingCatalog source) {
      return source.profilesFor(server);
    }
    return const ServerProfiles([]);
  }

  /// Never carry an old profile's ping or failure into the new selection.
  void maskingChanged() {
    _measureGeneration++;
    _measuredAt.clear();
    _latencyRefreshTimer?.cancel();
    servers = [
      for (final server in servers)
        if (server.connectable) server._measured(null, false) else server,
    ];
    selected = servers.where((s) => s.id == selected?.id).firstOrNull;
    notifyListeners();
    if (_listOpen || _measuresInBackground) {
      _scheduleMeasurement(const Duration(seconds: 2));
    }
  }

  /// A one-off local test. Never request keys, change the selected node,
  /// or compete with the same peer in an active system tunnel.
  Future<int?> testConnection(
    ServerOption server, {
    MaskProfile? exact,
    void Function(MaskAttempt)? onAttempt,
    bool Function()? cancelled,
  }) async {
    if (_tunnelActive ||
        !server.connectable ||
        !servers.any((s) => s.id == server.id)) {
      return null;
    }
    final revision = SettingsStore.maskingChanges.value;
    final generation = _maskGeneration;
    bool stopped() =>
        generation != _maskGeneration ||
        _tunnelActive ||
        (cancelled?.call() ?? false) ||
        !servers.any((s) => s.id == server.id && s.connectable);
    final latency = await _measureOnce(
      server,
      search: MaskSearch.full,
      exact: exact,
      cancelled: stopped,
      onAttempt: onAttempt,
    );
    if (stopped() || revision != SettingsStore.maskingChanges.value) {
      return null;
    }
    if (latency == null) {
      // One rejected profile says nothing about the last working one.
      if (exact == null) _recordUnreachable(server.id);
    } else {
      _recordLatency(server.id, latency);
    }
    return latency;
  }

  /// Whether the list is open in front of somebody (#156).
  ///
  /// Every measurement is a fresh handshake with a server, and a device that
  /// knocks on several VPN addresses every few minutes stands out more than
  /// anything else it does. So the list is measured when someone opens it to
  /// look; in the background only while connected automatically, where moving
  /// to a faster server depends on it (#132).
  bool get listOpen => _listOpen;
  bool _listOpen = false;
  set listOpen(bool open) {
    if (open == _listOpen) return;
    _listOpen = open;
    _measureGeneration++;
    _latencyRefreshTimer?.cancel();
    if (open) {
      unawaited(_measureLatencies(_measureGeneration, justOpened: true));
    } else if (_measuresInBackground) {
      _scheduleMeasurement(const Duration(seconds: 2));
    }
  }

  /// Whether the list is measured with nobody looking: only for moving to a
  /// faster server while connected automatically (#132).
  bool get _measuresInBackground => _tunnelActive && isAutomatic;

  /// How old a figure may be and still be shown without asking again when
  /// the list is opened.
  static const freshOnOpen = Duration(minutes: 1);

  Future<void> load() async {
    final generation = ++_loadGeneration;
    final loaded = await catalog.load();
    final savedId = await readSelected();
    final noted = await _notes();
    if (generation != _loadGeneration) return;
    notes = noted;
    // What was measured survives a reload: the list is rebuilt from storage
    // every time keys arrive, and wiping the column each time would flicker.
    final previous = {for (final server in servers) server.id: server};
    ServerOption carry(ServerOption server) {
      final before = previous[server.id];
      if (before == null || server.latencyMs != null) return server;
      if (before.latencyMs case final latency?) {
        return server.withLatency(latency);
      }
      return before.unreachable ? server.withUnreachable() : server;
    }

    final carried = loaded.map(carry).toList();
    // Usable first, the rest below in their own order (#126).
    servers = [
      if (loaded.isNotEmpty) const ServerOption.automatic(),
      ...carried.where((server) => server.available),
      ...carried.where((server) => !server.available),
    ];
    selected =
        servers.where((server) => server.id == savedId).firstOrNull ??
        servers.firstOrNull;
    final wasActive = active;
    active = wasActive == null
        ? null
        : servers.where((server) => server.id == wasActive.id).firstOrNull;
    notifyListeners();
    if (wasActive != null && active == null) {
      Diagnostics.record('the server in use was removed: ${wasActive.name}');
      onActiveRemoved?.call(wasActive);
    }
    _measureGeneration++;
    _latencyRefreshTimer?.cancel();
    unawaited(_measureLatencies(_measureGeneration));
  }

  Future<List<SubscriptionNote>> _notes() async {
    try {
      return [
        for (final subscription in await loadSubscriptions())
          if (!subscription.isGone) ...[
            if (subscription.isEmpty)
              SubscriptionNote.empty(title: _titleOf(subscription)),
            if (subscription.skipped.isNotEmpty)
              SubscriptionNote.skipped(
                subscription.skipped,
                title: _titleOf(subscription),
              ),
          ],
      ];
    } on Object {
      // Notes are commentary on the list; failing to read them is no reason
      // to fail the list.
      return const [];
    }
  }

  static String _titleOf(Subscription subscription) =>
      subscription.name.isNotEmpty ? subscription.name : subscription.title;

  void _scheduleMeasurement(Duration after) {
    _latencyRefreshTimer?.cancel();
    final generation = _measureGeneration;
    _latencyRefreshTimer = Timer(after, () {
      if (generation == _measureGeneration) {
        unawaited(_measureLatencies(generation));
      }
    });
  }

  Future<void> _measureLatencies(
    int generation, {
    bool justOpened = false,
  }) async {
    if (!backgroundMeasurement) return;
    if (NetworkMonitor.instance.current == AccessNetwork.offline) return;
    if (!_listOpen && !_measuresInBackground) return;
    for (final server in [...servers]) {
      if (generation != _measureGeneration) return;
      if (!server.connectable) continue;
      // While connected, the server in use is left alone: a probe of it is a
      // second device with the same key and takes the session from the live
      // tunnel (#102). Everything else is measured once, so a server that
      // arrived while connected still gets a figure (#128).
      // A fresh figure is not asked for again; one that did not answer is,
      // because a server just issued often answers a minute later (#132).
      final at = _measuredAt[server.id];
      final fresh =
          at != null &&
          DateTime.now().difference(at) < const Duration(minutes: 4);
      if (_tunnelActive &&
          (server.id == active?.id || (fresh && !server.unreachable))) {
        continue;
      }
      // Opened again a moment later: what was just measured stands.
      if (justOpened &&
          !_tunnelActive &&
          at != null &&
          !server.unreachable &&
          DateTime.now().difference(at) < freshOnOpen) {
        continue;
      }
      final latency = await _measureOnce(server);
      if (generation != _measureGeneration) continue;
      Diagnostics.record(
        latency == null
            ? 'measure: ${server.name} did not answer'
            : 'measure: ${server.name} ${latency}ms',
      );
      if (latency == null) {
        _recordUnreachable(server.id);
      } else {
        _recordLatency(server.id, latency);
        _considerFaster();
      }
    }
    if (generation != _measureGeneration) return;
    final interval = latencyRefreshInterval;
    if (interval != null && (_listOpen || _measuresInBackground)) {
      _scheduleMeasurement(interval);
    }
  }

  void _recordUnreachable(String id) {
    _measuredAt[id] = DateTime.now();
    servers = [
      for (final current in servers)
        if (current.id == id) current.withUnreachable() else current,
    ];
    if (selected?.id == id) selected = selected!.withUnreachable();
    notifyListeners();
  }

  /// When each server was last measured.
  final _measuredAt = <String, DateTime>{};

  /// Told when, while connected automatically, another server measures
  /// clearly faster than the one in use (#132). The app reconnects, which
  /// chooses afresh.
  void Function(ServerOption faster)? onFasterAvailable;

  /// How much faster another server must be to be worth moving to.
  static const switchWhenFaster = 0.8;

  /// The least time between two moves made for speed.
  static const switchCooldown = Duration(minutes: 10);

  DateTime? _lastSwitch;

  void _considerFaster() {
    if (!_tunnelActive || !isAutomatic) return;
    // A quick background reply cannot justify leaving a verified tunnel.
    if (SettingsStore.currentMasking.stabilityEnabled) return;
    final current = active;
    final own = current?.latencyMs;
    if (current == null || own == null) return;
    final now = DateTime.now();
    if (_lastSwitch case final last?
        when now.difference(last) < switchCooldown) {
      return;
    }
    final faster = servers
        .where(
          (server) =>
              server.connectable &&
              server.id != current.id &&
              server.latencyMs != null &&
              server.latencyMs! < own * switchWhenFaster,
        )
        .fold<ServerOption?>(
          null,
          (best, server) => best == null || server.latencyMs! < best.latencyMs!
              ? server
              : best,
        );
    if (faster == null) return;
    _lastSwitch = now;
    Diagnostics.record(
      'moving to ${faster.name} (${faster.latencyMs}ms), faster than '
      '${current.name} (${own}ms)',
    );
    onFasterAvailable?.call(faster);
  }

  void _recordLatency(String id, int latency) {
    _measuredAt[id] = DateTime.now();
    ServerOption? measured;
    servers = [
      for (final current in servers)
        if (current.id == id)
          measured = current.withLatency(latency)
        else
          current,
    ];
    if (measured == null) return;
    if (selected?.id == id) selected = measured;
    if (active?.id == id) active = measured;
    notifyListeners();
  }

  Future<void> select(ServerOption server) async {
    if (!servers.contains(server) || !server.available) return;

    // Ключей ещё нет — просим их и перечитываем список: узел появляется только
    // после того, как сервер его выдал.
    if (server.needsKeys) {
      // Один запрос за раз. Пока идёт выдача, второе нажатие означало бы второй
      // peer на другом сервере — и подключение к тому, что нажали позже, а не к
      // тому, что выбрали.
      if (isPreparing) return;

      // Отмечаем выбранным сразу: человек нажал, и список обязан это показать,
      // не дожидаясь чужого сервера.
      preparing = server;
      notifyListeners();
      try {
        final granted = await requestKeys(server);
        if (!granted) return;
        await load();
      } finally {
        preparing = null;
        notifyListeners();
      }
      final now = servers.firstWhere(
        (candidate) =>
            candidate.subscriptionId == server.subscriptionId &&
            candidate.name == server.name &&
            candidate.nodeId != null,
        orElse: () => server,
      );
      if (now.nodeId == null) return;
      return select(now);
    }

    if (server.configId case final id?) {
      await activateConfiguration(id);
    } else if ((server.subscriptionId, server.nodeId) case (
      final subscriptionId?,
      final nodeId?,
    )) {
      await activateNode(subscriptionId, nodeId);
    }
    await writeSelected(server.id);
    selected = server;
    notifyListeners();
  }

  /// Keep the first successful XHTTP connection in a supported live client.
  /// Only use this for one unambiguous endpoint and a pinned server.
  Future<PreparedConnection?> _tryLiveXHttp(
    SubscriptionServerCatalog source,
    ServerOption server,
    bool Function() userCancelled,
  ) async {
    final settings = SettingsStore.currentMasking;
    if (!settings.autoEnabled || !server.protocol.contains('XHTTP')) {
      return null;
    }
    final path = NetworkMonitor.instance.current;
    final revision = SettingsStore.maskingChanges.value;
    bool stopped() =>
        userCancelled() ||
        selected?.id != server.id ||
        NetworkMonitor.instance.current != path ||
        SettingsStore.maskingChanges.value != revision;
    final configId = server.configId;
    Future<String?> current() async {
      if (configId != null) return ConfigStore.readById(configId);
      final endpoints = source._orderedEndpoints(server);
      return endpoints.length == 1 ? endpoints.single : null;
    }

    final raw = await current();
    if (raw == null) return null;
    final picker = source._maskPicker;
    final options = await picker.profilesFor(raw, settings);
    final candidates = options.profiles.take(MaskPicker.connectLimit).toList();
    if (candidates.isEmpty || candidates.first.transport != MaskTransport.tcp) {
      return null;
    }
    final first = candidates.first;
    final config = await picker.forConnection(raw, settings);
    if (stopped() ||
        await current() != raw ||
        picker.validate(config)['mask_profile'] != first.id) {
      return const PreparedConnection.cancelled();
    }
    await source.activate(server);
    if (stopped()) return const PreparedConnection.cancelled();
    active = server;
    activeMask = (
      profile: first,
      number: 1,
      total: candidates.length,
      checks: null,
    );
    notifyListeners();
    Diagnostics.event('target', {
      'server': Diagnostics.nodeLabel(server.name),
      'selection': 'manual',
      'preflight': 'live',
      'profile': first.id,
      'extended': settings.stabilityEnabled,
    });

    // The OS briefly withdraws the default path during VPN transitions.
    Future<void> waitForPath() async {
      if (NetworkMonitor.instance.current == AccessNetwork.offline) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }

    Future<void> remember() async {
      await waitForPath();
      if (await current() != raw || stopped()) return;
      if (settings.stabilityEnabled && active?.id == server.id) {
        activeMask = (
          profile: first,
          number: 1,
          total: candidates.length,
          checks: MaskPicker.stabilityChecks,
        );
        notifyListeners();
      }
      await picker.history.remember(raw, first.id);
    }

    Future<PreparedConnection> remaining() async {
      await waitForPath();
      final network = NetworkMonitor.instance.revision;
      bool cancelled() =>
          stopped() || network != NetworkMonitor.instance.revision;
      for (final profile in candidates.skip(1)) {
        if (cancelled() || await current() != raw) {
          return const PreparedConnection.cancelled();
        }
        MaskAttempt? attempt;
        final latency = await _measureOnce(
          server,
          search: MaskSearch.connect,
          exact: profile,
          cancelled: cancelled,
          onAttempt: (step) => attempt = step,
        );
        if (cancelled() || await current() != raw) {
          return const PreparedConnection.cancelled();
        }
        if (latency == null) continue;
        await source.activate(server);
        if (cancelled()) return const PreparedConnection.cancelled();
        activeMask = attempt;
        _recordLatency(server.id, latency);
        Diagnostics.event('target', {
          'server': Diagnostics.nodeLabel(server.name),
          'selection': 'manual',
          'preflight': 'retry',
          'profile': profile.id,
          'rtt_ms': latency,
        });
        return PreparedConnection.ready(server.id, latencyMs: latency);
      }
      _recordUnreachable(server.id);
      return const PreparedConnection.failed(TunnelFailure.startupUnconfirmed);
    }

    return PreparedConnection.ready(
      server.id,
      live: (
        config: config,
        extended: settings.stabilityEnabled,
        remember: remember,
        remaining: remaining,
      ),
    );
  }

  /// Try one different compatible profile on a failed automatic selection.
  /// The controller has already stopped the old peer. Do not silently change
  /// either a hand-picked server or a fixed masking selection.
  Future<PreparedConnection?> prepareAlternative(
    String id,
    bool Function() cancelled,
  ) async {
    final server = servers
        .where((s) => s.id == id && s.connectable)
        .firstOrNull;
    final failed = activeMask?.profile;
    final revision = SettingsStore.maskingChanges.value;
    final network = NetworkMonitor.instance.revision;
    bool stale() =>
        cancelled() ||
        !isAutomatic ||
        active?.id != id ||
        !SettingsStore.currentMasking.autoEnabled ||
        SettingsStore.maskingChanges.value != revision ||
        NetworkMonitor.instance.revision != network;
    if (server == null || failed == null || stale()) return null;
    final options = await profilesFor(server);
    final next = options.profiles
        .where((p) => p.transport == failed.transport && p.id != failed.id)
        .firstOrNull;
    if (next == null || stale()) return null;
    MaskAttempt? trial;
    final latency = await _measureOnce(
      server,
      search: MaskSearch.connect,
      exact: next,
      cancelled: stale,
      onAttempt: (step) => trial = step,
    );
    if (stale()) return null;
    Diagnostics.event('recovery_profile', {
      'previous': failed.id,
      'profile': next.id,
      'result': latency == null ? 'failed' : 'ok',
    });
    if (latency == null || trial?.profile?.id != next.id) return null;
    await catalog.activate(server);
    if (stale()) return null;
    activeMask = trial;
    _recordLatency(server.id, latency);
    active = servers.where((s) => s.id == id).firstOrNull ?? server;
    notifyListeners();
    return PreparedConnection.ready(id, retryable: true, latencyMs: latency);
  }

  /// Decides what the next connection goes through and makes it the active
  /// configuration. The [TunnelController] calls this before every attempt.
  ///
  /// A server picked by hand is used as it is: the person chose it, and
  /// quietly connecting somewhere else would make the list a lie. The tunnel
  /// itself proves whether it answers.
  ///
  /// Automatic takes the fastest server that carries a real request from this
  /// device, asking the one that worked last time first (#112). The backend
  /// cannot know where somebody is; the device can measure it. If nothing
  /// answers, subscriptions are fetched again and the list is tried once more,
  /// then keys are asked for on offered servers, before giving up.
  Future<PreparedConnection> prepareConnection(
    Set<String> tried,
    bool Function() userCancelled,
  ) async {
    final network = NetworkMonitor.instance.revision;
    bool cancelled() =>
        userCancelled() || network != NetworkMonitor.instance.revision;
    if (NetworkMonitor.instance.current == AccessNetwork.offline) {
      return const PreparedConnection.failed(TunnelFailure.noServerReachable);
    }
    _probedMasks.clear();
    activeMask = null;
    // What the panel says now, before anything is probed (#124): a server
    // removed a minute ago should neither be tried nor be shown.
    if (tried.isEmpty) {
      final before = selected;
      await syncWithSubscriptions();
      if (cancelled()) return const PreparedConnection.cancelled();
      // The server picked by hand is gone. Connecting somewhere else without
      // a word is the surprise this avoids (#128): say so, and leave the
      // choice on automatic so the next press connects.
      if (before != null &&
          !before.automatic &&
          !servers.any((server) => server.id == before.id)) {
        removedChoice = before.name;
        await writeSelected(ServerOption.automaticId);
        Diagnostics.record(
          'the server picked by hand was removed: ${before.name}',
        );
        return const PreparedConnection.failed(
          TunnelFailure.chosenServerRemoved,
        );
      }
    }
    removedChoice = null;
    final choice = selected;
    if (choice != null && !choice.automatic) {
      if (tried.contains(choice.id)) {
        return const PreparedConnection.failed(
          TunnelFailure.chosenServerUnreachable,
        );
      }
      if (!choice.connectable) {
        return const PreparedConnection.failed(
          TunnelFailure.chosenServerUnreachable,
        );
      }
      // The subscription check still runs first. Do not spend another
      // stability window on the exact profile the person just tested.
      final source = catalog;
      if (liveXHttp && choice.protocol.contains('XHTTP')) {
        await _measuring[choice.id]?.result;
        if (cancelled()) return const PreparedConnection.cancelled();
      }
      final tested =
          source is SubscriptionServerCatalog &&
              !_measuring.containsKey(choice.id)
          ? await source._takeTest(choice)
          : null;
      if (cancelled()) return const PreparedConnection.cancelled();
      if (tested != null) _probedMasks[choice.id] = tested.$2;
      if (tested == null &&
          liveXHttp &&
          source is SubscriptionServerCatalog &&
          !_measuring.containsKey(choice.id)) {
        final live = await _tryLiveXHttp(source, choice, userCancelled);
        if (cancelled()) return const PreparedConnection.cancelled();
        if (live != null) return live;
      }
      final latency = tested?.$1 ?? await _probe(choice, cancelled);
      if (cancelled()) return const PreparedConnection.cancelled();
      if (latency == null) {
        _recordUnreachable(choice.id);
        return const PreparedConnection.failed(
          TunnelFailure.chosenServerUnreachable,
        );
      }
      _recordLatency(choice.id, latency);
      await catalog.activate(choice);
      activeMask = _probedMasks[choice.id];
      active =
          servers.where((each) => each.id == choice.id).firstOrNull ?? choice;
      notifyListeners();
      Diagnostics.event('target', {
        'server': Diagnostics.nodeLabel(choice.name),
        'selection': 'manual',
        'preflight': tested == null ? 'new' : 'recent_test',
        'profile': activeMask?.profile?.id,
        'rtt_ms': latency,
      });
      return PreparedConnection.ready(choice.id, latencyMs: latency);
    }

    var found = await _fastest(tried, cancelled);
    if (cancelled()) return const PreparedConnection.cancelled();
    var gone = false;

    if (found == null && tried.isEmpty) {
      // Keys may have been rotated since the last fetch, or a subscription
      // whose cache was empty may have servers now.
      gone = await _refreshAndReload();
      if (cancelled()) return const PreparedConnection.cancelled();
      found = await _fastest(tried, cancelled);
      if (cancelled()) return const PreparedConnection.cancelled();
    }

    // Nothing with keys answered. A subscription that hands out keys on demand
    // may still have servers that work; ask for a few (#107).
    if (found == null && !gone) {
      found = await _provisionUntilWorking(cancelled);
      if (cancelled()) return const PreparedConnection.cancelled();
    }

    if (found == null) {
      final anything = servers.any(
        (server) => server.connectable || server.needsKeys,
      );
      return PreparedConnection.failed(
        gone
            ? TunnelFailure.subscriptionGone
            : anything
            ? TunnelFailure.noServerReachable
            : TunnelFailure.noServers,
      );
    }

    final (server, latency) = found;
    await catalog.activate(server);
    activeMask = _probedMasks[server.id];
    Diagnostics.event('target', {
      'server': Diagnostics.nodeLabel(server.name),
      'selection': 'automatic',
      'profile': activeMask?.profile?.id,
      'rtt_ms': latency,
    });
    _recordLatency(server.id, latency);
    active =
        servers.where((each) => each.id == server.id).firstOrNull ?? server;
    notifyListeners();
    return PreparedConnection.ready(
      server.id,
      retryable: true,
      latencyMs: latency,
    );
  }

  /// True when every subscription was just refused as unknown.
  Future<bool> _refreshAndReload() async {
    var gone = false;
    try {
      gone = await refreshSubscriptions();
    } on Object catch (error) {
      Diagnostics.record(
        'subscription refresh before retry failed',
        error: error,
      );
    }
    await load();
    return gone;
  }

  /// How many offered servers one connection may ask keys for.
  static const maxProvisionPerConnection = 3;

  /// Asks for keys on offered servers, in list order, one at a time, and
  /// returns the first new node that carries traffic.
  ///
  /// One at a time and few: each request provisions a peer on a real server,
  /// and a phone on a network that blocks everything would otherwise ask for
  /// keys on every server the link offers.
  Future<(ServerOption, int)?> _provisionUntilWorking(
    bool Function() cancelled,
  ) async {
    final offers = servers
        .where((server) => server.needsKeys && server.available)
        .take(maxProvisionPerConnection)
        .toList();
    for (final offer in offers) {
      if (cancelled()) return null;
      preparing = offer;
      notifyListeners();
      try {
        Diagnostics.record('asking for keys on ${offer.name}');
        if (!await requestKeys(offer)) continue;
        await load();
        if (cancelled()) return null;
        final node = servers
            .where(
              (candidate) =>
                  candidate.subscriptionId == offer.subscriptionId &&
                  candidate.name == offer.name &&
                  candidate.connectable,
            )
            .firstOrNull;
        if (node == null) continue;
        final latency = await _probe(node, cancelled);
        if (latency != null) return (node, latency);
      } on Object catch (error) {
        Diagnostics.record('asking for keys failed', error: error);
      } finally {
        preparing = null;
        notifyListeners();
      }
    }
    return null;
  }

  /// The fastest candidate that carries traffic (#112).
  ///
  /// Every candidate is asked at once. Slow ones are not waited for
  /// to time out: once one answers, the rest get [fastestGrace], and the
  /// lowest latency among those that answered wins. Ties go to the
  /// subscription's order.
  Future<(ServerOption, int)?> _fastest(
    Set<String> tried,
    bool Function() cancelled,
  ) async {
    final candidates = servers
        .where((server) => server.connectable && !tried.contains(server.id))
        .toList();
    if (candidates.isEmpty) return null;

    final answered = <(ServerOption, int)>[];
    final settled = Completer<void>();
    var outstanding = candidates.length;
    var next = 0;
    var finished = false;
    Timer? grace;

    void settle() {
      if (!settled.isCompleted) settled.complete();
    }

    Future<void> worker() async {
      while (next < candidates.length) {
        final server = candidates[next++];
        if (!finished && !cancelled()) {
          final latency = await _probe(server, () => finished || cancelled());
          if (latency != null && !finished) {
            answered.add((server, latency));
            grace ??= Timer(fastestGrace, settle);
          }
        }
        if (--outstanding == 0) settle();
      }
    }

    final workers = probeConcurrency.clamp(1, candidates.length);
    for (var i = 0; i < workers; i++) {
      unawaited(worker());
    }
    await settled.future;
    finished = true;
    grace?.cancel();

    if (cancelled() || answered.isEmpty) return null;
    answered.sort((a, b) {
      final byLatency = a.$2.compareTo(b.$2);
      if (byLatency != 0) return byLatency;
      return candidates.indexOf(a.$1).compareTo(candidates.indexOf(b.$1));
    });
    // The one that worked last time keeps the connection when it is about as
    // fast as the best: moving between near-equal servers on every press
    // gains nothing and changes the address every time.
    final best = answered.first;
    final lastId = await readLastConnected().catchError((_) => null);
    final last = answered.where((each) => each.$1.id == lastId).firstOrNull;
    final pick = last != null && last.$2 <= best.$2 * 1.15 ? last : best;
    Diagnostics.record(
      'chose ${pick.$1.name} (${pick.$2}ms) of ${answered.length} that '
      'answered out of ${candidates.length}',
    );
    return pick;
  }

  /// Measures [server], or joins the measurement of it already in flight.
  ///
  /// Serialize all probes for a server, including background measurements.
  /// Two concurrent handshakes with one key can displace each other on a
  /// single-session peer and make a working server appear offline (#146).
  Future<int?> _measureOnce(
    ServerOption server, {
    MaskSearch search = MaskSearch.single,
    MaskProfile? exact,
    bool Function()? cancelled,
    void Function(MaskAttempt)? onAttempt,
  }) {
    final revision = SettingsStore.maskingChanges.value;
    final generation = _maskGeneration;
    final inFlight = _measuring[server.id];
    if (inFlight != null &&
        inFlight.generation == generation &&
        inFlight.revision == revision &&
        (!SettingsStore.currentMasking.autoEnabled ||
            search == MaskSearch.single)) {
      return inFlight.result;
    }
    // Let an existing native probe release the same peer before a new search.
    bool stopped() =>
        generation != _maskGeneration ||
        revision != SettingsStore.maskingChanges.value ||
        (cancelled?.call() ?? false);
    Future<int?> measure() async {
      if (inFlight != null) await inFlight.result;
      if (stopped()) return null;
      if (catalog case final MaskingCatalog source) {
        return source.measureLatency(
          server,
          search: search,
          exact: exact,
          // A single unmasked or manually configured probe can be shared
          // with a connect that took over from the test screen.
          cancelled: SettingsStore.currentMasking.autoEnabled ? stopped : null,
          onAttempt: onAttempt,
        );
      }
      return catalog.measureLatency(server);
    }

    final pending = measure().then<int?>(
      (latency) => latency,
      onError: (_) => null,
    );
    _measuring[server.id] = (
      revision: revision,
      generation: generation,
      result: pending,
    );
    unawaited(
      pending.whenComplete(() {
        if (identical(_measuring[server.id]?.result, pending)) {
          _measuring.remove(server.id);
        }
      }),
    );
    return pending;
  }

  Future<int?> _probe(ServerOption server, bool Function() cancelled) async {
    MaskAttempt? attempt;
    final latency = await _measureOnce(
      server,
      search: MaskSearch.connect,
      cancelled: cancelled,
      onAttempt: (current) => attempt = current,
    );
    if (!cancelled() && latency != null && attempt != null) {
      _probedMasks[server.id] = attempt!;
    }
    if (!cancelled()) {
      Diagnostics.event('server_probe', {
        'server': Diagnostics.nodeLabel(server.name),
        'result': latency == null ? 'failed' : 'ok',
        'rtt_ms': latency,
        'profile': attempt?.profile?.id,
      });
    }
    return latency;
  }

  /// Remembers the server the tunnel came up through, so the next connection
  /// asks it first. Called once the tunnel reports connected.
  Future<void> rememberActive() async {
    final server = active;
    if (server == null) return;
    await writeLastConnected(server.id).catchError((_) {});
  }

  /// Asks the subscription for keys on a server it offers.
  ///
  /// Separate and injectable so the picker can be driven in a test without a
  /// network, and written out rather than passed as a tear-off: `a ?? b` over
  /// two functions with no common type infers plain Function and goes dynamic,
  /// which compiles and then throws on a device (#71).
  Future<bool> requestKeys(ServerOption server) async {
    final subscriptionId = server.subscriptionId;
    final serverId = server.serverId;
    if (subscriptionId == null || serverId == null) return false;

    final subscription = await readSubscription(subscriptionId);
    if (subscription == null) return false;

    return await grantServer(subscription, serverId) != null;
  }

  /// Forgets everything held in memory. For when the account is forgotten.
  void clear() {
    _maskGeneration++;
    _loadGeneration++;
    _measureGeneration++;
    _latencyRefreshTimer?.cancel();
    servers = const [];
    selected = null;
    active = null;
    activeMask = null;
    _probedMasks.clear();
    preparing = null;
    notifyListeners();
  }

  static Future<void> _activateNode(
    String subscriptionId,
    String nodeId,
  ) async {
    final subscription = await SubscriptionStore.byId(subscriptionId);
    if (subscription == null) return;
    final node = subscription.nodes
        .where((candidate) => candidate.id == nodeId)
        .firstOrNull;
    if (node == null || node.maintenance) return;
    await SubscriptionStore.save(subscription.copyWith(pinnedId: node.id));
    await ConfigStore.activateSubscriptionNode(node.endpoint);
  }

  static Future<bool> _checkSubscriptions() async {
    final before = await SubscriptionStore.all();
    final after = await SubscriptionFetcher.refreshDue();
    for (var i = 0; i < after.length; i++) {
      if (i >= before.length || !identical(after[i], before[i])) return true;
    }
    return false;
  }

  static Future<bool> _refreshSubscriptions() async {
    final refreshed = await SubscriptionFetcher.refreshDue(force: true);
    return refreshed.isNotEmpty &&
        refreshed.every((subscription) => subscription.isGone);
  }

  @override
  void dispose() {
    _maskGeneration++;
    _loadGeneration++;
    _measureGeneration++;
    _latencyRefreshTimer?.cancel();
    super.dispose();
  }
}

class ServerSelectionScope
    extends InheritedNotifier<ServerSelectionController> {
  const ServerSelectionScope({
    required ServerSelectionController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static ServerSelectionController of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ServerSelectionScope>()!
      .notifier!;
}
