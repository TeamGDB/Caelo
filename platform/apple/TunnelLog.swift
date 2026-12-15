import Foundation

/// NetworkExtension sends "disconnected" for both cancellation and a
/// rejected startup. Pass only a random per-start ID to the containing app,
/// even with diagnostics off. An older extension cannot fail a new start.
struct StartupFailure {
    static let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: "group.team.gdb.caelo"
    ).map { StartupFailure(url: $0.appendingPathComponent("Library/Caches/Caelo/start.failed")) }
    static let split = shared.map { StartupFailure(url: $0.url.appendingPathExtension("routes")) }
    let url: URL

    func record(_ id: UUID) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(id.uuidString.utf8).write(to: url, options: .atomic)
    }

    func take(_ id: UUID) -> Bool {
        guard (try? Data(contentsOf: url)) == Data(id.uuidString.utf8) else { return false }
        try? FileManager.default.removeItem(at: url)
        return true
    }
}

/// Bounded, serialized lifecycle history shared with the app. Live core lines
/// are requested separately, so an export need not stop the VPN to see a fault.
enum TunnelLog {
    private static let defaults = UserDefaults(suiteName: "group.team.gdb.caelo")
    static var recording: Bool {
        get { defaults?.bool(forKey: "diagnosticsEnabled") == true }
        set { defaults?.set(newValue, forKey: "diagnosticsEnabled") }
    }
    private static let store: TunnelLogStore? = {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.team.gdb.caelo") else { return nil }
        return TunnelLogStore(url: root.appendingPathComponent("Library/Caches/Caelo/tunnel.log"), legacyURL: root.appendingPathComponent("tunnel.log"))
    }()
    static func begin() {
        write(lines: ["\(stamp())  event=extension_start"], truncate: false)
    }
    static func stamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
    static func note(_ message: String) { write(lines: ["\(stamp())  \(message)"], truncate: false) }
    static func core(_ lines: [String]) { write(lines: lines.map(TunnelReport.coreLine), truncate: false) }
    static func read() -> [String] { recording ? store?.read() ?? [] : [] }
    static func clear() { store?.clear() }
    private static func write(lines: [String], truncate: Bool) {
        if recording { store?.write(lines: lines, truncate: truncate) }
    }
}

final class TunnelLogStore {
    private let lock = NSLock()
    private let url: URL
    private let legacyURL: URL?
    private let limit: Int
    init(url: URL, legacyURL: URL? = nil, limit: Int = 400) { self.url = url; self.legacyURL = legacyURL; self.limit = limit }
    func read() -> [String] { lock.lock(); defer { lock.unlock() }; return readUnlocked() }
    func clear() {
        lock.lock(); defer { lock.unlock() }
        for path in [url, legacyURL].compactMap({ $0 }) { try? FileManager.default.removeItem(at: path) }
    }
    private func readUnlocked() -> [String] {
        for path in [url, legacyURL].compactMap({ $0 }) {
            if let text = try? String(contentsOf: path, encoding: .utf8) { return text.split(separator: "\n").map(String.init) }
        }
        return []
    }
    func write(lines: [String], truncate: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        var kept = truncate ? [] : readUnlocked()
        var seen = Set(kept)
        for line in lines.map(TunnelReport.redact) where seen.insert(line).inserted { kept.append(line) }
        if kept.count > limit { kept.removeFirst(kept.count - limit) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try kept.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            // Once migrated, a purged cache must not resurrect an older attempt.
            if let legacyURL, legacyURL != url { try? FileManager.default.removeItem(at: legacyURL) }
        } catch { /* The live core report remains available if persistence fails. */ }
    }
}

