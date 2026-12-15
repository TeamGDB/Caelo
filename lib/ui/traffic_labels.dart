import '../core/tunnel_health.dart';
import '../l10n/generated/app_localizations.dart';

extension TrafficLabels on TrafficState {
  String detail(AppLocalizations l) => switch (this) {
    TrafficState.idle => '',
    TrafficState.checking => l.trafficChecking,
    TrafficState.verified => l.trafficVerified,
    TrafficState.fallback => l.trafficOnlyIP,
    TrafficState.dns => l.trafficDnsIssue,
    TrafficState.noReply => l.trafficNoReply,
    TrafficState.unverified => l.trafficNotVerified,
    TrafficState.offline => l.maskNetworkOffline,
    TrafficState.partial => l.trafficPartial,
  };

  bool get warning => switch (this) {
    TrafficState.dns ||
    TrafficState.fallback ||
    TrafficState.noReply ||
    TrafficState.offline ||
    TrafficState.unverified => true,
    _ => false,
  };
}
