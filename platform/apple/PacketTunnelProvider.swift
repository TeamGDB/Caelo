import Foundation
import NetworkExtension
import os

/// Runs the tunnel.
///
/// This is where the tunnel actually lives on both Apple platforms: a separate
/// process the system starts, hands a utun descriptor, and stops when it
/// decides to. The app cannot do any of it.
///
/// iOS embeds this as an app extension; macOS installs it as a system
/// extension, because that is what Developer ID distribution requires. The
/// difference is entirely in how it gets there — what happens once it is
/// running is the same, which is why this file is shared rather than copied.
///
/// This file does not know what AmneziaWG is, and should not learn. It asks the
/// core to describe the configuration, tells the system what the tunnel looks
/// like, and hands the descriptor over. Everything else is Go.
class PacketTunnelProvider: NEPacketTunnelProvider {

    // os_log rather than Logger: the latter is iOS 14 in an app extension, and
    // raising the deployment target for a logging call would drop iOS 13
    // devices from the tunnel to gain nothing.
    private let healthMonitor = TunnelHealthMonitor()

    private let log = OSLog(subsystem: "team.gdb.caelo", category: "tunnel")

    // Both, deliberately. os_log is for anyone with the device attached to a
    // Mac; the file is for everyone else, and it is the one that survives this
    // process being stopped.
    private func note(_ message: String) {
        let safe = TunnelReport.redact(message)
        os_log("%{public}@", log: log, type: .info, safe)
        TunnelLog.note(safe)
    }

    private func fault(_ message: String) {
        let safe = TunnelReport.redact(message)
        os_log("%{public}@", log: log, type: .error, safe)
        TunnelLog.note("error: \(safe)")
    }

    override func startTunnel(options: [String: NSObject]?) async throws {
        TunnelLog.begin()
        _ = call { caelo_set_verbose(TunnelLog.recording ? 1 : 0) }
        _ = call { caelo_clear_log() }
        note("startTunnel")

        guard let config = configuration() else {
            fault("started with no configuration")
            throw NEVPNError(.configurationInvalid)
        }

        // The core owns the format. A second parser on this side would
        // eventually disagree with the one that actually dials, and this is
        // the side nobody would be testing.
        guard let input = strdup(config) else { throw NEVPNError(.configurationInvalid) }
        defer { free(input) }
        guard var described = call({ caelo_describe(input) }) else {
            throw NEVPNError(.configurationInvalid)
        }
        guard described["ok"] as? Bool == true else {
            fault("core refused the configuration: \(described["error"] ?? "no reason given")")
            throw NEVPNError(.configurationInvalid)
        }

        do {
            try applySplit(to: &described)
            note("event=configuration mtu=\(described["mtu"] ?? "?") routes=\((described["allowed_ips"] as? [String])?.count ?? 0) dns_count=\((described["dns"] as? [String])?.count ?? 0)")
            try await setTunnelNetworkSettings(settings(from: described))
            note("network settings applied")
        } catch {
            if splitSnapshot != nil, let value = options?["caeloStart"] as? String, let id = UUID(uuidString: value) {
                StartupFailure.split?.record(id)
            }
            fault("the system rejected the network settings, code=\((error as NSError).code)")
            throw error
        }

        // Only valid once the settings are applied: before that there is no
        // interface to have a descriptor for.
        let fd = tunnelDescriptor()
        note("tunnel descriptor \(fd)")
        guard fd >= 0 else {
            fault("the system provided no tunnel descriptor")
            throw NEVPNError(.connectionFailed)
        }

        let started = call { caelo_connect_fd(Int32(fd), input) }
        guard started?["ok"] as? Bool == true else {
            fault("the core could not adopt the descriptor: \(started?["error"] ?? "no reason given")")
            throw NEVPNError(.connectionFailed)
        }

        protectSockets()

        // Ждём настоящего рукопожатия, а не поднятого интерфейса.
        //
        // iOS считает туннель подключённым, как только startTunnel вернулся, и
        // человек видит «подключено» до того, как хоть один пакет дошёл до
        // сервера. Если связи нет, единственный способ это узнать — что ничего
        // не грузится. Лучше не вернуться отсюда и дать системе сказать правду.
        // For VLESS there is no handshake: the core waits for a request to
        // come back through the server instead, under the same call.
        let extended = (options?["caeloExtended"] as? NSNumber)?.boolValue == true
            && described["protocol"] as? String == "vless"
            && (described["variant"] as? String)?.hasSuffix("-xhttp") == true
            && described["mask_profile"] as? String != nil
        let timeout: Int32 = extended ? 28_000 : 12_000
        note("event=proof_start extended=\(extended) timeout_ms=\(timeout)")
        let shook = call {
            extended ? caelo_wait_stable_proxy_fd(timeout) : caelo_wait_handshake_fd(timeout)
        }
        guard shook?["handshake"] as? Bool == true else {
            if described["protocol"] as? String == "vless" {
                fault("event=start_failed reason=proxy_unconfirmed timeout_ms=\(timeout)")
                if let value = options?["caeloStart"] as? String, let id = UUID(uuidString: value) {
                    StartupFailure.shared?.record(id)
                }
            } else {
                fault("no handshake with the peer within 12s")
            }
            snapshot("start_failed")
            _ = call { caelo_disconnect_fd() }
            throw NEVPNError(.connectionFailed)
        }

        note("tunnel up")

        snapshot("started")
        healthMonitor.start(read: { [weak self] in self?.call { caelo_diagnostics_fd() } }) { [weak self] reason in
            guard let self else { return }
            self.fault("local packet transport failed: \(reason)")
            self.snapshot("local failure")
            // Keep capture routes until an explicit disconnect: ending the
            // provider here would let background traffic leave without VPN.
            self.note("capture retained until explicit disconnect")
        }
    }

