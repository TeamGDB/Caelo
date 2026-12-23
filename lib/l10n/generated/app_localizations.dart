import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// No description provided for @splitTitle.
  ///
  /// In en, this message translates to:
  /// **'Split tunneling'**
  String get splitTitle;

  /// No description provided for @splitRejected.
  ///
  /// In en, this message translates to:
  /// **'Could not apply routing rules. Choose a smaller list or disable split tunneling.'**
  String get splitRejected;

  /// No description provided for @splitEnable.
  ///
  /// In en, this message translates to:
  /// **'Use split tunneling'**
  String get splitEnable;

  /// No description provided for @splitOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get splitOn;

  /// No description provided for @splitOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get splitOff;

  /// No description provided for @splitWhen.
  ///
  /// In en, this message translates to:
  /// **'Changes apply the next time you connect from Caelo.'**
  String get splitWhen;

  /// No description provided for @splitEmpty.
  ///
  /// In en, this message translates to:
  /// **'Add a list below, then turn on split tunneling.'**
  String get splitEmpty;

  /// No description provided for @splitDirect.
  ///
  /// In en, this message translates to:
  /// **'Send listed IPs directly'**
  String get splitDirect;

  /// No description provided for @splitDirectHint.
  ///
  /// In en, this message translates to:
  /// **'Other destinations use the VPN.'**
  String get splitDirectHint;

  /// No description provided for @splitOnly.
  ///
  /// In en, this message translates to:
  /// **'Only listed IPs use the VPN'**
  String get splitOnly;

  /// No description provided for @splitOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Everything else goes directly.'**
  String get splitOnlyHint;

  /// No description provided for @splitScope.
  ///
  /// In en, this message translates to:
  /// **'Matches IP addresses. A network may include other sites that share those addresses. VPN DNS stays in the tunnel.'**
  String get splitScope;

  /// No description provided for @splitLists.
  ///
  /// In en, this message translates to:
  /// **'Destination lists'**
  String get splitLists;

  /// No description provided for @splitLink.
  ///
  /// In en, this message translates to:
  /// **'Add a link'**
  String get splitLink;

  /// No description provided for @splitLinkHint.
  ///
  /// In en, this message translates to:
  /// **'Paste a direct HTTPS link to a JSON or text list. Caelo saves the link only when you add the list.'**
  String get splitLinkHint;

  /// No description provided for @splitReplaceFile.
  ///
  /// In en, this message translates to:
  /// **'Replace from file'**
  String get splitReplaceFile;

  /// No description provided for @splitReplace.
  ///
  /// In en, this message translates to:
  /// **'Replace list'**
  String get splitReplace;

  /// No description provided for @splitCheckIP.
  ///
  /// In en, this message translates to:
  /// **'Find an IP in this list'**
  String get splitCheckIP;

  /// No description provided for @splitFind.
  ///
  /// In en, this message translates to:
  /// **'Find'**
  String get splitFind;

  /// No description provided for @splitNoMatch.
  ///
  /// In en, this message translates to:
  /// **'This address is not in the list.'**
  String get splitNoMatch;

  /// No description provided for @splitBadIP.
  ///
  /// In en, this message translates to:
  /// **'Enter an IPv4 or IPv6 address.'**
  String get splitBadIP;

  /// No description provided for @splitFile.
  ///
  /// In en, this message translates to:
  /// **'Import a file'**
  String get splitFile;

  /// No description provided for @splitManual.
  ///
  /// In en, this message translates to:
  /// **'Enter addresses'**
  String get splitManual;

  /// No description provided for @splitDomain.
  ///
  /// In en, this message translates to:
  /// **'Look up a domain'**
  String get splitDomain;

  /// No description provided for @splitDomainHint.
  ///
  /// In en, this message translates to:
  /// **'Caelo will ask the current DNS resolver for this domain. Only the IP addresses shown in the preview will be saved. They may change.'**
  String get splitDomainHint;

  /// No description provided for @splitManualHint.
  ///
  /// In en, this message translates to:
  /// **'Enter IP addresses or CIDR networks, one per line.'**
  String get splitManualHint;

  /// No description provided for @splitFormats.
  ///
  /// In en, this message translates to:
  /// **'JSON lists, sing-box ip_cidr or plain text with IP addresses and CIDR networks. Up to 64 MiB per file.'**
  String get splitFormats;

  /// No description provided for @splitPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get splitPreview;

  /// No description provided for @splitAdd.
  ///
  /// In en, this message translates to:
  /// **'Add list'**
  String get splitAdd;

  /// No description provided for @splitRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove this list?'**
  String get splitRemove;

  /// No description provided for @splitAuto.
  ///
  /// In en, this message translates to:
  /// **'Refresh daily'**
  String get splitAuto;

  /// No description provided for @splitAutoHint.
  ///
  /// In en, this message translates to:
  /// **'While Caelo is open, enabled links refresh once a day. Files stay local.'**
  String get splitAutoHint;

  /// No description provided for @splitRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get splitRefresh;

  /// No description provided for @splitStale.
  ///
  /// In en, this message translates to:
  /// **'Refresh failed. Using the last saved list.'**
  String get splitStale;

  /// No description provided for @splitSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get splitSaved;

  /// No description provided for @splitInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Enter an HTTPS list link without a login or password.'**
  String get splitInvalidUrl;

  /// No description provided for @splitInvalid.
  ///
  /// In en, this message translates to:
  /// **'No usable IP list. Check the file format and network prefixes.'**
  String get splitInvalid;

  /// No description provided for @splitDownload.
  ///
  /// In en, this message translates to:
  /// **'Could not download the list. Check the link and connection.'**
  String get splitDownload;

  /// No description provided for @splitLookup.
  ///
  /// In en, this message translates to:
  /// **'Could not resolve this domain.'**
  String get splitLookup;

  /// No description provided for @splitLimit.
  ///
  /// In en, this message translates to:
  /// **'Use up to 32 lists, 64 MiB per file and 8,192 active prefixes. Try selecting fewer services.'**
  String get splitLimit;

  /// No description provided for @splitStorage.
  ///
  /// In en, this message translates to:
  /// **'Could not read or save the routing settings on this device.'**
  String get splitStorage;

  /// No description provided for @splitReset.
  ///
  /// In en, this message translates to:
  /// **'Reset routing settings'**
  String get splitReset;

  /// No description provided for @splitConfirmReset.
  ///
  /// In en, this message translates to:
  /// **'Remove all saved lists and turn off split tunneling?'**
  String get splitConfirmReset;

  /// No description provided for @splitSystem.
  ///
  /// In en, this message translates to:
  /// **'Split tunneling requires the Caelo system VPN service. This installation only connects the app.'**
  String get splitSystem;

  /// The application name. Not translated.
  ///
  /// In en, this message translates to:
  /// **'Caelo'**
  String get appTitle;

  /// No description provided for @welcome.
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get welcome;

  /// No description provided for @welcomeExplanation.
  ///
  /// In en, this message translates to:
  /// **'Paste an invitation link to connect your account and receive its servers and configurations.'**
  String get welcomeExplanation;

  /// No description provided for @invitationPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'https://…'**
  String get invitationPlaceholder;

  /// No description provided for @invitationEmpty.
  ///
  /// In en, this message translates to:
  /// **'Paste an invitation link'**
  String get invitationEmpty;

  /// No description provided for @invitationInvalid.
  ///
  /// In en, this message translates to:
  /// **'Check the invitation link'**
  String get invitationInvalid;

  /// No description provided for @invitationUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not check the invitation right now'**
  String get invitationUnavailable;

  /// No description provided for @continueAction.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueAction;

  /// Dismisses a dialog without doing anything.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @qrLogin.
  ///
  /// In en, this message translates to:
  /// **'Sign in with QR'**
  String get qrLogin;

  /// No description provided for @importOwnConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Import your own configuration file'**
  String get importOwnConfiguration;

  /// No description provided for @configurationFileInvalid.
  ///
  /// In en, this message translates to:
  /// **'Choose a valid WireGuard .conf file'**
  String get configurationFileInvalid;

  /// No description provided for @forgetAccount.
  ///
  /// In en, this message translates to:
  /// **'Disconnect account'**
  String get forgetAccount;

  /// No description provided for @selectedServer.
  ///
  /// In en, this message translates to:
  /// **'Current server'**
  String get selectedServer;

  /// No description provided for @chooseServer.
  ///
  /// In en, this message translates to:
  /// **'Choose server'**
  String get chooseServer;

  /// Main screen status, tunnel is down and idle.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get statusDisconnected;

  /// Main screen status, a connection attempt is in progress.
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get statusConnecting;

  /// Main screen status, traffic is going through the tunnel.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get statusConnected;

  /// Main screen status, the tunnel is being torn down.
  ///
  /// In en, this message translates to:
  /// **'Disconnecting'**
  String get statusDisconnecting;

  /// Main screen status, the attempt failed and we gave up.
  ///
  /// In en, this message translates to:
  /// **'Could not connect'**
  String get statusFailed;

  /// Shown under the main button when the privileged service speaks an older protocol than the app. Retrying will not help; the service is replaced by installing.
  ///
  /// In en, this message translates to:
  /// **'The Caelo background service is older than this app. Reinstall Caelo to update it.'**
  String get serviceOlderThanApp;

  /// Shown under the main button when the privileged service was updated and the app was not, which happens when a package manager upgraded one half.
  ///
  /// In en, this message translates to:
  /// **'This app is older than the Caelo background service. Update Caelo.'**
  String get appOlderThanService;

  /// Accessibility label for the main button when disconnected.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// Accessibility label for the main button when connected.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// Small text under the status naming the node in use.
  ///
  /// In en, this message translates to:
  /// **'via {node}'**
  String viaNode(String node);

  /// Small text naming the protocol and its round-trip time.
  ///
  /// In en, this message translates to:
  /// **'{protocol} · {ping} ms'**
  String protocolAndPing(String protocol, int ping);

  /// Label above the real node reported by the core on Home.
  ///
  /// In en, this message translates to:
  /// **'Current connection'**
  String get currentConnection;

  /// Shown while the subscription is issuing keys for a server somebody just chose.
  ///
  /// In en, this message translates to:
  /// **'Preparing a connection…'**
  String get serverPreparing;

  /// Measured round-trip latency reported by the core.
  ///
  /// In en, this message translates to:
  /// **'{ping} ms'**
  String latency(int ping);

  /// Shown instead of a node name when nothing is configured.
  ///
  /// In en, this message translates to:
  /// **'No subscription yet'**
  String get noSubscription;

  /// Button that opens the subscription link entry.
  ///
  /// In en, this message translates to:
  /// **'Add subscription'**
  String get addSubscription;

  /// Shown under the status when no tunnel configuration has been added.
  ///
  /// In en, this message translates to:
  /// **'No configuration yet'**
  String get noConfig;

  /// Settings row for the AmneziaWG .conf the app connects with.
  ///
  /// In en, this message translates to:
  /// **'Configuration'**
  String get configuration;

  /// No description provided for @configurationName.
  ///
  /// In en, this message translates to:
  /// **'Configuration name'**
  String get configurationName;

  /// No description provided for @configurationEmoji.
  ///
  /// In en, this message translates to:
  /// **'Flag or emoji'**
  String get configurationEmoji;

  /// No description provided for @configurationDescription.
  ///
  /// In en, this message translates to:
  /// **'Server description'**
  String get configurationDescription;

  /// No description provided for @customServerDescription.
  ///
  /// In en, this message translates to:
  /// **'User configuration'**
  String get customServerDescription;

  /// No description provided for @configurationEmpty.
  ///
  /// In en, this message translates to:
  /// **'Paste a configuration'**
  String get configurationEmpty;

  /// No description provided for @addConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Add configuration'**
  String get addConfiguration;

  /// No description provided for @customConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Custom config'**
  String get customConfiguration;

  /// Value shown for the configuration row when one has been saved.
  ///
  /// In en, this message translates to:
  /// **'Installed'**
  String get configurationInstalled;

  /// Value shown for the configuration row when nothing has been saved.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get configurationNone;

  /// Placeholder in the configuration editor.
  ///
  /// In en, this message translates to:
  /// **'Paste an AmneziaWG .conf here'**
  String get configurationPlaceholder;

  /// Shown under the configuration editor. The private key is written to disk in the clear.
  ///
  /// In en, this message translates to:
  /// **'Stored unencrypted in the app\'s container. Use a key you are willing to rotate.'**
  String get configurationWarning;

  /// Saves the pasted configuration.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Deletes the stored configuration.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// Shown while connected. The tunnel runs on a userspace stack, so it carries no traffic from other applications.
  ///
  /// In en, this message translates to:
  /// **'This process only — other apps are not routed yet'**
  String get localTunnelOnly;

  /// Action that discards the current node and picks another one.
  ///
  /// In en, this message translates to:
  /// **'Reconnect differently'**
  String get reconnectDifferently;

  /// Settings screen title and the button that opens it.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Settings section for subscription links.
  ///
  /// In en, this message translates to:
  /// **'Subscriptions'**
  String get subscriptions;

  /// Settings row for the interface language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get appearanceLanguage;

  /// Language option that follows the operating system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// Always use the Russian interface locale.
  ///
  /// In en, this message translates to:
  /// **'Russian'**
  String get languageRussian;

  /// Always use the English interface locale.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// Settings section with version and licence information.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// Settings row showing the application version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// Settings row showing the version of the Go core the app is linked against.
  ///
  /// In en, this message translates to:
  /// **'Core'**
  String get core;

  /// Shown in place of a core version when the library could not be loaded.
  ///
  /// In en, this message translates to:
  /// **'not loaded'**
  String get coreUnavailable;

  /// Settings row showing the licence the app ships under.
  ///
  /// In en, this message translates to:
  /// **'Licence'**
  String get licence;

  /// Settings row linking to the public repository.
  ///
  /// In en, this message translates to:
  /// **'Source code'**
  String get sourceCode;

  /// Closes a sheet or a modal screen.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// Settings row for the light/dark colour scheme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// Follow the operating system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// Always the light scheme.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// Always the dark scheme.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// Settings section holding the theme and the language.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @masking.
  ///
  /// In en, this message translates to:
  /// **'Masking'**
  String get masking;

  /// No description provided for @maskGroup.
  ///
  /// In en, this message translates to:
  /// **'Connection'**
  String get maskGroup;

  /// No description provided for @maskEnabled.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get maskEnabled;

  /// No description provided for @maskDisabled.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get maskDisabled;

  /// No description provided for @maskServerProfile.
  ///
  /// In en, this message translates to:
  /// **'Server profile'**
  String get maskServerProfile;

  /// No description provided for @maskSelectProfile.
  ///
  /// In en, this message translates to:
  /// **'Choose manually'**
  String get maskSelectProfile;

  /// No description provided for @maskTestProfile.
  ///
  /// In en, this message translates to:
  /// **'Test profile'**
  String get maskTestProfile;

  /// No description provided for @maskTestOnlyNote.
  ///
  /// In en, this message translates to:
  /// **'Only this profile will be tested. If it works, Caelo will remember it for this server.'**
  String get maskTestOnlyNote;

  /// No description provided for @maskTestOnlyFailed.
  ///
  /// In en, this message translates to:
  /// **'The profile failed the test. Saved settings are unchanged.'**
  String get maskTestOnlyFailed;

  /// No description provided for @maskRevert.
  ///
  /// In en, this message translates to:
  /// **'Restore saved profile'**
  String get maskRevert;

  /// No description provided for @maskNetworkChanged.
  ///
  /// In en, this message translates to:
  /// **'The network changed. Run the test again.'**
  String get maskNetworkChanged;

  /// No description provided for @maskNetworkMobile.
  ///
  /// In en, this message translates to:
  /// **'Mobile data'**
  String get maskNetworkMobile;

  /// No description provided for @maskNetworkOffline.
  ///
  /// In en, this message translates to:
  /// **'No network connection'**
  String get maskNetworkOffline;

  /// No description provided for @maskAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto-select'**
  String get maskAuto;

  /// No description provided for @maskStability.
  ///
  /// In en, this message translates to:
  /// **'Extended check'**
  String get maskStability;

  /// No description provided for @maskStabilityNote.
  ///
  /// In en, this message translates to:
  /// **'Checks 4 HTTPS replies 5 seconds apart. For VLESS, Caelo tests two simultaneous streams. For XHTTP, it reconnects to the server first.'**
  String get maskStabilityNote;

  /// No description provided for @maskStabilitySearch.
  ///
  /// In en, this message translates to:
  /// **'If the connection drops, Caelo tries the next profile. The search may take a few minutes.'**
  String get maskStabilitySearch;

  /// No description provided for @maskStabilityProgress.
  ///
  /// In en, this message translates to:
  /// **'{count} of {total} replies received'**
  String maskStabilityProgress(int count, int total);

  /// No description provided for @maskStable.
  ///
  /// In en, this message translates to:
  /// **'Test requests · 4 of 4'**
  String get maskStable;

  /// No description provided for @maskAutoNote.
  ///
  /// In en, this message translates to:
  /// **'Caelo tries the last working profile first. You can choose a different profile and test it manually.'**
  String get maskAutoNote;

  /// No description provided for @maskPriority.
  ///
  /// In en, this message translates to:
  /// **'Starting profiles'**
  String get maskPriority;

  /// No description provided for @maskFind.
  ///
  /// In en, this message translates to:
  /// **'Find a profile'**
  String get maskFind;

  /// No description provided for @maskFinding.
  ///
  /// In en, this message translates to:
  /// **'Finding a profile…'**
  String get maskFinding;

  /// No description provided for @maskSearching.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String maskSearching(int current, int total);

  /// No description provided for @maskStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get maskStop;

  /// No description provided for @maskStopping.
  ///
  /// In en, this message translates to:
  /// **'Finishing this attempt…'**
  String get maskStopping;

  /// No description provided for @maskFound.
  ///
  /// In en, this message translates to:
  /// **'Profile saved for this server'**
  String get maskFound;

  /// No description provided for @maskNotFound.
  ///
  /// In en, this message translates to:
  /// **'No profile passed the test. Check the network and try again.'**
  String get maskNotFound;

  /// No description provided for @maskUnsupported.
  ///
  /// In en, this message translates to:
  /// **'No compatible profiles for this configuration.'**
  String get maskUnsupported;

  /// No description provided for @maskSearchNote.
  ///
  /// In en, this message translates to:
  /// **'Tests compatible profiles in order until an HTTPS request succeeds. This may take a few minutes.'**
  String get maskSearchNote;

  /// No description provided for @maskInUse.
  ///
  /// In en, this message translates to:
  /// **'Current profile'**
  String get maskInUse;

  /// No description provided for @maskOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get maskOn;

  /// No description provided for @maskOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get maskOff;

  /// No description provided for @maskIntro.
  ///
  /// In en, this message translates to:
  /// **'Changes how the direct connection to the VPN server starts. Selected profiles apply on the next connection.'**
  String get maskIntro;

  /// No description provided for @maskProfiles.
  ///
  /// In en, this message translates to:
  /// **'Profiles'**
  String get maskProfiles;

  /// No description provided for @maskNone.
  ///
  /// In en, this message translates to:
  /// **'No masking'**
  String get maskNone;

  /// No description provided for @maskSearch.
  ///
  /// In en, this message translates to:
  /// **'Profile name or ID'**
  String get maskSearch;

  /// No description provided for @maskNoMatches.
  ///
  /// In en, this message translates to:
  /// **'No matching profiles'**
  String get maskNoMatches;

  /// No description provided for @maskReset.
  ///
  /// In en, this message translates to:
  /// **'Restore default profiles'**
  String get maskReset;

  /// No description provided for @maskProbe.
  ///
  /// In en, this message translates to:
  /// **'Server test'**
  String get maskProbe;

  /// No description provided for @maskProbeNote.
  ///
  /// In en, this message translates to:
  /// **'The test sends an HTTPS request through the selected node. System routes stay unchanged.'**
  String get maskProbeNote;

  /// No description provided for @maskTest.
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get maskTest;

  /// No description provided for @maskTesting.
  ///
  /// In en, this message translates to:
  /// **'Testing connection…'**
  String get maskTesting;

  /// No description provided for @maskOK.
  ///
  /// In en, this message translates to:
  /// **'Test request succeeded'**
  String get maskOK;

  /// No description provided for @maskFailed.
  ///
  /// In en, this message translates to:
  /// **'The server did not respond or the profile is incompatible. Try a different profile.'**
  String get maskFailed;

  /// No description provided for @maskConnected.
  ///
  /// In en, this message translates to:
  /// **'Disconnect the VPN to run a test. Settings will apply to the next connection.'**
  String get maskConnected;

  /// No description provided for @maskUse.
  ///
  /// In en, this message translates to:
  /// **'Use this server'**
  String get maskUse;

  /// No description provided for @maskSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save your selection.'**
  String get maskSaveError;

  /// No description provided for @maskLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load profiles.'**
  String get maskLoadError;

  /// No description provided for @maskTestNode.
  ///
  /// In en, this message translates to:
  /// **'Test server'**
  String get maskTestNode;

  /// No description provided for @maskUdpTitle.
  ///
  /// In en, this message translates to:
  /// **'UDP · AWG and HTTP/3'**
  String get maskUdpTitle;

  /// No description provided for @maskUdpNote.
  ///
  /// In en, this message translates to:
  /// **'AmneziaWG reapplies the profile on rekey. VLESS over HTTP/3 supports compatible startup profiles.'**
  String get maskUdpNote;

  /// No description provided for @maskTcpNote.
  ///
  /// In en, this message translates to:
  /// **'For VLESS over TCP. TLS record profiles require TLS. For HTTP/3 select UDP.'**
  String get maskTcpNote;

  /// No description provided for @maskOnResume.
  ///
  /// In en, this message translates to:
  /// **'After {seconds} s idle'**
  String maskOnResume(int seconds);

  /// No description provided for @maskInterval.
  ///
  /// In en, this message translates to:
  /// **'Every {seconds} s during traffic'**
  String maskInterval(int seconds);

  /// No description provided for @maskWrites.
  ///
  /// In en, this message translates to:
  /// **'TCP writes — {count}'**
  String maskWrites(int count);

  /// No description provided for @maskPadding.
  ///
  /// In en, this message translates to:
  /// **'Padding 1–{size} B'**
  String maskPadding(int size);

  /// No description provided for @maskBefore.
  ///
  /// In en, this message translates to:
  /// **'Before handshake'**
  String get maskBefore;

  /// No description provided for @maskAfter.
  ///
  /// In en, this message translates to:
  /// **'After handshake'**
  String get maskAfter;

  /// No description provided for @maskByte.
  ///
  /// In en, this message translates to:
  /// **'B'**
  String get maskByte;

  /// No description provided for @maskMs.
  ///
  /// In en, this message translates to:
  /// **'ms'**
  String get maskMs;

  /// No description provided for @maskFallback.
  ///
  /// In en, this message translates to:
  /// **'Select a profile again'**
  String get maskFallback;

  /// No description provided for @maskCurrent.
  ///
  /// In en, this message translates to:
  /// **'Server selected. Start the VPN from the home screen.'**
  String get maskCurrent;

  /// No description provided for @maskDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get maskDefault;

  /// Settings section for troubleshooting.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get diagnostics;

  /// Title of the log screen.
  ///
  /// In en, this message translates to:
  /// **'Diagnostic log'**
  String get diagnosticLog;

  /// Switch that turns diagnostic recording on.
  ///
  /// In en, this message translates to:
  /// **'Record a diagnostic log'**
  String get diagnosticLogOn;

  /// Explains what recording does and what it keeps.
  ///
  /// In en, this message translates to:
  /// **'Off by default. Logs stay on this device. Exports contain server names, profiles, network type and traffic counters. Keys, addresses and links are hidden.'**
  String get diagnosticLogNote;

  /// No description provided for @trafficChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking internet access'**
  String get trafficChecking;

  /// No description provided for @trafficVerified.
  ///
  /// In en, this message translates to:
  /// **'Internet access through the VPN verified'**
  String get trafficVerified;

  /// No description provided for @trafficNoReply.
  ///
  /// In en, this message translates to:
  /// **'Internet access could not be confirmed. VPN traffic checks failed.'**
  String get trafficNoReply;

  /// No description provided for @trafficNotVerified.
  ///
  /// In en, this message translates to:
  /// **'VPN is active. Traffic through the tunnel has not been confirmed.'**
  String get trafficNotVerified;

  /// No description provided for @trafficDnsIssue.
  ///
  /// In en, this message translates to:
  /// **'The IP address responded, but DNS could not resolve the host name.'**
  String get trafficDnsIssue;

  /// No description provided for @trafficPartial.
  ///
  /// In en, this message translates to:
  /// **'Only some routes use the VPN. Internet check skipped.'**
  String get trafficPartial;

  /// No description provided for @trafficTest.
  ///
  /// In en, this message translates to:
  /// **'Check internet'**
  String get trafficTest;

  /// No description provided for @trafficLast.
  ///
  /// In en, this message translates to:
  /// **'Last check'**
  String get trafficLast;

  /// No description provided for @trafficDeviceFailed.
  ///
  /// In en, this message translates to:
  /// **'Xray received a reply. Requests through the phone’s VPN failed.'**
  String get trafficDeviceFailed;

  /// No description provided for @trafficBothFailed.
  ///
  /// In en, this message translates to:
  /// **'Both the device and Xray checks failed. The VPN exit is unconfirmed.'**
  String get trafficBothFailed;

  /// No description provided for @trafficEngineStalled.
  ///
  /// In en, this message translates to:
  /// **'Packets reached Xray. Its outbound byte counter did not increase.'**
  String get trafficEngineStalled;

  /// No description provided for @trafficOutboundOnly.
  ///
  /// In en, this message translates to:
  /// **'The VPN sent data but received nothing during the check.'**
  String get trafficOutboundOnly;

  /// No description provided for @trafficNoPackets.
  ///
  /// In en, this message translates to:
  /// **'The checks failed and the VPN sent no additional bytes.'**
  String get trafficNoPackets;

  /// No description provided for @trafficOnlyIP.
  ///
  /// In en, this message translates to:
  /// **'The primary check failed. The backup address responded.'**
  String get trafficOnlyIP;

  /// No description provided for @trafficHttpsFailure.
  ///
  /// In en, this message translates to:
  /// **'The tunnel exchanged data, but both HTTPS checks failed.'**
  String get trafficHttpsFailure;

  /// No description provided for @logShareError.
  ///
  /// In en, this message translates to:
  /// **'Could not export the log. Try copying it instead.'**
  String get logShareError;

  /// No description provided for @logIntro.
  ///
  /// In en, this message translates to:
  /// **'App, core and tunnel events. Times are in UTC.'**
  String get logIntro;

  /// Opens the log screen.
  ///
  /// In en, this message translates to:
  /// **'View log'**
  String get viewLog;

  /// Copies the log to the clipboard.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get logCopy;

  /// Deletes everything recorded.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get logClear;

  /// Shares the log as a file.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get logExport;

  /// Shown briefly after copying.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get logCopied;

  /// Shown briefly after clearing.
  ///
  /// In en, this message translates to:
  /// **'Cleared'**
  String get logCleared;

  /// Shown when recording is on but nothing has happened.
  ///
  /// In en, this message translates to:
  /// **'Nothing recorded yet'**
  String get logEmpty;

  /// Shown when recording is off.
  ///
  /// In en, this message translates to:
  /// **'Recording is off'**
  String get logDisabled;

  /// Settings section header for update behaviour.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get updates;

  /// Settings switch that allows Caelo to ask whether a newer build exists.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// Footer under the update switch, describing exactly what is sent.
  ///
  /// In en, this message translates to:
  /// **'Caelo asks a static file whether a newer version exists. The request carries no identifier and is the same from every installation, and it goes through the tunnel when one is up. Turning this off stops it being sent at all.'**
  String get updateCheckNote;

  /// Settings row that asks for an update check immediately.
  ///
  /// In en, this message translates to:
  /// **'Check now'**
  String get checkNow;

  /// Settings row while an update check is in flight.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get updateChecking;

  /// Result of a check that found nothing newer.
  ///
  /// In en, this message translates to:
  /// **'Caelo is up to date'**
  String get updateCurrent;

  /// Title of the dialog offering an update.
  ///
  /// In en, this message translates to:
  /// **'Version {version} is available'**
  String updateFound(String version);

  /// Button that starts fetching the update.
  ///
  /// In en, this message translates to:
  /// **'Download ({size} MB)'**
  String updateDownload(String size);

  /// Row text while the update is being fetched.
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get updateDownloading;

  /// Shown once Android has been asked to install; the outcome is not ours to know.
  ///
  /// In en, this message translates to:
  /// **'Handed to the installer'**
  String get updateInstalling;

  /// Shown when REQUEST_INSTALL_PACKAGES has not been granted.
  ///
  /// In en, this message translates to:
  /// **'Android needs permission to install updates from Caelo.'**
  String get updateNeedsPermission;

  /// Button that opens the Android screen granting install permission.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get updateOpenSettings;

  /// Shown when signature verification failed. Deliberately does not speculate about why.
  ///
  /// In en, this message translates to:
  /// **'That download was not signed by Caelo, so it was discarded.'**
  String get updateNotOurs;

  /// Shown when the update could not be fetched.
  ///
  /// In en, this message translates to:
  /// **'The download did not finish.'**
  String get updateFailed;

  /// Shown when the file downloaded and verified but the system installer could not be started. Deliberately says the download is not the problem.
  ///
  /// In en, this message translates to:
  /// **'Caelo could not start the installer. The download is fine; Android would not open it.'**
  String get updateHandOverFailed;

  /// The entry in the server list that picks a working server by itself.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get automaticServer;

  /// No description provided for @automaticServerDescription.
  ///
  /// In en, this message translates to:
  /// **'Picks one that works'**
  String get automaticServerDescription;

  /// Under the server name on Home when the automatic entry picked it.
  ///
  /// In en, this message translates to:
  /// **'Chosen automatically'**
  String get automaticallyChosen;

  /// No description provided for @noServers.
  ///
  /// In en, this message translates to:
  /// **'There are no servers yet. Add a subscription in Settings.'**
  String get noServers;

  /// No description provided for @noServerReachable.
  ///
  /// In en, this message translates to:
  /// **'No server answered. Check the internet connection and try again.'**
  String get noServerReachable;

  /// No description provided for @chosenServerUnreachable.
  ///
  /// In en, this message translates to:
  /// **'This server is not answering. Pick another one or choose Automatic.'**
  String get chosenServerUnreachable;

  /// No description provided for @startupUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'The VPN could not verify traffic through this server during startup. Try another profile or server.'**
  String get startupUnconfirmed;

  /// No description provided for @forgetAccountTitle.
  ///
  /// In en, this message translates to:
  /// **'Disconnect the account?'**
  String get forgetAccountTitle;

  /// No description provided for @forgetAccountMessage.
  ///
  /// In en, this message translates to:
  /// **'Its servers and configurations will be removed from this device. To come back you will need the invitation link.'**
  String get forgetAccountMessage;

  /// No description provided for @forgetAccountConfirm.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get forgetAccountConfirm;

  /// No description provided for @updateNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'The update was not installed'**
  String get updateNotInstalled;

  /// Android does not report why an installation did not happen; these are the two likely reasons (#73).
  ///
  /// In en, this message translates to:
  /// **'If you cancelled the installation, nothing is wrong — you can try again. If Android said the package conflicts with an existing one, uninstall Caelo and install the new version from the releases page.'**
  String get updateNotInstalledExplanation;

  /// No description provided for @updateTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get updateTryAgain;

  /// Connecting failed and the subscription server said the link is unknown: revoked or expired (#106).
  ///
  /// In en, this message translates to:
  /// **'Your subscription no longer works. Get a new invitation link, then go to Settings → Disconnect account and paste it.'**
  String get subscriptionGone;

  /// No description provided for @connectionLost.
  ///
  /// In en, this message translates to:
  /// **'The server stopped responding. Check your connection or choose another server.'**
  String get connectionLost;

  /// No description provided for @serverMaintenance.
  ///
  /// In en, this message translates to:
  /// **'Under maintenance'**
  String get serverMaintenance;

  /// No description provided for @serverNotIssued.
  ///
  /// In en, this message translates to:
  /// **'Not available right now: the server did not issue a connection'**
  String get serverNotIssued;

  /// No description provided for @chosenServerRemoved.
  ///
  /// In en, this message translates to:
  /// **'{name} was removed from your subscription. Pick another server, or press again to connect automatically.'**
  String chosenServerRemoved(String name);

  /// No description provided for @qrPointCamera.
  ///
  /// In en, this message translates to:
  /// **'Point the camera at the subscription\'s QR code in the panel'**
  String get qrPointCamera;

  /// No description provided for @qrNotInvitation.
  ///
  /// In en, this message translates to:
  /// **'This QR code is not a Caelo invitation. Open the subscription in the panel and scan its code.'**
  String get qrNotInvitation;

  /// No description provided for @qrCameraUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The camera is not available. Allow Caelo to use it in the system settings, or paste the invitation link instead.'**
  String get qrCameraUnavailable;

  /// Neutral title when Windows setup exits before handover, including a declined UAC prompt.
  ///
  /// In en, this message translates to:
  /// **'Installation did not start'**
  String get updateInstallationNotStarted;

  /// Covers both cancellation and early setup failure without claiming which occurred.
  ///
  /// In en, this message translates to:
  /// **'You may have cancelled the Windows permission prompt, or the installer could not continue. Caelo is still open. You can try again.'**
  String get updateWindowsInstallerStopped;

  /// No description provided for @updateInstall.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get updateInstall;

  /// No description provided for @updateInstallingNow.
  ///
  /// In en, this message translates to:
  /// **'Installing the update…'**
  String get updateInstallingNow;

  /// No description provided for @updateLinuxFailed.
  ///
  /// In en, this message translates to:
  /// **'The update did not install. You can update by hand: sudo apt upgrade (or sudo dnf upgrade caelo).'**
  String get updateLinuxFailed;

  /// No description provided for @updateWindowsHandOverFailed.
  ///
  /// In en, this message translates to:
  /// **'Caelo could not start the installer. The download is fine; try again, or run the installer from the release page.'**
  String get updateWindowsHandOverFailed;

  /// Linux: the user was added to the caelo group but this login session started before that. Shown under the main button.
  ///
  /// In en, this message translates to:
  /// **'Caelo cannot reach its background service yet. Log out and back in (or restart) so this session picks up the access it was given.'**
  String get serviceNeedsRelogin;

  /// Linux: the user is not in the caelo group, so the service socket refuses them. The command must stay verbatim.
  ///
  /// In en, this message translates to:
  /// **'Caelo is not allowed to reach its background service. In a terminal run: sudo usermod -aG caelo \$USER — then log out and back in.'**
  String get serviceNeedsGroup;

  /// No description provided for @linkAddTitle.
  ///
  /// In en, this message translates to:
  /// **'Add this subscription?'**
  String get linkAddTitle;

  /// Asked before a subscription opened from a browser or messenger (caelo://add) is added. The host is the only part of the link a person can recognise.
  ///
  /// In en, this message translates to:
  /// **'The link is from {host}. Caelo will connect through the servers it offers.'**
  String linkAddMessage(String host);

  /// No description provided for @linkAddConfirm.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get linkAddConfirm;

  /// No description provided for @linkReplaceTitle.
  ///
  /// In en, this message translates to:
  /// **'Replace the subscription?'**
  String get linkReplaceTitle;

  /// Asked when a different subscription is already connected. The old one is removed only after the new one has worked.
  ///
  /// In en, this message translates to:
  /// **'The link is from {host}. The subscription on this device will be disconnected, and its servers removed: to come back you will need its link.'**
  String linkReplaceMessage(String host);

  /// No description provided for @linkReplaceConfirm.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get linkReplaceConfirm;

  /// No description provided for @linkKnownTitle.
  ///
  /// In en, this message translates to:
  /// **'Already added'**
  String get linkKnownTitle;

  /// No description provided for @linkKnownMessage.
  ///
  /// In en, this message translates to:
  /// **'This subscription is already on this device.'**
  String get linkKnownMessage;

  /// No description provided for @linkFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Could not add the subscription'**
  String get linkFailedTitle;

  /// Below the server list: the subscription answered with no servers at all.
  ///
  /// In en, this message translates to:
  /// **'The subscription has no servers yet. Ask whoever gave you the link.'**
  String get subscriptionEmpty;

  /// Below the server list: servers in the subscription this build cannot run, and why.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 server is not shown: this version of Caelo cannot run it} other{{count} servers are not shown: this version of Caelo cannot run them}} ({reasons}).'**
  String subscriptionSkipped(int count, String reasons);

  /// No description provided for @packetTransportStopped.
  ///
  /// In en, this message translates to:
  /// **'VPN traffic has stopped. Disconnect, then connect again. Traffic stays blocked until you disconnect.'**
  String get packetTransportStopped;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