/// Formatting is independent of NetworkExtension so malformed/old IPC replies
/// and redaction can be tested without changing a real machine's VPN.
enum TunnelReport {
    private static let secrets = try! NSRegularExpression(pattern:
        #"(?i)[a-z][a-z0-9+.-]*://[^\s]+|(?:private|public|preshared|headerprotection)[_ ]?key\s*[=:]\s*\S+|(?:password|token|secret|authorization)\s*[=:]\s*(?:bearer\s+)?\S+|\b(?:\d{1,3}\.){3}\d{1,3}\b(?::\d+)?|\[[0-9a-f:%._-]+\](?::\d+)?|(?:[0-9a-f]{0,4}:){3,}[0-9a-f]{0,4}|[0-9a-f]{0,4}::[0-9a-f]{0,4}|\b(?:[a-z0-9_-]+\.)+[a-z]{2,}\b(?::\d+)?|[A-Za-z0-9+/_-]{42,}={0,2}|\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b"#)
    static func redact(_ text: String) -> String {
        secrets.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "<redacted>")
    }
    static func coreLine(_ line: String) -> String {
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return "\(TunnelLog.stamp())  core \(line)" }
        return "\(parts[0])  core \(parts[1])"
    }
    static func failure(_ status: [String: Any]) -> String? {
        guard let details = status["diagnostics"] as? [String: Any],
              let reason = details["failure"] as? String, !reason.isEmpty else { return nil }
        return redact(reason)
    }
    static func summary(_ status: [String: Any]) -> String {
        var safe: [String: Any] = [:]
        for key in ["up", "protocol", "variant", "since_unix", "handshake_unix", "latency_ms", "mask_profile", "full_ipv4"] {
            if let value = status[key] { safe[key] = value }
        }
        if let details = status["diagnostics"] as? [String: Any] {
            if let counters = details["counters"] as? [String: Any] {
                let allowed = ["rx_bytes", "tx_bytes", "outbound_uplink_bytes", "outbound_downlink_bytes", "last_reply_unix_ms", "last_probe_unix_ms",
                    "tun_uplink_bytes", "tun_downlink_bytes", "peer_tcp_attempts", "peer_tcp_connected",
                    "peer_tcp_failed", "peer_first_write", "peer_first_read", "peer_read_failed", "peer_write_failed",
                    "peer_tx_bytes", "peer_rx_bytes", "peer_closed", "peer_eof", "peer_io_errors",
                    "guard_peer_packets", "guard_tcp_starts", "guard_udp_packets",
                    "guard_host_read_packets", "guard_engine_write_packets", "guard_engine_read_packets",
                    "guard_host_write_packets", "guard_ipv6_filtered_packets", "guard_write_pressure_events",
                    "guard_dropped_packets", "guard_last_host_read_ms", "guard_last_engine_read_ms"]
                var numbers: [String: Any] = [:]
                for key in allowed { if let value = counters[key] as? NSNumber { numbers[key] = value } }
                safe["counters"] = numbers
            }
            if let reason = failure(status) { safe["failure"] = reason }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "unavailable" }
        return redact(text)
    }
    static func render(saved: [String], live: String?, now: Date = Date()) -> String {
        var lines = saved
        if let data = live?.data(using: .utf8),
           let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let core = payload["lines"] as? [String] { lines.append(contentsOf: core.map(coreLine)) }
            if let status = payload["status"] as? [String: Any] {
                lines.append("\(TunnelLog.stamp(now))  state (live): \(summary(status))")
            }
        } else {
            lines.append("\(TunnelLog.stamp(now))  diagnostics: saved history; live extension unavailable")
        }
        var seen = Set<String>()
        return lines.map(redact).filter { seen.insert($0).inserted }.joined(separator: "\n")
    }
}

/// A reply and its timeout may arrive together. Flutter results must fire once.
final class TunnelReply {
    private let lock = NSLock()
    private var callback: ((String?) -> Void)?
    init(_ callback: @escaping (String?) -> Void) { self.callback = callback }
    func finish(_ value: String?) {
        lock.lock(); let done = callback; callback = nil; lock.unlock()
        done?(value)
    }
}

/// A new TCP socket inside one XHTTP pool is independent of VPN lifecycle.
/// Observe the existing two-second samples, without sending any traffic.
struct TransportWindows {
    private var previous: (session: Int64, time: TimeInterval, values: [String: Int64])?
    private var waitingSince: TimeInterval?
    private var reported = false