    private func snapshot(_ reason: String) {
        if let status = routedStatus({ caelo_diagnostics_fd() }) { note("state (\(reason)): \(TunnelReport.summary(status))") }
        if let core = call({ caelo_log() }), let lines = core["lines"] as? [String] {
            TunnelLog.core(Array(lines.suffix(60)))
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        healthMonitor.stop()
        note("event=extension_stop reason=\(reason.rawValue) user_initiated=\(reason == .userInitiated)")
        snapshot("stopping")
        _ = call { caelo_disconnect_fd() }
        snapshot("stopped")
    }

    /// Answers the app. The app and this process share no memory, so anything
    /// the interface wants to show has to be asked for.
    override func handleAppMessage(_ data: Data) async -> Data? {
        guard let request = String(data: data, encoding: .utf8) else { return nil }

        switch request {
        case "checkProxy":
            guard TunnelLog.recording else { return nil }
            return await Task.detached(priority: .utility) {
                guard let raw = caelo_check_proxy_fd() else { return nil as Data? }
                defer { caelo_free(raw) }
                return Data(String(cString: raw).utf8)
            }.value
        case "logOn", "logOff":
            let enabled = request == "logOn"
            TunnelLog.recording = enabled
            _ = call { caelo_set_verbose(enabled ? 1 : 0) }
            if !enabled {
                _ = call { caelo_clear_log() }
                TunnelLog.clear()
            }
            return Data("ok".utf8)
        case "diagnostics":
            let core = call { caelo_log() }
            let status = routedStatus { caelo_diagnostics_fd() }
            return try? JSONSerialization.data(withJSONObject: ["lines": core?["lines"] as? [String] ?? [], "status": status ?? [:]])
        case "clearLog":
            _ = call { caelo_clear_log() }
            TunnelLog.clear()
            return Data("ok".utf8)
        case "log":
            guard let payload = call({ caelo_log() }) else { return nil }
            return try? JSONSerialization.data(withJSONObject: payload)
        case "status":
            guard let payload = routedStatus({ caelo_status_fd() }) else { return nil }
            return try? JSONSerialization.data(withJSONObject: payload)
        default:
            return nil
        }
    }

    // MARK: - The core

    /// Calls into the core and decodes what it says.
    ///
    /// Every string the core returns is ours to free, and forgetting leaks a
    /// little on every call — which is why this is the only place that talks
    /// to it.
    private func call(_ body: () -> UnsafeMutablePointer<CChar>?) -> [String: Any]? {
        guard let raw = body() else { return nil }
        defer { caelo_free(raw) }

        let json = String(cString: raw)
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }

    /// Excludes the tunnel's own sockets from the routes it just installed.
    ///
    /// Advisory, as it is on Android: a descriptor that cannot be found comes
    /// back as -1 and is skipped. Treating that as fatal would refuse to
    /// connect on a device that has no IPv6.
    private func protectSockets() {
        guard let fds = call({ caelo_socket_fds() }) else { return }
        for key in ["v4", "v6"] {
            if let fd = fds[key] as? Int, fd >= 0 {
                var flag: Int32 = 1
                setsockopt(Int32(fd), SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout<Int32>.size))
            }
        }
    }

