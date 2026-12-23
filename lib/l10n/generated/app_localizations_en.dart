// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get splitTitle => 'Split tunneling';

  @override
  String get splitRejected =>
      'Could not apply routing rules. Choose a smaller list or disable split tunneling.';

  @override
  String get splitEnable => 'Use split tunneling';

  @override
  String get splitOn => 'On';

  @override
  String get splitOff => 'Off';

  @override
  String get splitWhen => 'Changes apply the next time you connect from Caelo.';

  @override
  String get splitEmpty => 'Add a list below, then turn on split tunneling.';

  @override
  String get splitDirect => 'Send listed IPs directly';

  @override
  String get splitDirectHint => 'Other destinations use the VPN.';

  @override
  String get splitOnly => 'Only listed IPs use the VPN';

  @override
  String get splitOnlyHint => 'Everything else goes directly.';

  @override
  String get splitScope =>
      'Matches IP addresses. A network may include other sites that share those addresses. VPN DNS stays in the tunnel.';

  @override
  String get splitLists => 'Destination lists';

  @override
  String get splitLink => 'Add a link';

  @override
  String get splitLinkHint =>
      'Paste a direct HTTPS link to a JSON or text list. Caelo saves the link only when you add the list.';

  @override
  String get splitReplaceFile => 'Replace from file';

  @override
  String get splitReplace => 'Replace list';

  @override
  String get splitCheckIP => 'Find an IP in this list';

  @override
  String get splitFind => 'Find';

  @override
  String get splitNoMatch => 'This address is not in the list.';

  @override
  String get splitBadIP => 'Enter an IPv4 or IPv6 address.';

  @override
  String get splitFile => 'Import a file';

  @override
  String get splitManual => 'Enter addresses';

  @override
  String get splitDomain => 'Look up a domain';

  @override
  String get splitDomainHint =>
      'Caelo will ask the current DNS resolver for this domain. Only the IP addresses shown in the preview will be saved. They may change.';

  @override
  String get splitManualHint =>
      'Enter IP addresses or CIDR networks, one per line.';

  @override
  String get splitFormats =>
      'JSON lists, sing-box ip_cidr or plain text with IP addresses and CIDR networks. Up to 64 MiB per file.';

  @override
  String get splitPreview => 'Preview';

  @override
  String get splitAdd => 'Add list';

  @override
  String get splitRemove => 'Remove this list?';

  @override
  String get splitAuto => 'Refresh daily';

  @override
  String get splitAutoHint =>
      'While Caelo is open, enabled links refresh once a day. Files stay local.';

  @override
  String get splitRefresh => 'Refresh';

  @override
  String get splitStale => 'Refresh failed. Using the last saved list.';

  @override
  String get splitSaved => 'Saved';

  @override
  String get splitInvalidUrl =>
      'Enter an HTTPS list link without a login or password.';

  @override
  String get splitInvalid =>
      'No usable IP list. Check the file format and network prefixes.';

  @override
  String get splitDownload =>
      'Could not download the list. Check the link and connection.';

  @override
  String get splitLookup => 'Could not resolve this domain.';

  @override
  String get splitLimit =>
      'Use up to 32 lists, 64 MiB per file and 8,192 active prefixes. Try selecting fewer services.';

  @override
  String get splitStorage =>
      'Could not read or save the routing settings on this device.';

  @override
  String get splitReset => 'Reset routing settings';

  @override
  String get splitConfirmReset =>
      'Remove all saved lists and turn off split tunneling?';

  @override
  String get splitSystem =>
      'Split tunneling requires the Caelo system VPN service. This installation only connects the app.';

  @override
  String get appTitle => 'Caelo';

  @override
  String get welcome => 'Welcome';

  @override
  String get welcomeExplanation =>
      'Paste an invitation link to connect your account and receive its servers and configurations.';

  @override
  String get invitationPlaceholder => 'https://…';

  @override
  String get invitationEmpty => 'Paste an invitation link';

  @override
  String get invitationInvalid => 'Check the invitation link';

  @override
  String get invitationUnavailable =>
      'Could not check the invitation right now';

  @override
  String get continueAction => 'Continue';

  @override
  String get cancel => 'Cancel';

  @override
  String get qrLogin => 'Sign in with QR';

  @override
  String get importOwnConfiguration => 'Import your own configuration file';

  @override
  String get configurationFileInvalid => 'Choose a valid WireGuard .conf file';

  @override
  String get forgetAccount => 'Disconnect account';

  @override
  String get selectedServer => 'Current server';

  @override
  String get chooseServer => 'Choose server';

  @override
  String get statusDisconnected => 'Not connected';

  @override
  String get statusConnecting => 'Connecting';

  @override
  String get statusConnected => 'Connected';

  @override
  String get statusDisconnecting => 'Disconnecting';

  @override
  String get statusFailed => 'Could not connect';

  @override
  String get serviceOlderThanApp =>
      'The Caelo background service is older than this app. Reinstall Caelo to update it.';

  @override
  String get appOlderThanService =>
      'This app is older than the Caelo background service. Update Caelo.';

  @override
  String get connect => 'Connect';

  @override
  String get disconnect => 'Disconnect';

  @override
  String viaNode(String node) {
    return 'via $node';
  }

  @override
  String protocolAndPing(String protocol, int ping) {
    return '$protocol · $ping ms';
  }

  @override
  String get currentConnection => 'Current connection';

  @override
  String get serverPreparing => 'Preparing a connection…';

  @override
  String latency(int ping) {
    return '$ping ms';
  }

  @override
  String get noSubscription => 'No subscription yet';

  @override
  String get addSubscription => 'Add subscription';

  @override
  String get noConfig => 'No configuration yet';

  @override
  String get configuration => 'Configuration';

  @override
  String get configurationName => 'Configuration name';

  @override
  String get configurationEmoji => 'Flag or emoji';

  @override
  String get configurationDescription => 'Server description';

  @override
  String get customServerDescription => 'User configuration';

  @override
  String get configurationEmpty => 'Paste a configuration';

  @override
  String get addConfiguration => 'Add configuration';

  @override
  String get customConfiguration => 'Custom config';

  @override
  String get configurationInstalled => 'Installed';

  @override
  String get configurationNone => 'None';

  @override
  String get configurationPlaceholder => 'Paste an AmneziaWG .conf here';

  @override
  String get configurationWarning =>
      'Stored unencrypted in the app\'s container. Use a key you are willing to rotate.';

  @override
  String get save => 'Save';

  @override
  String get remove => 'Remove';

  @override
  String get localTunnelOnly =>
      'This process only — other apps are not routed yet';

  @override
  String get reconnectDifferently => 'Reconnect differently';

  @override
  String get settings => 'Settings';

  @override
  String get subscriptions => 'Subscriptions';

  @override
  String get appearanceLanguage => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get languageRussian => 'Russian';

  @override
  String get languageEnglish => 'English';

  @override
  String get about => 'About';

  @override
  String get version => 'Version';

  @override
  String get core => 'Core';

  @override
  String get coreUnavailable => 'not loaded';

  @override
  String get licence => 'Licence';

  @override
  String get sourceCode => 'Source code';

  @override
  String get done => 'Done';

  @override
  String get theme => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get appearance => 'Appearance';

  @override
  String get masking => 'Masking';

  @override
  String get maskGroup => 'Connection';

  @override
  String get maskEnabled => 'On';

  @override
  String get maskDisabled => 'Off';

  @override
  String get maskServerProfile => 'Server profile';

  @override
  String get maskSelectProfile => 'Choose manually';

  @override
  String get maskTestProfile => 'Test profile';

  @override
  String get maskTestOnlyNote =>
      'Only this profile will be tested. If it works, Caelo will remember it for this server.';

  @override
  String get maskTestOnlyFailed =>
      'The profile failed the test. Saved settings are unchanged.';

  @override
  String get maskRevert => 'Restore saved profile';

  @override
  String get maskNetworkChanged => 'The network changed. Run the test again.';

  @override
  String get maskNetworkMobile => 'Mobile data';

  @override
  String get maskNetworkOffline => 'No network connection';

  @override
  String get maskAuto => 'Auto-select';

  @override
  String get maskStability => 'Extended check';

  @override
  String get maskStabilityNote =>
      'Checks 4 HTTPS replies 5 seconds apart. For VLESS, Caelo tests two simultaneous streams. For XHTTP, it reconnects to the server first.';

  @override
  String get maskStabilitySearch =>
      'If the connection drops, Caelo tries the next profile. The search may take a few minutes.';

  @override
  String maskStabilityProgress(int count, int total) {
    return '$count of $total replies received';
  }

  @override
  String get maskStable => 'Test requests · 4 of 4';

  @override
  String get maskAutoNote =>
      'Caelo tries the last working profile first. You can choose a different profile and test it manually.';

  @override
  String get maskPriority => 'Starting profiles';

  @override
  String get maskFind => 'Find a profile';

  @override
  String get maskFinding => 'Finding a profile…';

  @override
  String maskSearching(int current, int total) {
    return '$current of $total';
  }

  @override
  String get maskStop => 'Stop';

  @override
  String get maskStopping => 'Finishing this attempt…';

  @override
  String get maskFound => 'Profile saved for this server';

  @override
  String get maskNotFound =>
      'No profile passed the test. Check the network and try again.';

  @override
  String get maskUnsupported =>
      'No compatible profiles for this configuration.';

  @override
  String get maskSearchNote =>
      'Tests compatible profiles in order until an HTTPS request succeeds. This may take a few minutes.';

  @override
  String get maskInUse => 'Current profile';

  @override
  String get maskOn => 'On';

  @override
  String get maskOff => 'Off';

  @override
  String get maskIntro =>
      'Changes how the direct connection to the VPN server starts. Selected profiles apply on the next connection.';

  @override
  String get maskProfiles => 'Profiles';

  @override
  String get maskNone => 'No masking';

  @override
  String get maskSearch => 'Profile name or ID';

  @override
  String get maskNoMatches => 'No matching profiles';

  @override
  String get maskReset => 'Restore default profiles';

  @override
  String get maskProbe => 'Server test';

  @override
  String get maskProbeNote =>
      'The test sends an HTTPS request through the selected node. System routes stay unchanged.';

  @override
  String get maskTest => 'Test connection';

  @override
  String get maskTesting => 'Testing connection…';

  @override
  String get maskOK => 'Test request succeeded';

  @override
  String get maskFailed =>
      'The server did not respond or the profile is incompatible. Try a different profile.';

  @override
  String get maskConnected =>
      'Disconnect the VPN to run a test. Settings will apply to the next connection.';

  @override
  String get maskUse => 'Use this server';

  @override
  String get maskSaveError => 'Could not save your selection.';

  @override
  String get maskLoadError => 'Could not load profiles.';

  @override
  String get maskTestNode => 'Test server';

  @override
  String get maskUdpTitle => 'UDP · AWG and HTTP/3';

  @override
  String get maskUdpNote =>
      'AmneziaWG reapplies the profile on rekey. VLESS over HTTP/3 supports compatible startup profiles.';

  @override
  String get maskTcpNote =>
      'For VLESS over TCP. TLS record profiles require TLS. For HTTP/3 select UDP.';

  @override
  String maskOnResume(int seconds) {
    return 'After $seconds s idle';
  }

  @override
  String maskInterval(int seconds) {
    return 'Every $seconds s during traffic';
  }

  @override
  String maskWrites(int count) {
    return 'TCP writes — $count';
  }

  @override
  String maskPadding(int size) {
    return 'Padding 1–$size B';
  }

  @override
  String get maskBefore => 'Before handshake';

  @override
  String get maskAfter => 'After handshake';

  @override
  String get maskByte => 'B';

  @override
  String get maskMs => 'ms';

  @override
  String get maskFallback => 'Select a profile again';

  @override
  String get maskCurrent =>
      'Server selected. Start the VPN from the home screen.';

  @override
  String get maskDefault => 'Default';

  @override
  String get diagnostics => 'Diagnostics';

  @override
  String get diagnosticLog => 'Diagnostic log';

  @override
  String get diagnosticLogOn => 'Record a diagnostic log';

  @override
  String get diagnosticLogNote =>
      'Off by default. Logs stay on this device. Exports contain server names, profiles, network type and traffic counters. Keys, addresses and links are hidden.';

  @override
  String get trafficChecking => 'Checking internet access';

  @override
  String get trafficVerified => 'Internet access through the VPN verified';

  @override
  String get trafficNoReply =>
      'Internet access could not be confirmed. VPN traffic checks failed.';

  @override
  String get trafficNotVerified =>
      'VPN is active. Traffic through the tunnel has not been confirmed.';

  @override
  String get trafficDnsIssue =>
      'The IP address responded, but DNS could not resolve the host name.';

  @override
  String get trafficPartial =>
      'Only some routes use the VPN. Internet check skipped.';

  @override
  String get trafficTest => 'Check internet';

  @override
  String get trafficLast => 'Last check';

  @override
  String get trafficDeviceFailed =>
      'Xray received a reply. Requests through the phone’s VPN failed.';

  @override
  String get trafficBothFailed =>
      'Both the device and Xray checks failed. The VPN exit is unconfirmed.';

  @override
  String get trafficEngineStalled =>
      'Packets reached Xray. Its outbound byte counter did not increase.';

  @override
  String get trafficOutboundOnly =>
      'The VPN sent data but received nothing during the check.';

  @override
  String get trafficNoPackets =>
      'The checks failed and the VPN sent no additional bytes.';

  @override
  String get trafficOnlyIP =>
      'The primary check failed. The backup address responded.';

  @override
  String get trafficHttpsFailure =>
      'The tunnel exchanged data, but both HTTPS checks failed.';

  @override
  String get logShareError =>
      'Could not export the log. Try copying it instead.';

  @override
  String get logIntro => 'App, core and tunnel events. Times are in UTC.';

  @override
  String get viewLog => 'View log';

  @override
  String get logCopy => 'Copy';

  @override
  String get logClear => 'Clear';

  @override
  String get logExport => 'Export';

  @override
  String get logCopied => 'Copied';

  @override
  String get logCleared => 'Cleared';

  @override
  String get logEmpty => 'Nothing recorded yet';

  @override
  String get logDisabled => 'Recording is off';

  @override
  String get updates => 'Updates';

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get updateCheckNote =>
      'Caelo asks a static file whether a newer version exists. The request carries no identifier and is the same from every installation, and it goes through the tunnel when one is up. Turning this off stops it being sent at all.';

  @override
  String get checkNow => 'Check now';

  @override
  String get updateChecking => 'Checking…';

  @override
  String get updateCurrent => 'Caelo is up to date';

  @override
  String updateFound(String version) {
    return 'Version $version is available';
  }

  @override
  String updateDownload(String size) {
    return 'Download ($size MB)';
  }

  @override
  String get updateDownloading => 'Downloading…';

  @override
  String get updateInstalling => 'Handed to the installer';

  @override
  String get updateNeedsPermission =>
      'Android needs permission to install updates from Caelo.';

  @override
  String get updateOpenSettings => 'Open Settings';

  @override
  String get updateNotOurs =>
      'That download was not signed by Caelo, so it was discarded.';

  @override
  String get updateFailed => 'The download did not finish.';

  @override
  String get updateHandOverFailed =>
      'Caelo could not start the installer. The download is fine; Android would not open it.';

  @override
  String get automaticServer => 'Automatic';

  @override
  String get automaticServerDescription => 'Picks one that works';

  @override
  String get automaticallyChosen => 'Chosen automatically';

  @override
  String get noServers =>
      'There are no servers yet. Add a subscription in Settings.';

  @override
  String get noServerReachable =>
      'No server answered. Check the internet connection and try again.';

  @override
  String get chosenServerUnreachable =>
      'This server is not answering. Pick another one or choose Automatic.';

  @override
  String get startupUnconfirmed =>
      'The VPN could not verify traffic through this server during startup. Try another profile or server.';

  @override
  String get forgetAccountTitle => 'Disconnect the account?';

  @override
  String get forgetAccountMessage =>
      'Its servers and configurations will be removed from this device. To come back you will need the invitation link.';

  @override
  String get forgetAccountConfirm => 'Disconnect';

  @override
  String get updateNotInstalled => 'The update was not installed';

  @override
  String get updateNotInstalledExplanation =>
      'If you cancelled the installation, nothing is wrong — you can try again. If Android said the package conflicts with an existing one, uninstall Caelo and install the new version from the releases page.';

  @override
  String get updateTryAgain => 'Try again';

  @override
  String get subscriptionGone =>
      'Your subscription no longer works. Get a new invitation link, then go to Settings → Disconnect account and paste it.';

  @override
  String get connectionLost =>
      'The server stopped responding. Check your connection or choose another server.';

  @override
  String get serverMaintenance => 'Under maintenance';

  @override
  String get serverNotIssued =>
      'Not available right now: the server did not issue a connection';

  @override
  String chosenServerRemoved(String name) {
    return '$name was removed from your subscription. Pick another server, or press again to connect automatically.';
  }

  @override
  String get qrPointCamera =>
      'Point the camera at the subscription\'s QR code in the panel';

  @override
  String get qrNotInvitation =>
      'This QR code is not a Caelo invitation. Open the subscription in the panel and scan its code.';

  @override
  String get qrCameraUnavailable =>
      'The camera is not available. Allow Caelo to use it in the system settings, or paste the invitation link instead.';

  @override
  String get updateInstallationNotStarted => 'Installation did not start';

  @override
  String get updateWindowsInstallerStopped =>
      'You may have cancelled the Windows permission prompt, or the installer could not continue. Caelo is still open. You can try again.';

  @override
  String get updateInstall => 'Update';

  @override
  String get updateInstallingNow => 'Installing the update…';

  @override
  String get updateLinuxFailed =>
      'The update did not install. You can update by hand: sudo apt upgrade (or sudo dnf upgrade caelo).';

  @override
  String get updateWindowsHandOverFailed =>
      'Caelo could not start the installer. The download is fine; try again, or run the installer from the release page.';

  @override
  String get serviceNeedsRelogin =>
      'Caelo cannot reach its background service yet. Log out and back in (or restart) so this session picks up the access it was given.';

  @override
  String get serviceNeedsGroup =>
      'Caelo is not allowed to reach its background service. In a terminal run: sudo usermod -aG caelo \$USER — then log out and back in.';

  @override
  String get linkAddTitle => 'Add this subscription?';

  @override
  String linkAddMessage(String host) {
    return 'The link is from $host. Caelo will connect through the servers it offers.';
  }

  @override
  String get linkAddConfirm => 'Add';

  @override
  String get linkReplaceTitle => 'Replace the subscription?';

  @override
  String linkReplaceMessage(String host) {
    return 'The link is from $host. The subscription on this device will be disconnected, and its servers removed: to come back you will need its link.';
  }

  @override
  String get linkReplaceConfirm => 'Replace';

  @override
  String get linkKnownTitle => 'Already added';

  @override
  String get linkKnownMessage => 'This subscription is already on this device.';

  @override
  String get linkFailedTitle => 'Could not add the subscription';

  @override
  String get subscriptionEmpty =>
      'The subscription has no servers yet. Ask whoever gave you the link.';

  @override
  String subscriptionSkipped(int count, String reasons) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count servers are not shown: this version of Caelo cannot run them',
      one: '1 server is not shown: this version of Caelo cannot run it',
    );
    return '$_temp0 ($reasons).';
  }

  @override
  String get packetTransportStopped =>
      'VPN traffic has stopped. Disconnect, then connect again. Traffic stays blocked until you disconnect.';
}