    mutating func observe(_ status: [String: Any], at now: TimeInterval) -> String? {
        guard status["protocol"] as? String == "VLESS",
              let session = (status["since_unix"] as? NSNumber)?.int64Value,
              let details = status["diagnostics"] as? [String: Any],
              let counters = details["counters"] as? [String: Any],
              counters["peer_tcp_attempts"] != nil,
              counters["tun_downlink_bytes"] != nil else {
            self = TransportWindows()
            return nil
        }
        let fields = [
            ("dial", "peer_tcp_attempts"), ("failed", "peer_tcp_failed"),
            ("closed", "peer_closed"), ("eof", "peer_eof"), ("errors", "peer_io_errors"),
            ("peer_tx", "peer_tx_bytes"), ("peer_rx", "peer_rx_bytes"),
            ("proxy_tx", "outbound_uplink_bytes"), ("proxy_rx", "outbound_downlink_bytes"),
            ("tun_tx", "tun_uplink_bytes"), ("tun_rx", "tun_downlink_bytes"),
            ("pressure", "guard_write_pressure_events"), ("dropped", "guard_dropped_packets")
        ]
        var current: [String: Int64] = [:]
        for (label, key) in fields {
            current[label] = (counters[key] as? NSNumber)?.int64Value ?? 0
        }
        defer { previous = (session, now, current) }
        guard let old = previous, session == old.session, now > old.time, now - old.time <= 5,
              current.allSatisfy({ $0.value >= old.values[$0.key, default: 0] }) else {
            waitingSince = nil
            reported = false
            return nil
        }
        func delta(_ key: String) -> Int64 { current[key, default: 0] - old.values[key, default: 0] }
        var events = [String]()
        if ["dial", "failed", "closed", "eof", "errors"].contains(where: { delta($0) > 0 }) {
            events.append("socket")
        }
        if delta("dropped") > 0 { events.append("drop") }
        // Require continuing uplink activity. Silence can simply mean idle.
        if delta("tun_rx") > 0 || delta("tun_tx") == 0 {
            if reported && delta("tun_rx") > 0 { events.append("rx_returned") }
            waitingSince = nil
            reported = false
        } else {
            let began = waitingSince ?? old.time
            waitingSince = began
            if !reported && now - began >= 3.5 {
                reported = true
                events.append("tx_without_rx")
            }
        }
        guard !events.isEmpty else { return nil }
        let values = fields.map { "\($0.0)=\(delta($0.0))" }.joined(separator: " ")
        return "event=transport_window since=\(session) ms=\(Int((now - old.time) * 1000)) signal=\(events.joined(separator: ",")) \(values)"
    }
}

/// Watch only a confirmed local failure, not idle traffic or an absent reply.
/// It runs in the extension even when the app is in the background.
final class TunnelHealthMonitor {
    private let queue = DispatchQueue(label: "team.gdb.caelo.tunnel-health")
    private let key = DispatchSpecificKey<Bool>()
    private var timer: DispatchSourceTimer?
    init() { queue.setSpecific(key: key, value: true) }
    deinit { stop() }
    private func serialized(_ body: () -> Void) {
        if DispatchQueue.getSpecific(key: key) == true { body() } else { queue.sync(execute: body) }
    }
    func start(interval: DispatchTimeInterval = .seconds(2), read: @escaping () -> [String: Any]?, onFailure: @escaping (String) -> Void) {
        serialized {
            timer?.cancel()
            let next = DispatchSource.makeTimerSource(queue: queue)
            var lastSample = Date()
            var windows = TransportWindows()
            next.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(100))
            next.setEventHandler { [weak self] in
                guard let self, let status = read() else { return }
                if TunnelLog.recording {
                    if let line = windows.observe(status, at: ProcessInfo.processInfo.systemUptime) {
                        TunnelLog.note(line)
                    }
                    if Date().timeIntervalSince(lastSample) >= 20 {
                        lastSample = Date()
                        TunnelLog.note("event=traffic_sample \(TunnelReport.summary(status))")
                    }
                } else {
                    windows = TransportWindows()
                }
                guard let failure = TunnelReport.failure(status) else { return }
                self.timer?.cancel(); self.timer = nil
                onFailure(failure)
            }
            timer = next; next.resume()
        }
    }
    func stop() { serialized { timer?.cancel(); timer = nil } }
}
