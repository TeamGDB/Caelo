import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/diagnostics.dart';
import '../core/tunnel_controller.dart';
import '../core/tunnel_health.dart';
import '../l10n/generated/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import 'widgets/caelo_surface.dart';
import 'traffic_labels.dart';

/// The diagnostic log, as it is being written.
///
/// Monospaced and unadorned on purpose: this is meant to be read by whoever is
/// helping, and formatting that looks tidy on screen tends to survive badly
/// once it has been copied into a message.
class LogScreen extends StatefulWidget {
  const LogScreen({super.key});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  final _scroll = ScrollController();

  StreamSubscription<void>? _watch;
  List<String> _lines = const [];
  String? _notice;
  final _shareAnchor = GlobalKey();
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    // On iOS the interesting lines live in another process and have to be
    // fetched rather than read.
    unawaited(Diagnostics.refreshFromExtension());
    // The interesting moment is usually happening right now — someone opens
    // this and then presses connect on another screen.
    _watch = Diagnostics.changes.listen((_) => _refresh());
  }

  @override
  void dispose() {
    _watch?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => _lines = Diagnostics.merged());

    // Follow the tail, but only from the tail: someone scrolled up is reading
    // something, and yanking them back down is the rudest thing a log view can
    // do.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.pixels > position.maxScrollExtent - 120) {
        _scroll.jumpTo(position.maxScrollExtent);
      }
    });
  }

  Future<void> _flash(String message) async {
    if (!mounted) return;
    setState(() => _notice = message);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _notice = null);
  }

  Future<void> _copy(AppLocalizations l10n) async {
    await Clipboard.setData(
      ClipboardData(text: await Diagnostics.render(summary: _summary(l10n))),
    );
    await _flash(l10n.logCopied);
  }

  Future<void> _share(AppLocalizations l10n) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final file = await Diagnostics.export(summary: _summary(l10n));
      if (!mounted) return;
      final anchor =
          _shareAnchor.currentContext?.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/plain')],
          subject: 'Caelo diagnostic log',
          sharePositionOrigin: anchor == null
              ? null
              : anchor.localToGlobal(Offset.zero) & anchor.size,
        ),
      );
    } on Object {
      // Sharing can be declined or unavailable, and neither is worth an
      // exception the user cannot act on. The clipboard is still there.
      await _flash(l10n.logShareError);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _clear(AppLocalizations l10n) async {
    await Diagnostics.clear();
    if (!mounted) return;
    _refresh();
    await _flash(l10n.logCleared);
  }

  String? _summary(AppLocalizations l) {
    final monitor = context
        .getInheritedWidgetOfExactType<TunnelScope>()
        ?.notifier
        ?.health;
    final last = Diagnostics.lastTrafficState;
    final explanation = switch (Diagnostics.lastTrafficReason) {
      'proxy_ok_device_failed' => l.trafficDeviceFailed,
      'proxy_and_device_failed' => l.trafficBothFailed,
      'tun_without_upstream' => l.trafficEngineStalled,
      'no_return_traffic' => l.trafficOutboundOnly,
      'no_tunnel_activity' => l.trafficNoPackets,
      'only_ip_responded' => l.trafficOnlyIP,
      'https_unavailable' => l.trafficHttpsFailure,
      _ => null,
    };
    if (monitor != null && monitor.active) {
      if (last == monitor.value.name && explanation != null) return explanation;
      return monitor.value.detail(l);
    }
    if (last == null) return null;
    final state = TrafficState.values.where((s) => s.name == last).firstOrNull;
    return state == null
        ? null
        : '${l.trafficLast} · ${explanation ?? state.detail(l)}';
  }

  Widget _overview(AppLocalizations l, CaeloPalette p, TunnelHealth? health) {
    Widget content() {
      final text = _summary(l);
      return CaeloPanel(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (text != null) ...[
              Text(
                text,
                style: CaeloTheme.body(p).copyWith(
                  color: health?.value.warning == true
                      ? p.danger
                      : p.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              Diagnostics.enabled ? l.logIntro : l.logDisabled,
              style: CaeloTheme.caption(p),
            ),
            if (health != null && health.active)
              CupertinoButton(
                key: const ValueKey('trafficTest'),
                onPressed:
                    health.checking || health.value == TrafficState.offline
                    ? null
                    : () async {
                        await health.check(manual: true);
                        await Diagnostics.refreshFromExtension();
                      },
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  l.trafficTest,
                  style: CaeloTheme.body(p).copyWith(color: p.primary),
                ),
              ),
          ],
        ),
      );
    }

    if (health == null) return content();
    return ValueListenableBuilder<TrafficState>(
      valueListenable: health,
      builder: (_, _, _) => content(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CaeloColors.of(context);
    final l10n = AppLocalizations.of(context);
    final health = context
        .dependOnInheritedWidgetOfExactType<TunnelScope>()
        ?.notifier
        ?.health;

    return CupertinoPageScaffold(
      backgroundColor: palette.background,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface1,
        border: Border(bottom: BorderSide(color: palette.border, width: 0)),
        middle: Text(l10n.diagnosticLog),
        trailing: CupertinoButton(
          key: _shareAnchor,
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          onPressed: !Diagnostics.enabled || _exporting
              ? null
              : () => _share(l10n),
          child: Icon(
            CupertinoIcons.square_arrow_up,
            size: 20,
            color: palette.accent,
            semanticLabel: l10n.logExport,
          ),
        ),
      ),
      child: CaeloPageSurface(
        child: SafeArea(
          child: CaeloContentWidth(
            child: Column(
              children: [
                _overview(l10n, palette, health),
                Expanded(
                  child: CaeloPanel(
                    margin: const EdgeInsets.all(CaeloSpace.md),
                    radius: CaeloRadius.controlAll,
                    child: _lines.isEmpty
                        ? Center(
                            child: Text(
                              Diagnostics.enabled
                                  ? l10n.logEmpty
                                  : l10n.logDisabled,
                              textAlign: TextAlign.center,
                              style: CaeloTheme.caption(palette),
                            ),
                          )
                        : CupertinoScrollbar(
                            controller: _scroll,
                            child: ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.all(CaeloSpace.sm),
                              itemCount: _lines.length,
                              itemBuilder: (context, index) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 1,
                                ),
                                child: Text(
                                  _lines[index],
                                  style: TextStyle(
                                    color:
                                        RegExp(
                                          r'error|result=failed|result=timeout|state=(noReply|dns|unverified)|result=http_failed',
                                        ).hasMatch(_lines[index])
                                        ? palette.danger
                                        : palette.foreground,
                                    fontSize: 11,
                                    fontFamily: 'Menlo',
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CaeloSpace.sm),
                    child: Text(
                      _notice!,
                      style: CaeloTheme.caption(
                        palette,
                      ).copyWith(color: palette.accent),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CaeloSpace.md,
                    0,
                    CaeloSpace.md,
                    CaeloSpace.md,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CupertinoButton(
                        minimumSize: const Size(
                          CaeloSize.minimumTarget,
                          CaeloSize.minimumTarget,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: Diagnostics.enabled
                            ? () => _copy(l10n)
                            : null,
                        child: Text(
                          l10n.logCopy,
                          style: CaeloTheme.caption(
                            palette,
                          ).copyWith(color: palette.accent, fontSize: 15),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: !Diagnostics.enabled || _exporting
                            ? null
                            : () => _share(l10n),
                        child: Text(
                          l10n.logExport,
                          style: CaeloTheme.caption(
                            palette,
                          ).copyWith(color: palette.primary, fontSize: 15),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(
                          CaeloSize.minimumTarget,
                          CaeloSize.minimumTarget,
                        ),
                        onPressed: () => _clear(l10n),
                        child: Text(
                          l10n.logClear,
                          style: CaeloTheme.caption(
                            palette,
                          ).copyWith(color: palette.danger, fontSize: 15),
                        ),
                      ),
                    ],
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
