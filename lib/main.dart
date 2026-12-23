import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/access_network.dart';
import 'core/android_tunnel_client.dart';
import 'core/account_data.dart';
import 'core/app_link.dart';
import 'core/account_gateway.dart';
import 'core/core_tunnel_client.dart';
import 'core/desktop_updater.dart';
import 'core/update_download.dart';
import 'core/service_client.dart';
import 'core/service_tunnel_client.dart';
import 'core/diagnostics.dart';
import 'core/apple_tunnel_client.dart';
import 'core/settings_store.dart';
import 'core/server_catalog.dart';
import 'core/split_tunnel.dart';
import 'core/subscription_fetcher.dart';
import 'core/subscription_store.dart';
import 'core/tunnel.dart';
import 'core/tunnel_health.dart';
import 'core/tunnel_controller.dart';
import 'l10n/generated/app_localizations.dart';
import 'theme/app_theme.dart';
import 'theme/palette.dart';
import 'ui/home_screen.dart';
import 'ui/update_prompt.dart';
import 'ui/welcome_screen.dart';
import 'ui/window_chrome.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Before the first frame, so that a connection attempted immediately after
  // launch is recorded. Failing to read the preference is not a reason to
  // refuse to start.
  await Diagnostics.load().catchError((_) {});

  // Resolve appearance before the first frame. A saved dark scheme or Russian
  // locale should not briefly render as the system default on every launch.
  var themeMode = CaeloThemeMode.system;
  var localeMode = CaeloLocaleMode.system;
  var accessGranted = false;
  try {
    themeMode = await SettingsStore.themeMode();
  } on Object {
    // Defaults are usable even if the settings directory is unavailable.
  }
  try {
    localeMode = await SettingsStore.localeMode();
  } on Object {
    // Locale failure is independent of theme failure and falls back to the OS.
  }
  try {
    await SettingsStore.migrateSelection();
  } on Object {
    // A choice that stays manual is not worth refusing to start over.
  }
  try {
    accessGranted = await SettingsStore.accessGranted();
  } on Object {
    // A missing or unreadable setting means onboarding has not completed.
  }

  runApp(
    CaeloApp(
      themeMode: themeMode,
      localeMode: localeMode,
      accessGranted: accessGranted,
      appLinks: const PlatformAppLinkSource(),
    ),
  );
}

class CaeloApp extends StatefulWidget {
  const CaeloApp({
    this.themeMode = CaeloThemeMode.system,
    this.localeMode = CaeloLocaleMode.system,
    this.accessGranted = false,
    this.accountGateway = const SubscriptionAccountGateway(),
    this.tunnelClient,
    this.serverCatalog,
    this.appLinks,
    super.key,
  });

  /// Links the app is opened with, `caelo://add?url=…` (#163). The platform's
  /// in the product, set by [main]; none when a test builds the app without
  /// one, where there is no plugin to ask.
  final AppLinkSource? appLinks;

  /// Replaces the platform's tunnel and the subscription-backed server list.
  /// Seams for driving the whole app in a test; null in the product.
  final TunnelClient? tunnelClient;
  final ServerCatalog? serverCatalog;

  final CaeloThemeMode themeMode;
  final CaeloLocaleMode localeMode;
  final bool accessGranted;
  final AccountGateway accountGateway;

  @override
  State<CaeloApp> createState() => _CaeloAppState();
}

class _CaeloAppState extends State<CaeloApp> with WidgetsBindingObserver {
  late CaeloThemeMode _themeMode = widget.themeMode;
  late CaeloLocaleMode _localeMode = widget.localeMode;
  late bool _accessGranted = widget.accessGranted;
  late final TunnelClient _client = widget.tunnelClient ?? _pickClient();
  late final ServerSelectionController _servers = ServerSelectionController(
    widget.serverCatalog ?? SubscriptionServerCatalog(),
    liveXHttp:
        widget.tunnelClient == null &&
        (Platform.isIOS ||
            Platform.isAndroid ||
            (Platform.isWindows && _client is CoreTunnelClient)),
  );

  // The only place a TunnelClient implementation is named. What it dials is
  // decided by the server list right before each connection, so the server the
  // screen shows and the one the tunnel uses cannot drift apart (#101).
  late final TunnelController _controller = TunnelController(
    _client,
    prepare: _servers.prepareConnection,
    alternative: _servers.prepareAlternative,
    automaticSelected: () => _servers.isAutomatic,
    settleAfterDisconnect: Platform.isAndroid
        ? NetworkMonitor.instance.settleAfterVpnStop
        : null,
    health: widget.tunnelClient != null
        ? null
        : Platform.isAndroid
        ? AndroidTunnelClient.deviceHealth()
        : Platform.isIOS
        ? TunnelHealth(
            read: AppleTunnelClient.liveStatus,
            checkProxy: AppleTunnelClient.checkProxy,
          )
        : null,
  );

