import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Held for the app's lifetime: it owns the channel and observes VPN status
  /// changes, and a manager that is collected stops reporting them.
  private var vpn: VpnManager?
  private var networkChannel: FlutterEventChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Through a registrar rather than off the bridge directly: the bridge
    // vends a plugin registry, and a messenger is what a registrar is for.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaeloVpn") {
      vpn = VpnManager(messenger: registrar.messenger())
      let channel = FlutterEventChannel(name: "team.gdb.caelo/network", binaryMessenger: registrar.messenger())
      channel.setStreamHandler(AccessNetworkStream())
      networkChannel = channel
    }
  }
}

/// Observe the path used by the app's profile checks. Never request an SSID.
private final class AccessNetworkStream: NSObject, FlutterStreamHandler {
  private var monitor: NWPathMonitor?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    monitor?.cancel()
    let next = NWPathMonitor()
    monitor = next
    next.pathUpdateHandler = { [weak self, weak next] path in
      guard let next, self?.monitor === next else { return }
      if path.status == .unsatisfied {
        events("offline")
        return
      }
      let wifi = path.usesInterfaceType(.wifi)
      let mobile = path.usesInterfaceType(.cellular)
      events(wifi == mobile ? "unknown" : (wifi ? "wifi" : "mobile"))
    }
    next.start(queue: .main)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    monitor?.cancel()
    monitor = nil
    return nil
  }

  deinit { monitor?.cancel() }
}
