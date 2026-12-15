import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/access_network.dart';
import '../core/mask_picker.dart';
import '../core/masking.dart';
import '../core/server_catalog.dart';
import '../core/settings_store.dart';
import '../core/tunnel.dart';
import '../core/tunnel_controller.dart';
import '../l10n/generated/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import 'widgets/caelo_surface.dart';

class MaskingButton extends StatelessWidget {
  const MaskingButton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = CaeloColors.of(context);
    final l = AppLocalizations.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: SettingsStore.maskingChanges,
      builder: (context, _, _) {
        final selection = SettingsStore.currentMasking;
        final color = selection.enabled ? p.primary : p.muted;
        return CaeloIconButton(
          key: const ValueKey('openMasking'),
          semanticLabel: l.masking,
          semanticValue: selection.autoEnabled
              ? l.maskAuto
              : selection.enabled
              ? l.maskOn
              : l.maskOff,
          foreground: color,
          glyph: selection.autoEnabled
              ? Icon(CupertinoIcons.wand_stars, size: 21, color: color)
              : MaskGlyph(color: color),
          onPressed: () => MaskingScreen.open(context),
        );
      },
    );
  }
}

/// A domino mask with transparent eye openings, drawn at the current scale.
class MaskGlyph extends StatelessWidget {
  const MaskGlyph({required this.color, super.key});
  final Color color;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(24), painter: _MaskPainter(color));
}

class _MaskPainter extends CustomPainter {
  const _MaskPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(12, 7.5)
      ..cubicTo(8.7, 7.5, 6, 4.8, 1.8, 5.3)
      ..quadraticBezierTo(0.7, 5.4, 0.8, 6.6)
      ..cubicTo(1.1, 13.6, 3.8, 18.4, 8, 18.4)
      ..cubicTo(10.3, 18.4, 10.6, 15.9, 12, 15.9)
      ..cubicTo(13.4, 15.9, 13.7, 18.4, 16, 18.4)
      ..cubicTo(20.2, 18.4, 22.9, 13.6, 23.2, 6.6)
      ..quadraticBezierTo(23.3, 5.4, 22.2, 5.3)
      ..cubicTo(18, 4.8, 15.3, 7.5, 12, 7.5)
      ..close()
      ..moveTo(4, 9.9)
      ..cubicTo(6.6, 9.1, 9.4, 10.1, 10.3, 13.3)
      ..cubicTo(7.5, 14.3, 5.1, 13.2, 4, 9.9)
      ..close()
      ..moveTo(20, 9.9)
      ..cubicTo(17.4, 9.1, 14.6, 10.1, 13.7, 13.3)
      ..cubicTo(16.5, 14.3, 18.9, 13.2, 20, 9.9)
      ..close();
    canvas.drawPath(mask, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MaskPainter oldDelegate) => oldDelegate.color != color;
}

class MaskingScreen extends StatefulWidget {
  const MaskingScreen({super.key});

  static Future<void> open(BuildContext context) async {
    await Navigator.of(
      context,
    ).push(CupertinoPageRoute<void>(builder: (_) => const MaskingScreen()));
  }

  @override
  State<MaskingScreen> createState() => _MaskingScreenState();
}

class _MaskingScreenState extends State<MaskingScreen> {
  MaskSelection choice = SettingsStore.currentMasking;
  List<MaskProfile>? catalog;
  bool loadFailed = false;
  bool saving = false;
  bool testing = false;
  bool stopping = false;
  MaskAttempt? attempt;
  bool saveError = false;
  String? testId;
  String? finishedId;
  int? latency;
  bool showDefaults = false;
  bool testedExact = false;
  bool pathInterrupted = false;
  String? optionsId;
  Future<ServerProfiles>? options;
  MaskProfile? draft;
  MaskProfile? lastGood;

  bool get busy => testing || saving;