  /// When subscriptions were last looked at. Coming back to the app is a good
  /// moment to see whether they changed, but not every few seconds.
  DateTime _lastRefresh = DateTime.now();
  static const _refreshOnResumeAfter = Duration(minutes: 15);
  Timer? _periodicRefresh;
  Timer? _connectedCheck;

  /// Dialogs about an incoming link are shown from here: a link can arrive
  /// on any screen, or before the first one has been built.
  final _navigator = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _links;

  /// One link at a time. A second tap while the first is being asked about
  /// would stack two dialogs about two different subscriptions.
  bool _handlingLink = false;

  /// The system tunnel wherever there is one, and the in-process tunnel where
  /// there is not.
  ///
  /// Android, iOS and macOS have a platform arrangement and it is the only path
  /// that can route the machine. On Linux the privileged service does the same
  /// job, and its absence is an ordinary state rather than a fault: someone
  /// running from an AppImage, or on a machine where they cannot install
  /// anything, still gets a working tunnel for this process — and the interface
  /// says which of the two they have.
  ///
  /// Chosen once at launch rather than per connection. A button whose meaning
  /// changes underneath someone — this process now, the whole machine in a
  /// minute — is worse than one that is consistently the lesser thing and says
  /// so.
  static TunnelClient _pickClient() {
    if (Platform.isAndroid) return AndroidTunnelClient();
    if (AppleTunnelClient.isSupported) return AppleTunnelClient();
    if (ServiceClient.isInstalled) return ServiceTunnelClient();
    return CoreTunnelClient();
  }

