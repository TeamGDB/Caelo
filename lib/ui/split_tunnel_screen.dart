import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';

import '../core/split_tunnel.dart';
import '../core/tunnel_controller.dart';
import '../l10n/generated/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import 'widgets/caelo_surface.dart';

class SplitTunnelScreen extends StatefulWidget {
  const SplitTunnelScreen({this.store, this.pickFile, super.key});
  final Future<XFile?> Function()? pickFile;
  final SplitStore? store;

  @override
  State<SplitTunnelScreen> createState() => _SplitTunnelScreenState();
}

enum _Entry { url, manual, domain }

String _counts(SplitSource source) {
  final v6 = source.prefixes.where((p) => p.contains(':')).length;
  return 'IPv4  ${source.prefixes.length - v6}    ·    IPv6  $v6';
}

class _SplitTunnelScreenState extends State<SplitTunnelScreen> {
  late final store = widget.store ?? SplitStore.instance;
  bool busy = false;
  SplitError? error;

  @override
  void initState() {
    super.initState();
    unawaited(
      _run(() async {
        await store.load();
      }),
    );
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await operation();
    } on Object catch (e) {
      if (mounted) {
        setState(() => error = e is SplitError ? e : SplitError.invalid);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _confirm(String title, String action) async {
    final l = AppLocalizations.of(context);
    return await showCupertinoDialog<bool>(
          context: context,
          builder: (context) => CupertinoAlertDialog(
            title: Text(title),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l.cancel),
              ),
              CupertinoDialogAction(
                isDestructiveAction: true,
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _preview(
    SplitSource source, {
    bool adding = false,
    SplitSource? replacing,
  }) async {
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    final action = replacing != null
        ? l.splitReplace
        : adding
        ? l.splitAdd
        : l.done;
    final accepted = await Navigator.push<bool>(
      context,
      CupertinoPageRoute(
        builder: (_) => _AddressPreview(source: source, action: action),
      ),
    );
    if (accepted != true || !mounted) return;
    if (replacing != null) {
      await store.replace(replacing, source.copy(enabled: replacing.enabled));
    } else if (adding) {
      await store.add(source);
    }
  }

  Future<XFile?> _pickFile() => openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'IP',
        extensions: ['txt', 'json', 'list', 'cidr'],
        mimeTypes: [
          'text/plain',
          'application/json',
          'application/octet-stream',
        ],
        uniformTypeIdentifiers: [
          'public.json',
          'public.plain-text',
          'public.data',
        ],
      ),
    ],
  );

  Future<void> _importFile([SplitSource? previous]) async {
    final file = await (widget.pickFile ?? _pickFile)();
    if (file == null || !mounted) return;
    final source = await store.importer.read(file.name, file.openRead());
    await _preview(source, adding: previous == null, replacing: previous);
  }

  Future<void> _enter(_Entry kind) async {
    final l = AppLocalizations.of(context);
    final (title, hint, placeholder) = switch (kind) {
      _Entry.url => (l.splitLink, l.splitLinkHint, 'https://'),
      _Entry.manual => (l.splitManual, l.splitManualHint, '192.0.2.0/24'),
      _Entry.domain => (l.splitDomain, l.splitDomainHint, 'example.org'),
    };
    var input = '';
    final value = await showCupertinoDialog<String>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Column(
          children: [
            const SizedBox(height: 8),
            Text(hint),
            const SizedBox(height: 12),
            CupertinoTextField(
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              // Ссылка может содержать личный параметр доступа к списку.
              enableIMEPersonalizedLearning: false,
              autofillHints: null,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              keyboardType: kind == _Entry.manual
                  ? TextInputType.multiline
                  : TextInputType.url,
              minLines: kind == _Entry.manual ? 3 : 1,
              maxLines: kind == _Entry.manual ? 6 : 2,
              padding: const EdgeInsets.all(10),
              placeholder: placeholder,
              onChanged: (text) => input = text,
            ),
          ],
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, input.trim()),
            child: Text(l.splitPreview),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    await _run(() async {
      final source = await switch (kind) {
        _Entry.url => store.importer.fetch(splitListUri(value)),
        _Entry.manual => store.importer.read(
          value.split(RegExp(r'[\s,]')).first,
          Stream.value(utf8.encode(value)),
        ),
        _Entry.domain => store.importer.domain(value),
      };
      await _preview(source, adding: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = CaeloColors.of(context);
    final available =
        context
            .getInheritedWidgetOfExactType<TunnelScope>()
            ?.notifier
            ?.coversWholeMachine ??
        true;
    return CupertinoPageScaffold(
      backgroundColor: p.background,
      navigationBar: CupertinoNavigationBar(
        transitionBetweenRoutes: false,
        middle: Text(l.splitTitle),
        backgroundColor: p.surface1,
        trailing: busy ? const CupertinoActivityIndicator() : null,
      ),
      child: CaeloPageSurface(
        child: SafeArea(
          child: CaeloContentWidth(
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) {
                final s = store.value;
                final problem = switch (error) {
                  SplitError.url => l.splitInvalidUrl,
                  SplitError.lookup => l.splitLookup,
                  SplitError.download => l.splitDownload,
                  SplitError.invalid => l.splitInvalid,
                  SplitError.limit => l.splitLimit,
                  SplitError.storage => l.splitStorage,
                  null => null,
                };
                return Column(
                  children: [
                    if (problem != null)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            problem,
                            style: CaeloTheme.caption(
                              p,
                            ).copyWith(color: p.danger),
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(CaeloSpace.md),
                        children: [
                          if (!available)
                            Text(l.splitSystem, style: CaeloTheme.body(p))
                          else if (s == null && error != null)
                            CupertinoButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      if (await _confirm(
                                            l.splitConfirmReset,
                                            l.splitReset,
                                          ) &&
                                          mounted) {
                                        await _run(
                                          () => store.edit(
                                            (_) => const SplitSettings(),
                                            reset: true,
                                          ),
                                        );
                                      }
                                    },
                              child: Text(l.splitReset),
                            )
                          else if (s != null) ...[
                            CaeloPanel(
                              child: Column(
                                children: [
                                  _Tile(
                                    title: l.splitEnable,
                                    trailing: CupertinoSwitch(
                                      key: const ValueKey('splitEnabled'),
                                      value: s.enabled,
                                      onChanged: busy || !s.hasSelection
                                          ? null
                                          : (v) => _run(
                                              () => store.edit(
                                                (s) => s.copy(enabled: v),
                                              ),
                                            ),
                                    ),
                                  ),
                                  for (final mode in SplitMode.values)
                                    Semantics(
                                      selected: s.mode == mode,
                                      child: _Tile(
                                        key: ValueKey('split-${mode.name}'),
                                        title: mode == SplitMode.direct
                                            ? l.splitDirect
                                            : l.splitOnly,
                                        hint: mode == SplitMode.direct
                                            ? l.splitDirectHint
                                            : l.splitOnlyHint,
                                        icon: s.mode == mode
                                            ? CupertinoIcons
                                                  .check_mark_circled_solid
                                            : CupertinoIcons.circle,
                                        tint: s.mode == mode
                                            ? p.primary
                                            : p.dim,
                                        onTap: busy
                                            ? null
                                            : () => _run(
                                                () => store.edit(
                                                  (s) => s.copy(mode: mode),
                                                ),
                                              ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            _Caption(
                              s.hasSelection ? l.splitWhen : l.splitEmpty,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
                              child: Text(
                                l.splitLists.toUpperCase(),
                                style: CaeloTheme.sectionHeader(p),
                              ),
                            ),
                            for (final source in s.sources) _sourceCard(source),
                            CaeloPanel(
                              child: Column(
                                children: [
                                  _Tile(
                                    title: l.splitLink,
                                    icon: CupertinoIcons.link,
                                    onTap: busy
                                        ? null
                                        : () => _enter(_Entry.url),
                                  ),
                                  _Tile(
                                    title: l.splitFile,
                                    icon: CupertinoIcons.folder,
                                    onTap: busy
                                        ? null
                                        : () => _run(_importFile),
                                  ),
                                  _Tile(
                                    title: l.splitManual,
                                    icon: CupertinoIcons.pencil,
                                    onTap: busy
                                        ? null
                                        : () => _enter(_Entry.manual),
                                  ),
                                  _Tile(
                                    title: l.splitDomain,
                                    icon: CupertinoIcons.globe,
                                    onTap: busy
                                        ? null
                                        : () => _enter(_Entry.domain),
                                  ),
                                ],
                              ),
                            ),
                            _Caption(l.splitFormats),
                            if (s.sources.any((s) => s.url != null)) ...[
                              const SizedBox(height: 20),
                              CaeloPanel(
                                child: _Tile(
                                  title: l.splitAuto,
                                  trailing: CupertinoSwitch(
                                    value: s.automatic,
                                    onChanged: busy
                                        ? null
                                        : (v) => _run(
                                            () => store.edit(
                                              (s) => s.copy(automatic: v),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                              _Caption(l.splitAutoHint),
                            ],
                            _Caption(l.splitScope),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _sourceCard(SplitSource source) {
    final l = AppLocalizations.of(context);
    final p = CaeloColors.of(context);
    final date = source.updated.toLocal();
    final saved =
        '${date.day}.${date.month}.${date.year}  ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
    return CaeloPanel(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Tile(
            title: source.name,
            hint: _counts(source),
            trailing: CupertinoSwitch(
              value: source.enabled,
              onChanged: busy
                  ? null
                  : (v) => _run(
                      () => store.replace(source, source.copy(enabled: v)),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('${l.splitSaved} $saved', style: CaeloTheme.caption(p)),
          ),
          if (source.failedAt != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                l.splitStale,
                style: CaeloTheme.caption(p).copyWith(color: p.danger),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    children: [
                      CupertinoButton(
                        sizeStyle: CupertinoButtonSize.small,
                        onPressed: busy ? null : () => _preview(source),
                        child: Text(l.splitPreview),
                      ),
                      if (source.url != null)
                        CupertinoButton(
                          sizeStyle: CupertinoButtonSize.small,
                          onPressed: busy
                              ? null
                              : () => _run(() => store.refresh(source)),
                          child: Text(l.splitRefresh),
                        )
                      else
                        CupertinoButton(
                          sizeStyle: CupertinoButtonSize.small,
                          onPressed: busy
                              ? null
                              : () => _run(() => _importFile(source)),
                          child: Text(l.splitReplaceFile),
                        ),
                    ],
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: busy
                      ? null
                      : () => _run(() async {
                          if (await _confirm(l.splitRemove, l.remove)) {
                            await store.replace(source, null);
                          }
                        }),
                  child: Icon(
                    CupertinoIcons.trash,
                    size: 19,
                    color: p.danger,
                    semanticLabel: l.remove,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    this.hint,
    this.icon,
    this.tint,
    this.trailing,
    this.onTap,
    super.key,
  });
  final String title;
  final String? hint;
  final IconData? icon;
  final Color? tint;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = CaeloColors.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, color: tint ?? p.primary, size: 21),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: CaeloTheme.body(p),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (hint != null) ...[
                  const SizedBox(height: 3),
                  Text(hint!, style: CaeloTheme.caption(p)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
    return trailing != null
        ? row
        : CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: onTap,
            child: row,
          );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 9, 4, 0),
    child: Text(text, style: CaeloTheme.caption(CaeloColors.of(context))),
  );
}

class _AddressPreview extends StatelessWidget {
  const _AddressPreview({required this.source, required this.action});
  final SplitSource source;
  final String action;

  Future<void> _checkAddress(BuildContext context) async {
    final l = AppLocalizations.of(context);
    var input = '';
    String? result;
    await showCupertinoDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          void check() {
            update(() {
              try {
                result = source.prefixFor(input) ?? l.splitNoMatch;
              } on SplitError {
                result = l.splitBadIP;
              }
            });
          }

          return CupertinoAlertDialog(
            title: Text(l.splitCheckIP),
            content: Column(
              children: [
                const SizedBox(height: 12),
                CupertinoTextField(
                  autofocus: true,
                  placeholder: '192.0.2.1',
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (value) {
                    input = value;
                    if (result != null) update(() => result = null);
                  },
                  onSubmitted: (_) => check(),
                ),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(result!)),
                  ),
              ],
            ),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(context),
                child: Text(l.done),
              ),
              CupertinoDialogAction(onPressed: check, child: Text(l.splitFind)),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = CaeloColors.of(context);
    final l = AppLocalizations.of(context);
    return CupertinoPageScaffold(
      backgroundColor: p.background,
      navigationBar: CupertinoNavigationBar(
        transitionBetweenRoutes: false,
        middle: Text(l.splitPreview),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => _checkAddress(context),
          child: Icon(CupertinoIcons.search, semanticLabel: l.splitCheckIP),
        ),
        backgroundColor: p.surface1,
      ),
      child: CaeloPageSurface(
        child: SafeArea(
          child: CaeloContentWidth(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    source.name,
                    style: CaeloTheme.title(p),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(_counts(source), style: CaeloTheme.rowValue(p)),
                  _Caption(l.splitScope),
                  const SizedBox(height: 16),
                  Expanded(
                    child: CaeloPanel(
                      child: CupertinoScrollbar(
                        child: ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: source.prefixes.length,
                          itemBuilder: (context, index) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Text(
                              source.prefixes[index],
                              style: CaeloTheme.body(p),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  CupertinoButton.filled(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