    // MARK: - Plumbing

    private func configuration() -> String? {
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        return proto?.providerConfiguration?["config"] as? String
    }

    private var splitSnapshot: Any? {
        (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["split"]
    }

    // The core knows the peer's allowed IPs. Only this process knows what
    // NetworkExtension actually captures, so don't prove VPN health with a
    // device request which might have gone direct.
    private func routedStatus(_ body: () -> UnsafeMutablePointer<CChar>?) -> [String: Any]? {
        guard var status = call(body) else { return nil }
        if splitSnapshot != nil { status["full_ipv4"] = false }
        return status
    }

    private func applySplit(to described: inout [String: Any]) throws {
        guard let snapshot = splitSnapshot else { return }
        guard let data = snapshot as? NSData,
              let raw = try? data.decompressed(using: .lzfse),
              let policy = try? JSONSerialization.jsonObject(with: raw as Data) else {
            throw NEVPNError(.configurationInvalid)
        }
        var addresses = described["addresses"] as? [String] ?? []
        if described["protocol"] == nil { addresses.removeAll { $0.contains(":") } }
        let network: [String: Any] = [
            "policy": policy, "exclusions": true, "addresses": addresses,
            "allowed_ips": described["allowed_ips"] as? [String] ?? [],
            "dns": described["dns"] as? [String] ?? []
        ]
        let json = try JSONSerialization.data(withJSONObject: network)
        guard let input = strdup(String(decoding: json, as: UTF8.self)) else { throw NEVPNError(.configurationInvalid) }
        defer { free(input) }
        guard let plan = call({ caelo_split_routes(input) }),
              plan["ok"] as? Bool == true, let included = plan["included"] as? [String], !included.isEmpty else {
            fault("split routes rejected")
            throw NEVPNError(.configurationInvalid)
        }
        let excluded = plan["excluded"] as? [String] ?? []
        described["allowed_ips"] = included
        described["excluded_ips"] = excluded
        note("event=split_routes included=\(included.count) excluded=\(excluded.count)")
    }

    /// Turns what the core said into what the system wants to hear.
    private func settings(from described: [String: Any]) -> NEPacketTunnelNetworkSettings {
        // Set only for a protocol other than AmneziaWG (VLESS). Everything
        // that depends on it below is new for those protocols and leaves the
        // AmneziaWG settings exactly as they were.
        let registered = described["protocol"] as? String != nil

        let endpoint = (described["endpoint"] as? String) ?? ""
        var host = endpoint.split(separator: ":").first.map(String.init) ?? "127.0.0.1"
        if registered {
            // The address the core resolved the server to, when it is a name.
            // The system wants an address here, and a name split at its
            // colon is not one. Failing that, an IPv6 literal is the part in
            // brackets, not the part before its first colon.
            if let resolved = described["endpoint_address"] as? String, !resolved.isEmpty {
                host = resolved
            } else if endpoint.hasPrefix("["), let close = endpoint.firstIndex(of: "]") {
                host = String(endpoint[endpoint.index(after: endpoint.startIndex)..<close])
            }
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: host)
        settings.mtu = NSNumber(value: (described["mtu"] as? Int) ?? 1420)

        let addresses = (described["addresses"] as? [String]) ?? []
        // A prefix length is how the core writes a VLESS device's addresses;
        // the tunnel is point to point either way, so the address is what
        // counts.
        let v4 = addresses.filter { !$0.isEmpty && !$0.contains(":") }.map { $0.split(separator: "/").first.map(String.init) ?? $0 }
        if !v4.isEmpty {
            let ipv4 = NEIPv4Settings(addresses: v4, subnetMasks: v4.map { _ in "255.255.255.255" })
            // Every route the configuration allows. An empty list would leave
            // the tunnel up and carrying nothing.
            ipv4.includedRoutes = ((described["allowed_ips"] as? [String]) ?? [])
                .filter { !$0.contains(":") }
                .compactMap(Self.route)
            ipv4.excludedRoutes = (described["excluded_ips"] as? [String])?
                .filter { !$0.contains(":") }.compactMap(Self.route)
            settings.ipv4Settings = ipv4
        }

        // IPv6 is carried for a registered protocol: its device has an
        // address in both families, and leaving v6 to the physical interface
        // would send half of somebody's traffic around the tunnel.
        let v6 = addresses.filter { !$0.isEmpty && $0.contains(":") }
        if registered && !v6.isEmpty {
            let ipv6 = NEIPv6Settings(
                addresses: v6.map { $0.split(separator: "/").first.map(String.init) ?? $0 },
                networkPrefixLengths: v6.map { NSNumber(value: Int($0.split(separator: "/").last.map(String.init) ?? "") ?? 128) }
            )
            ipv6.includedRoutes = ((described["allowed_ips"] as? [String]) ?? [])
                .filter { $0.contains(":") }
                .compactMap(Self.route6)
            ipv6.excludedRoutes = (described["excluded_ips"] as? [String])?
                .filter { $0.contains(":") }.compactMap(Self.route6)
            settings.ipv6Settings = ipv6
        }

        if let dns = described["dns"] as? [String], !dns.isEmpty {
            let resolver = NEDNSSettings(servers: dns)
            // Resolution has to happen inside the tunnel, so this resolver
            // answers for everything rather than for a list of domains.
            resolver.matchDomains = [""]
            settings.dnsSettings = resolver
        }

        return settings
    }

    private static func route6(_ cidr: String) -> NEIPv6Route? {
        let parts = cidr.split(separator: "/")
        guard let address = parts.first.map(String.init) else { return nil }
        let bits = parts.count > 1 ? Int(parts[1]) ?? 128 : 128
        if bits == 0 { return NEIPv6Route.default() }
        return NEIPv6Route(destinationAddress: address, networkPrefixLength: NSNumber(value: bits))
    }

    private static func route(_ cidr: String) -> NEIPv4Route? {
        let parts = cidr.split(separator: "/")
        guard let address = parts.first.map(String.init) else { return nil }
        let bits = parts.count > 1 ? Int(parts[1]) ?? 32 : 32

        if address == "0.0.0.0" && bits == 0 { return NEIPv4Route.default() }

        var mask: UInt32 = bits == 0 ? 0 : ~UInt32(0) << (32 - bits)
        let octets = (0..<4).map { _ -> String in
            defer { mask <<= 8 }
            return String((mask & 0xFF00_0000) >> 24)
        }
        return NEIPv4Route(destinationAddress: address, subnetMask: octets.joined(separator: "."))
    }

    /// The descriptor behind packetFlow.
    ///
    /// There is no public accessor, and the obvious trick — reading
    /// packetFlow's "socket.fileDescriptor" key path — is undocumented and has
    /// stopped working. So the socket is found rather than asked for: every
    /// descriptor this process holds is examined until one turns out to be
    /// connected to the kernel's utun control, which only the tunnel's can be.
    ///
    /// The approach is wireguard-apple's, which has survived a decade of iOS
    /// releases the key path did not.
    ///
    /// The alternative is copying every packet through readPackets and
    /// writePackets, at a copy in each direction for no benefit.
    private func tunnelDescriptor() -> Int32 {
        var control = ctl_info()
        withUnsafeMutablePointer(to: &control.ctl_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: $0.pointee)) {
                _ = strcpy($0, "com.apple.net.utun_control")
            }
        }

        for fd in Int32(0)...1024 {
            var address = sockaddr_ctl()
            var length = socklen_t(MemoryLayout.size(ofValue: address))
            var result: Int32 = -1

            withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    result = getpeername(fd, $0, &length)
                }
            }
            guard result == 0, address.sc_family == AF_SYSTEM else { continue }

            if control.ctl_id == 0, ioctl(fd, CTLIOCGINFO, &control) != 0 { continue }
            if address.sc_id == control.ctl_id { return fd }
        }

        return -1
    }
}