  @override
  void initState() {
    super.initState();
    // The system scheme can change while the app is open, and the palette is
    // resolved from it.
    WidgetsBinding.instance.addObserver(this);
    NetworkMonitor.instance.addListener(_servers.networkChanged);
    NetworkMonitor.instance.start();
    // The server in use was removed from the subscription: move the tunnel
    // somewhere that still exists rather than leave it on a peer about to
    // vanish (#111).
    _servers.onActiveRemoved = (_) =>
        unawaited(_controller.reconnect(reason: ReconnectReason.serverRemoved));
    // A clearly faster server turned up while connected automatically (#132).
    _servers.onFasterAvailable = (_) =>
        unawaited(_controller.reconnect(reason: ReconnectReason.fasterServer));
    // Check /state once a minute while the app is visible (#111, #124).
    // A provider can revoke a removed node's keys immediately (#121).
    // Fetch the full subscription only when its state has changed.
    _connectedCheck = Timer.periodic(const Duration(minutes: 1), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (!_accessGranted ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        return;
      }
      unawaited(() async {
        await _servers.syncWithSubscriptions();
        // A server refused ten minutes ago may issue now (#126).
        await _provisionAll();
      }());
    });
    _periodicRefresh = Timer.periodic(_refreshOnResumeAfter, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (_accessGranted && state == AppLifecycleState.resumed) {
        unawaited(_loadServers());
      }
    });
    _controller.addListener(_onTunnelChanged);
    _links = widget.appLinks?.links.listen(
      (link) => unawaited(_onAppLink(link)),
      // A platform that cannot deliver links is not a reason to fail.
      onError: (Object error) =>
          Diagnostics.record('app link stream failed', error: error),
    );
    unawaited(_loadServers());
    // After the setting has been read, not before: the updater is handed the
    // answer rather than starting and being corrected.
    unawaited(_startDesktopUpdater());
    // Whatever the last update attempt left behind, now that the installer is
    // certainly finished with it.
    unawaited(UpdateDownload.discardLeftovers());
  }

  void _onTunnelChanged() {
    final phase = _controller.value.phase;
    _servers.tunnelActive =
        phase != TunnelPhase.disconnected && phase != TunnelPhase.failed;
    if (phase == TunnelPhase.connected) unawaited(_servers.rememberActive());
  }

  final _desktopCheckClock = Stopwatch();
  bool _desktopUpdaterStarted = false;

  Future<void> _startDesktopUpdater() async {
    await DesktopUpdater.start();
    if (!mounted) return;
    // Startup already checks. Count from its completion so the initial resumed
    // event cannot launch another check, even if reading Settings was slow.
    _desktopUpdaterStarted = true;
    _desktopCheckClock.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The live ping is asked for only while somebody can see it (#156). An
    // unfocused desktop window is still in view, so only hidden counts.
    _controller.foreground =
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.detached;
    if (state == AppLifecycleState.resumed &&
        DesktopUpdater.isSupported &&
        _desktopUpdaterStarted) {
      // Every return, at most once a minute (#152): coming back from a
      // system dialog counts as a return too.
      // Stopwatch is monotonic: changing the system clock cannot stall checks.
      if (_desktopCheckClock.elapsed >= const Duration(minutes: 1)) {
        _desktopCheckClock.reset();
        unawaited(DesktopUpdater.checkInBackground());
      }
    }
    if (state != AppLifecycleState.resumed || !_accessGranted) return;
    if (DateTime.now().difference(_lastRefresh) < _refreshOnResumeAfter) return;
    unawaited(_loadServers());
  }

  Future<void> _loadServers() async {
    _lastRefresh = DateTime.now();
    if (_accessGranted && _controller.coversWholeMachine) {
      unawaited(SplitStore.instance.refreshDue());
    }
    // Cached nodes make Home useful immediately, including while offline.
    await _servers.load();
    try {
      await SubscriptionFetcher.refreshDue();
      await _servers.load();
      await _provisionAll();
    } on Object catch (error) {
      Diagnostics.record('subscription startup refresh failed', error: error);
    }
  }

  Future<void> _completeOnboarding() async {
    // The gateway has stored the freshly fetched subscription. Reload before
    // exposing Home so its first frame already contains the real node list.
    await _servers.load();
    await setAccessGranted(true);
    // Keys for every other server, behind Home rather than before it (#110).
    unawaited(_provisionAll());
  }

  /// Asks for keys on every server the subscriptions offer and this device
  /// has none for, then shows them.
  Future<void> _provisionAll() => _servers.provisionAll();

  /// A subscription link opened from outside the app (#163).
  ///
  /// Always asks: the link may come from anywhere, and adding it routes the
  /// person's traffic through whoever issued it. The question names the host,
  /// which is the one part of the link a person can recognise.
  ///
  /// Replacing a connected subscription is what Settings → Disconnect account
  /// followed by pasting the new link does, in the safer order: the new link
  /// is accepted first, and the old account is forgotten only once it has
  /// worked. A link that turns out not to work leaves things as they were.
  Future<void> _onAppLink(Uri link) async {
    final invitation = invitationFromAppLink(link);
    if (invitation == null) {
      // Never the link itself: a subscription URL is a bearer secret.
      Diagnostics.record('ignored an app link (${link.scheme}://${link.host})');
      return;
    }
    if (_handlingLink) return;
    _handlingLink = true;
    try {
      final context = await _dialogContext();
      if (context == null || !context.mounted) return;
      final l10n = AppLocalizations.of(context);
      final url = invitation.toString();
      final List<String> known;
      try {
        known = [for (final s in await SubscriptionStore.all()) s.url];
      } on Object {
        return;
      }
      if (!context.mounted) return;
      if (_accessGranted && known.contains(url)) {
        await _tell(context, l10n.linkKnownTitle, l10n.linkKnownMessage);
        return;
      }
      final replacing = _accessGranted;
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: Text(replacing ? l10n.linkReplaceTitle : l10n.linkAddTitle),
          content: Text(
            replacing
                ? l10n.linkReplaceMessage(invitation.host)
                : l10n.linkAddMessage(invitation.host),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(l10n.cancel),
            ),
            CupertinoDialogAction(
              key: const ValueKey('app-link-confirm'),
              isDefaultAction: !replacing,
              isDestructiveAction: replacing,
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(
                replacing ? l10n.linkReplaceConfirm : l10n.linkAddConfirm,
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((route) => route.isFirst);
      unawaited(
        showCupertinoDialog<void>(
          context: context,
          builder: (_) => const Center(
            child: CupertinoActivityIndicator(
              key: ValueKey('app-link-busy'),
              radius: 16,
            ),
          ),
        ),
      );
      String? failure;
      try {
        await widget.accountGateway.acceptInvitation(url);
        if (replacing) await _forgetAllBut(url);
        await _completeOnboarding();
      } on InvalidInvitation {
        failure = l10n.invitationInvalid;
      } on Object catch (error) {
        Diagnostics.record('adding a linked subscription failed', error: error);
        failure = l10n.invitationUnavailable;
      } finally {
        navigator.pop();
      }
      if (failure != null && context.mounted) {
        await _tell(context, l10n.linkFailedTitle, failure);
      }
    } finally {
      _handlingLink = false;
    }
  }

  /// The previous account, now that the new subscription is in: its
  /// subscriptions, its configurations, the server chosen from them.
  Future<void> _forgetAllBut(String url) async {
    if (_controller.value.phase != TunnelPhase.disconnected &&
        _controller.value.phase != TunnelPhase.failed) {
      await _controller.toggle().catchError((_) {});
    }
    await AccountData.forget(
      clearSubscriptions: () async {
        for (final s in await SubscriptionStore.all()) {
          if (s.url != url) await SubscriptionStore.remove(s.id);
        }
      },
    );
    _servers.clear();
    await _controller.refreshConfiguration();
  }

  /// The navigator's context, once there is one. A link that launched the
  /// app arrives before the first frame.
  Future<BuildContext?> _dialogContext() async {
    for (var i = 0; i < 50 && _navigator.currentContext == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _navigator.currentContext;
  }

  Future<void> _tell(BuildContext context, String title, String message) =>
      showCupertinoDialog<void>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(dialog).pop(),
              child: Text(AppLocalizations.of(dialog).done),
            ),
          ],
        ),
      );

  Future<void> setThemeMode(CaeloThemeMode mode) async {
    setState(() => _themeMode = mode);
    await SettingsStore.setThemeMode(mode);
  }

  Future<void> setLocaleMode(CaeloLocaleMode mode) async {
    setState(() => _localeMode = mode);
    await SettingsStore.setLocaleMode(mode);
  }

  Future<void> setAccessGranted(bool granted) async {
    if (!granted) {
      // Forgetting the account forgets what came with it. Leaving the
      // subscriptions and configurations behind is how a second onboarding
      // ended up with two copies of every server (#103).
      if (_controller.value.phase != TunnelPhase.disconnected &&
          _controller.value.phase != TunnelPhase.failed) {
        await _controller.toggle().catchError((_) {});
      }
      await AccountData.forget().catchError((Object error) {
        Diagnostics.record('forgetting account data failed', error: error);
      });
      _servers.clear();
      await _controller.refreshConfiguration();
    }
    setState(() => _accessGranted = granted);
    await SettingsStore.setAccessGranted(granted);
  }

  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NetworkMonitor.instance.removeListener(_servers.networkChanged);
    NetworkMonitor.instance.stop();
    _periodicRefresh?.cancel();
    _connectedCheck?.cancel();
    unawaited(_links?.cancel());
    _controller.removeListener(_onTunnelChanged);
    _controller.dispose();
    _servers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = _themeMode.resolve(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
    WindowChrome.setBrightness(palette.brightness);

    return ThemeModeScope(
      mode: _themeMode,
      onChanged: setThemeMode,
      child: LocaleModeScope(
        mode: _localeMode,
        onChanged: setLocaleMode,
        child: ServerSelectionScope(
          controller: _servers,
          child: AccessScope(
            accessGranted: _accessGranted,
            onChanged: setAccessGranted,
            child: CaeloColors(
              palette: palette,
              child: TunnelScope(
                notifier: _controller,
                child: CupertinoApp(
                  navigatorKey: _navigator,
                  locale: _localeMode.locale,
                  onGenerateTitle: (context) =>
                      AppLocalizations.of(context).appTitle,
                  theme: CaeloTheme.data(palette),
                  localizationsDelegates: const [
                    AppLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                  ],
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: _accessGranted
                      ? const UpdatePrompt(child: HomeScreen())
                      : WelcomeScreen(
                          gateway: widget.accountGateway,
                          onGranted: _completeOnboarding,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AccessScope extends InheritedWidget {
  const AccessScope({
    required this.accessGranted,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final bool accessGranted;
  final Future<void> Function(bool) onChanged;

  static AccessScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AccessScope>();

  @override
  bool updateShouldNotify(AccessScope oldWidget) =>
      accessGranted != oldWidget.accessGranted;
}

/// The saved locale preference. Null locale in [CaeloLocaleMode.system] lets
/// Flutter resolve the operating system locale in the ordinary way.
class LocaleModeScope extends InheritedWidget {
  const LocaleModeScope({
    required this.mode,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final CaeloLocaleMode mode;
  final Future<void> Function(CaeloLocaleMode) onChanged;

  static LocaleModeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocaleModeScope>();

  @override
  bool updateShouldNotify(LocaleModeScope oldWidget) => mode != oldWidget.mode;
}

/// Lets the settings screen read and change the scheme without being handed a
/// callback through every widget between here and there.
class ThemeModeScope extends InheritedWidget {
  const ThemeModeScope({
    required this.mode,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final CaeloThemeMode mode;
  final Future<void> Function(CaeloThemeMode) onChanged;

  static ThemeModeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeModeScope>();

  @override
  bool updateShouldNotify(ThemeModeScope oldWidget) => mode != oldWidget.mode;
}