  @override
  void initState() {
    super.initState();
    NetworkMonitor.instance.addListener(_networkChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    NetworkMonitor.instance.removeListener(_networkChanged);
    super.dispose();
  }

  void _forgetResult() {
    finishedId = null;
    attempt = null;
    draft = null;
    lastGood = null;
    options = null;
    pathInterrupted = false;
  }

  void _networkChanged() {
    setState(() {
      final interrupted = testing || finishedId != null;
      _forgetResult();
      if (testing) stopping = true;
      pathInterrupted = interrupted;
    });
  }

  Future<void> _load() async {
    try {
      final stored = await SettingsStore.masking();
      final profiles = await MaskProfile.load();
      if (mounted) {
        setState(() {
          choice = stored;
          catalog = profiles;
        });
      }
    } on Object {
      if (mounted) setState(() => loadFailed = true);
    }
  }

  Future<void> _save(MaskSelection next) async {
    if (busy) return;
    final servers = context
        .getInheritedWidgetOfExactType<ServerSelectionScope>()
        ?.notifier;
    setState(() {
      saving = true;
      saveError = false;
      _forgetResult();
    });
    try {
      await SettingsStore.setMasking(next);
      if (!mounted) return;
      servers?.maskingChanged();
      setState(() {
        choice = next;
        options = null;
      });
    } on Object {
      if (mounted) setState(() => saveError = true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _pick(MaskTransport transport) async {
    final id = await Navigator.of(context).push<String>(
      CupertinoPageRoute(
        builder: (_) => _ProfilePicker(
          transport: transport,
          selected: choice.profile(transport),
          profiles: catalog!.where((p) => p.transport == transport).toList(),
        ),
      ),
    );
    if (id != null && mounted) await _save(choice.choose(transport, id));
  }

  Future<void> _test(
    ServerSelectionController servers,
    ServerOption node, {
    MaskProfile? exact,
  }) async {
    if (busy || servers.tunnelActive) return;
    setState(() {
      testing = true;
      testedExact = exact != null;
      pathInterrupted = false;
      if (exact == null) draft = null;
      stopping = false;
      attempt = null;
      testId = node.id;
      finishedId = null;
    });
    try {
      final ms = await servers.testConnection(
        node,
        exact: exact,
        cancelled: () => !mounted || stopping,
        onAttempt: (step) {
          if (mounted && !stopping) setState(() => attempt = step);
        },
      );
      if (mounted && !stopping && !servers.tunnelActive) {
        setState(() {
          latency = ms;
          finishedId = node.id;
          if (ms != null) {
            lastGood = attempt?.profile;
            draft = null;
          } else if (exact == null) {
            lastGood = null;
            options = null;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          testing = false;
          stopping = false;
        });
      }
    }
  }

  Future<void> _chooseServer(List<ServerOption> nodes) async {
    final l = AppLocalizations.of(context);
    final id = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(l.maskTestNode),
        actions: [
          for (final n in nodes)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, n.id),
              child: Text(_serverName(n)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(l.cancel),
        ),
      ),
    );
    if (mounted && id != null) {
      setState(() {
        testId = id;
        _forgetResult();
      });
    }
  }

  String _serverName(ServerOption n) =>
      [n.name, if (n.protocol.isNotEmpty) n.protocol].join(' · ');

  String _profileName(MaskAttempt step, AppLocalizations l) =>
      step.profile?.title(
        Localizations.localeOf(context).languageCode == 'ru',
      ) ??
      l.maskNone;

  String _failure(AppLocalizations l) {
    if (testedExact) return l.maskTestOnlyFailed;
    if (!choice.autoEnabled) return l.maskFailed;
    if (attempt == null) return l.maskUnsupported;
    return attempt?.profile == null ? l.maskFailed : l.maskNotFound;
  }

  Widget _autoSwitch(CaeloPalette p, AppLocalizations l) => CaeloPanel(
    child: Column(
      children: [
        _switchRow(
          p,
          'maskAutomatic',
          CupertinoIcons.wand_stars,
          l.maskAuto,
          choice.automatic,
          (on) => _save(choice.withAutomatic(on)),
        ),
        if (choice.autoEnabled) ...[
          _Rule(),
          _switchRow(
            p,
            'maskStability',
            CupertinoIcons.timer,
            l.maskStability,
            choice.verifyStability,
            (on) => _save(choice.withStability(on)),
          ),
        ],
      ],
    ),
  );

  Widget _switchRow(
    CaeloPalette p,
    String key,
    IconData icon,
    String title,
    bool value,
    ValueChanged<bool> change,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      children: [
        Icon(icon, size: 23, color: p.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(title, style: CaeloTheme.body(p))),
        const SizedBox(width: 8),
        CupertinoSwitch(
          key: ValueKey(key),
          value: value,
          activeTrackColor: p.primary,
          onChanged: busy ? null : change,
        ),
      ],
    ),
  );

  Widget _stabilityProgress(int checks, CaeloPalette p, AppLocalizations l) {
    const total = MaskPicker.stabilityChecks;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          Row(
            children: [
              for (int i = 0; i < total; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i < checks ? p.accent : p.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            l.maskStabilityProgress(checks, total),
            key: const ValueKey('stabilityProgress'),
            style: CaeloTheme.caption(p),
          ),
        ],
      ),
    );
  }

  Widget _profile(MaskTransport transport, CaeloPalette p, AppLocalizations l) {
    final udp = transport == MaskTransport.udp;
    final id = choice.profile(transport);
    final current = catalog!.where((item) => item.id == id).firstOrNull;
    final russian = Localizations.localeOf(context).languageCode == 'ru';
    return _ChoiceRow(
      key: ValueKey('pick-${transport.name}'),
      icon: udp
          ? CupertinoIcons.dot_radiowaves_left_right
          : CupertinoIcons.waveform,
      title: udp ? l.maskUdpTitle : 'TCP · VLESS',
      value: id == MaskSelection.off
          ? l.maskNone
          : current?.title(russian) ?? l.maskFallback,
      onTap: busy ? null : () => _pick(transport),
    );
  }

  Future<void> _pickServerProfile(
    ServerOption node,
    ServerProfiles options,
    MaskProfile? selected,
  ) async {
    final revision = NetworkMonitor.instance.revision;
    final id = await Navigator.of(context).push<String>(
      CupertinoPageRoute(
        builder: (_) => _ProfilePicker(
          transport: options.profiles.first.transport,
          selected: selected?.id ?? '',
          profiles: [
            ?selected,
            ...options.profiles.where((p) => p.id != selected?.id),
          ],
          allowNone: false,
        ),
      ),
    );
    if (!mounted ||
        id == null ||
        revision != NetworkMonitor.instance.revision ||
        node.id != optionsId) {
      return;
    }
    setState(() {
      draft = options.profiles.firstWhere((p) => p.id == id);
      testId = node.id;
      finishedId = null;
      pathInterrupted = false;
    });
  }

  Widget _defaults(CaeloPalette p, AppLocalizations l) {
    final auto = choice.autoEnabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (auto)
          CupertinoButton(
            key: const ValueKey('maskDefaults'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            onPressed: busy
                ? null
                : () => setState(() => showDefaults = !showDefaults),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.slider_horizontal_3,
                  size: 18,
                  color: p.muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l.maskPriority, style: CaeloTheme.body(p)),
                ),
                Icon(
                  showDefaults
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 15,
                  color: p.muted,
                ),
              ],
            ),
          )
        else
          _Header(l.maskProfiles),
        if (!auto || showDefaults) ...[
          CaeloPanel(
            child: Column(
              children: [
                _profile(MaskTransport.udp, p, l),
                _Rule(),
                _profile(MaskTransport.tcp, p, l),
              ],
            ),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(vertical: 6),
            onPressed: busy ? null : () => _save(choice.resetProfiles()),
            child: Text(
              l.maskReset,
              textAlign: TextAlign.center,
              style: CaeloTheme.caption(p).copyWith(color: p.primary),
            ),
          ),
        ],
      ],
    );
  }

  Widget _result(CaeloPalette p, AppLocalizations l) {
    final ok = latency != null;
    final label = attempt?.checks != null ? l.maskStable : l.maskOK;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ok
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.exclamationmark_circle,
                size: 18,
                color: ok ? p.accent : p.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ok ? '$label · $latency ${l.maskMs}' : _failure(l),
                  key: const ValueKey('maskResult'),
                  style: CaeloTheme.caption(
                    p,
                  ).copyWith(color: ok ? p.foreground : p.danger),
                ),
              ),
            ],
          ),
          if (ok && choice.autoEnabled && attempt != null)
            _Note(
              attempt!.profile == null
                  ? l.maskNone
                  : '${l.maskFound} · ${_profileName(attempt!, l)}',
            ),
        ],
      ),
    );
  }

  Widget _primary(CaeloPalette p, String key, String title, VoidCallback run) =>
      CupertinoButton(
        key: ValueKey(key),
        borderRadius: CaeloRadius.controlAll,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        color: p.primary,
        disabledColor: p.surface2,
        onPressed: busy ? null : run,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (testing) ...[
              const CupertinoActivityIndicator(),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: busy ? p.muted : p.background,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _actions(
    ServerSelectionController servers,
    ServerOption node,
    MaskProfile? profile,
    MaskProfile? saved,
    bool disabled,
  ) {
    final l = AppLocalizations.of(context);
    final p = CaeloColors.of(context);
    final auto = choice.autoEnabled && !disabled;
    final complete = node.id == finishedId;
    final single = auto && profile != null;
    final checking = stopping
        ? l.maskStopping
        : auto && !testedExact
        ? l.maskFinding
        : l.maskTesting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (testing && attempt != null) ...[
            Text(
              '${l.maskSearching(attempt!.number, attempt!.total)} · ${_profileName(attempt!, l)}',
              key: const ValueKey('maskProgress'),
              style: CaeloTheme.caption(p).copyWith(color: p.foreground),
            ),
            if (attempt!.checks case final checks?)
              _stabilityProgress(checks, p, l),
            const SizedBox(height: 10),
          ],
          if (complete) _result(p, l),
          if (single)
            _primary(
              p,
              'maskVerify',
              testing ? checking : l.maskTestProfile,
              () => _test(servers, node, exact: profile),
            )
          else
            _primary(
              p,
              'maskProbe',
              testing
                  ? checking
                  : auto
                  ? l.maskFind
                  : l.maskTest,
              () => _test(servers, node),
            ),
          if (testing && choice.autoEnabled && !stopping)
            CupertinoButton(
              key: const ValueKey('maskStop'),
              onPressed: () => setState(() => stopping = true),
              child: Text(
                l.maskStop,
                style: CaeloTheme.body(p).copyWith(color: p.primary),
              ),
            ),
          if (single && !testing)
            CupertinoButton(
              key: const ValueKey('maskProbe'),
              padding: const EdgeInsets.only(top: 8),
              onPressed: busy ? null : () => _test(servers, node),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(CupertinoIcons.wand_stars, size: 17, color: p.primary),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      l.maskFind,
                      textAlign: TextAlign.center,
                      style: CaeloTheme.body(p).copyWith(color: p.primary),
                    ),
                  ),
                ],
              ),
            ),
          if (!testing &&
              draft != null &&
              saved != null &&
              draft!.id != saved.id)
            CupertinoButton(
              key: const ValueKey('maskRevert'),
              padding: EdgeInsets.zero,
              onPressed: busy
                  ? null
                  : () => setState(() {
                      draft = null;
                      finishedId = null;
                    }),
              child: Text(
                l.maskRevert,
                style: CaeloTheme.caption(p),
                textAlign: TextAlign.center,
              ),
            ),
          if (complete && latency != null)
            if (servers.selected?.id != node.id)
              CupertinoButton(
                padding: const EdgeInsets.only(top: 8),
                onPressed: busy
                    ? null
                    : () async {
                        final tunnel = context
                            .getInheritedWidgetOfExactType<TunnelScope>()
                            ?.notifier;
                        await servers.select(node);
                        if (mounted) tunnel?.dismissFailure();
                      },
                child: Text(
                  l.maskUse,
                  textAlign: TextAlign.center,
                  style: CaeloTheme.body(p).copyWith(color: p.primary),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l.maskCurrent,
                  textAlign: TextAlign.center,
                  style: CaeloTheme.caption(p),
                ),
              ),
        ],
      ),
    );
  }

  Widget _probePanel(
    ServerSelectionController servers,
    ServerOption node,
    List<ServerOption> nodes,
    AppLocalizations l,
  ) {
    final auto = choice.autoEnabled;
    if (node.id != optionsId) {
      optionsId = node.id;
      _forgetResult();
    }
    if (auto) options ??= servers.profilesFor(node);
    final ru = Localizations.localeOf(context).languageCode == 'ru';
    return FutureBuilder<ServerProfiles>(
      key: ObjectKey(options),
      future: auto ? options : null,
      builder: (context, snapshot) {
        final available = snapshot.data;
        final saved = lastGood ?? available?.saved;
        final profile = draft ?? saved;
        final disabled = available?.disabled == true;
        final loading =
            auto && snapshot.connectionState == ConnectionState.waiting;
        final unsupported =
            auto &&
            !loading &&
            !disabled &&
            (available == null || available.profiles.isEmpty);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CaeloPanel(
              child: Column(
                children: [
                  _ChoiceRow(
                    key: const ValueKey('maskServer'),
                    icon: CupertinoIcons.globe,
                    title: l.maskTestNode,
                    value: _serverName(node),
                    onTap: busy ? null : () => _chooseServer(nodes),
                  ),
                  _Rule(),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: CupertinoActivityIndicator(),
                    )
                  else if (unsupported)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: _Note(
                        snapshot.hasError ? l.maskLoadError : l.maskUnsupported,
                      ),
                    )
                  else ...[
                    if (auto && available != null) ...[
                      _ChoiceRow(
                        key: const ValueKey('maskServerProfile'),
                        icon: CupertinoIcons.slider_horizontal_3,
                        title: l.maskServerProfile,
                        value: disabled
                            ? l.maskNone
                            : profile?.title(ru) ?? l.maskSelectProfile,
                        onTap: busy || disabled
                            ? null
                            : () =>
                                  _pickServerProfile(node, available, profile),
                      ),
                      _Rule(),
                    ],
                    _actions(servers, node, profile, saved, disabled),
                  ],
                ],
              ),
            ),
            if (pathInterrupted)
              _Note(l.maskNetworkChanged)
            else if (!loading && !unsupported)
              _Note(
                !auto || disabled
                    ? l.maskProbeNote
                    : profile != null
                    ? l.maskTestOnlyNote
                    : choice.stabilityEnabled
                    ? l.maskStabilitySearch
                    : l.maskSearchNote,
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = CaeloColors.of(context);
    final servers = context
        .dependOnInheritedWidgetOfExactType<ServerSelectionScope>()
        ?.notifier;
    final tunnel = context
        .dependOnInheritedWidgetOfExactType<TunnelScope>()
        ?.notifier;
    final locked =
        servers?.tunnelActive == true ||
        tunnel?.value.phase.isBusy == true ||
        tunnel?.value.phase == TunnelPhase.connected ||
        tunnel?.value.failure == TunnelFailure.packetTransportStopped;
    final nodes =
        servers?.servers.where((s) => s.connectable).toList() ??
        const <ServerOption>[];
    final preferred =
        testId ??
        (servers?.isAutomatic == true
            ? servers?.active?.id
            : servers?.selected?.id);
    final node =
        nodes.where((s) => s.id == preferred).firstOrNull ?? nodes.firstOrNull;
    final network = NetworkMonitor.instance.current;
    final networkLabel = switch (network) {
      AccessNetwork.wifi => 'Wi-Fi',
      AccessNetwork.mobile => l.maskNetworkMobile,
      _ => null,
    };
    return PopScope(
      canPop: !saving,
      child: CupertinoPageScaffold(
        backgroundColor: p.background,
        navigationBar: CupertinoNavigationBar(
          transitionBetweenRoutes: false,
          middle: Text(l.masking),
          backgroundColor: p.surface1,
        ),
        child: CaeloPageSurface(
          child: SafeArea(
            child: CaeloContentWidth(
              child: catalog == null
                  ? Center(
                      child: loadFailed
                          ? Text(l.maskLoadError)
                          : const CupertinoActivityIndicator(),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(CaeloSpace.md),
                      children: [
                        CaeloPanel(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              MaskGlyph(
                                color: choice.enabled ? p.primary : p.muted,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  choice.enabled
                                      ? l.maskEnabled
                                      : l.maskDisabled,
                                  style: CaeloTheme.body(
                                    p,
                                  ).copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(width: 8),
                              CupertinoSwitch(
                                key: const ValueKey('maskSwitch'),
                                value: choice.enabled,
                                activeTrackColor: p.primary,
                                onChanged: busy
                                    ? null
                                    : (on) => _save(choice.toggle(on)),
                              ),
                            ],
                          ),
                        ),
                        _Note(
                          saveError ? l.maskSaveError : l.maskIntro,
                          error: saveError,
                        ),
                        if (choice.enabled) ...[
                          const SizedBox(height: 10),
                          _autoSwitch(p, l),
                          if (choice.autoEnabled)
                            _Note(
                              choice.stabilityEnabled
                                  ? l.maskStabilityNote
                                  : l.maskAutoNote,
                            )
                          else
                            _defaults(p, l),
                        ],
                        _Header(
                          networkLabel == null
                              ? l.maskProbe
                              : '${l.maskProbe} · $networkLabel',
                        ),
                        if (locked) ...[
                          if (servers?.activeMask case final used?)
                            _Note('${l.maskInUse} · ${_profileName(used, l)}'),
                          _Note(l.maskConnected),
                        ] else if (node == null || servers == null)
                          _Note(l.noServers)
                        else if (network == AccessNetwork.offline)
                          _Note(l.maskNetworkOffline)
                        else
                          _probePanel(servers, node, nodes, l),
                        if (choice.autoEnabled) _defaults(p, l),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfilePicker extends StatefulWidget {
  const _ProfilePicker({
    required this.transport,
    required this.selected,
    required this.profiles,
    this.allowNone = true,
  });
  final MaskTransport transport;
  final String selected;
  final List<MaskProfile> profiles;
  final bool allowNone;
  @override
  State<_ProfilePicker> createState() => _ProfilePickerState();
}

class _ProfilePickerState extends State<_ProfilePicker> {
  String query = '';

  String _details(MaskProfile profile, AppLocalizations l) {
    final o = profile.options;
    final parts = <String>[];
    if (profile.transport == MaskTransport.tcp) {
      if (o['method'] case final String method) {
        parts.add(method == 'tlsrecord' ? 'TLS' : method);
      }
      if (o['positions'] case final List positions) {
        parts.add(positions.join(', '));
      }
      if (o['size'] case final int size) {
        parts.add('$size ${l.maskByte} ×${o['pieces']}');
      }
      if (o['writes'] case final int count) parts.add(l.maskWrites(count));
      if (o['idleSeconds'] case final int seconds) {
        parts.add(l.maskOnResume(seconds));
      }
      if (o['delay'] case final int ms when ms > 0) {
        parts.add('$ms ${l.maskMs}');
      }
    } else {
      if (o['junk'] == true || o['dropJunk'] == true) parts.add('Jc > 0');
      if (o['dropSignatures'] == true) parts.add('I1–I5');
      if (o['paddingMax'] case final int size) parts.add(l.maskPadding(size));
      if (o['spacing'] case final int spacing) {
        parts.add('$spacing ${l.maskMs}');
      }
      if (o['session'] case final Map session) {
        if (session['idleSeconds'] case final int seconds) {
          parts.add(l.maskOnResume(seconds));
        }
        if (session['intervalSeconds'] case final int seconds) {
          parts.add(l.maskInterval(seconds));
        }
      }
      for (final (key, title) in [
        ('before', l.maskBefore),
        ('after', l.maskAfter),
      ]) {
        if (o[key] case final List steps) {
          final names = steps.whereType<Map>().map((s) {
            final sample = s['sample'] == 'default'
                ? 'QUIC'
                : s['sample'].toString().toUpperCase();
            return [
              sample,
              if (s['size'] != null) '${s['size']} ${l.maskByte}',
              if (s['hops'] != null) 'TTL/HL ${s['hops']}',
            ].join(' ');
          });
          parts.add('$title · ${names.join(' → ')}');
        }
      }
      if (o['junk'] != true && (o['resize'] != null || o['extra'] != null)) {
        parts.add('RandomTrailers');
      }
      if (o['resize'] is int && o['resize'] > 0) {
        parts.add('${o['resize']} ${l.maskByte}');
      }
      if (o['delay'] != null) parts.add('${o['delay']} ${l.maskMs}');
      if (o['ttl'] != null || o['fakeTTL'] != null) parts.add('IPv4');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = CaeloColors.of(context);
    final udp = widget.transport == MaskTransport.udp;
    final ru = Localizations.localeOf(context).languageCode == 'ru';
    final fallback = udp ? MaskSelection.defaultUdp : MaskSelection.defaultTcp;
    final items = widget.profiles
        .where(
          (s) => [
            s.title(ru),
            s.id,
            _details(s, l),
          ].join(' ').toLowerCase().contains(query),
        )
        .toList();
    return CupertinoPageScaffold(
      backgroundColor: p.background,
      navigationBar: CupertinoNavigationBar(
        transitionBetweenRoutes: false,
        middle: Text(udp ? l.maskUdpTitle : 'TCP · VLESS'),
        backgroundColor: p.surface1,
      ),
      child: CaeloPageSurface(
        child: SafeArea(
          child: CaeloContentWidth(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: _Note(udp ? l.maskUdpNote : l.maskTcpNote),
                ),
                if (widget.profiles.length > 4)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: CupertinoSearchTextField(
                      placeholder: l.maskSearch,
                      onChanged: (value) =>
                          setState(() => query = value.trim().toLowerCase()),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: items.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0 &&
                          (query.isNotEmpty || !widget.allowNone)) {
                        return items.isEmpty
                            ? _Note(l.maskNoMatches)
                            : const SizedBox.shrink();
                      }
                      final profile = index == 0 ? null : items[index - 1];
                      final id = profile?.id ?? MaskSelection.off;
                      final selected = widget.selected == id;
                      final details = profile == null
                          ? ''
                          : _details(profile, l);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: CupertinoButton(
                          key: ValueKey('mask-$id'),
                          padding: EdgeInsets.zero,
                          onPressed: () => Navigator.pop(context, id),
                          child: Semantics(
                            selected: selected,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: CaeloRadius.controlAll,
                                color: p.surface1,
                                border: Border.all(
                                  color: selected ? p.primary : p.border,
                                  width: selected ? 1.3 : 0.6,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          profile?.title(ru) ?? l.maskNone,
                                          style: CaeloTheme.body(p).copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (profile != null) ...[
                                          const SizedBox(height: 4),
                                          if (id == fallback ||
                                              details.isNotEmpty)
                                            Text(
                                              [
                                                if (id == fallback)
                                                  l.maskDefault,
                                                if (details.isNotEmpty) details,
                                              ].join(' · '),
                                              style: CaeloTheme.caption(p),
                                            ),
                                          Text(
                                            id,
                                            style: CaeloTheme.caption(
                                              p,
                                            ).copyWith(fontSize: 12),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(
                                    selected
                                        ? CupertinoIcons.checkmark_circle_fill
                                        : CupertinoIcons.circle,
                                    size: 21,
                                    color: selected ? p.primary : p.dim,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.onTap,
  });
  final String title;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = CaeloColors.of(context);
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      onPressed: onTap,
      child: Row(
        children: [
          Icon(icon, size: 22, color: p.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: CaeloTheme.caption(p)),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: CaeloTheme.body(
                    p,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          Icon(CupertinoIcons.chevron_right, color: p.dim, size: 18),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.error = false});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final p = CaeloColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(5, 9, 5, 4),
      child: Text(
        text,
        style: CaeloTheme.caption(
          p,
        ).copyWith(height: 1.35, color: error ? p.danger : p.muted),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(5, 17, 5, 8),
    child: Text(
      text.toUpperCase(),
      style: CaeloTheme.sectionHeader(CaeloColors.of(context)),
    ),
  );
}

class _Rule extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    height: .5,
    color: CaeloColors.of(context).border,
    margin: const EdgeInsets.only(left: 16),
  );
}
