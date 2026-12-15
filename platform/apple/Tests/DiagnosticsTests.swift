import Foundation
import XCTest
@testable import CaeloAppleDiagnostics

final class DiagnosticsTests: XCTestCase {
    func testTransportWindowsSeparateSocketEventsFromStallsAndSessionChanges() {
        var monitor = TransportWindows()
        func sample(_ time: Double, _ tx: Int, _ rx: Int, sockets: Int = 1, session: Int = 1) -> String? {
            let counters: [String: Any] = [
                "tun_uplink_bytes": tx, "tun_downlink_bytes": rx,
                "peer_tcp_attempts": sockets, "peer_closed": sockets - 1,
                "peer_eof": sockets - 1, "peer_tx_bytes": tx * 2,
                "peer_rx_bytes": rx * 2, "server_name": "secret.invalid"
            ]
            return monitor.observe(["protocol": "VLESS", "since_unix": session, "diagnostics": ["counters": counters]], at: time)
        }
        XCTAssertNil(sample(0, 100, 100))
        XCTAssertNil(sample(2, 100, 100))
        XCTAssertNil(sample(4, 110, 100))
        let gap = sample(6, 125, 100)
        XCTAssertTrue(gap?.contains("signal=tx_without_rx") == true)
        XCTAssertTrue(gap?.contains("peer_tx=30 peer_rx=0") == true)
        XCTAssertNil(sample(8, 130, 100))
        XCTAssertTrue(sample(10, 140, 180)?.contains("signal=rx_returned") == true)
        let socket = sample(12, 150, 200, sockets: 2)
        XCTAssertTrue(socket?.contains("signal=socket dial=1 failed=0 closed=1 eof=1") == true)
        XCTAssertFalse(socket?.contains("secret") == true)
        XCTAssertNil(sample(14, 1, 0, session: 2))
        XCTAssertNil(sample(16, 2, 0, session: 2))
        XCTAssertNil(sample(30, 50, 0, session: 2))
        XCTAssertNil(sample(32, 60, 0, session: 2))
    }

    func testStartupFailureOnlyAppliesToOneExactAttempt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = StartupFailure(url: directory.appendingPathComponent("start.failed"))
        let current = UUID()
        XCTAssertFalse(marker.take(current))
        marker.record(current)
        XCTAssertFalse(marker.take(UUID()))
        XCTAssertTrue(marker.take(current))
        XCTAssertFalse(marker.take(current))
    }

    func testAddressRedactionPreservesTimestampAndTransportCounters() {
        let line = "2026-12-15T12:15:05.001Z  name.example.test:443 192.0.2.45:8443 [2001:db8::4]:443 https://example.invalid/path?secret=hidden"
        let redacted = TunnelReport.redact(line)
        XCTAssertTrue(redacted.hasPrefix("2026-12-15T12:15:05.001Z"))
        for value in ["example", "192.0.", "2001:", "hidden"] {
            XCTAssertFalse(redacted.contains(value))
        }
        let value = TunnelReport.summary(["up": true, "mask_profile": "tcp-split", "full_ipv4": true,
            "diagnostics": ["counters": ["tx_bytes": 17, "rx_bytes": 4,
            "outbound_uplink_bytes": 222, "outbound_downlink_bytes": 555]]])
        for field in ["mask_profile", "tcp-split", "tx_bytes", "rx_bytes", "outbound_uplink_bytes", "outbound_downlink_bytes"] {
            XCTAssertTrue(value.contains(field))
        }
    }
    func testLiveExportKeepsTheFailureWithoutStopping() throws {
        let line = "12:00:01.123  vless: packet guard stopped: descriptor closed"
        let saved = ["12:00:00.000  tunnel up", TunnelReport.coreLine(line)]
        let payload: [String: Any] = ["lines": [line], "status": ["up": false, "diagnostics": ["failure": "descriptor closed", "counters": ["guard_host_read_packets": 8, "guard_write_pressure_events": 3]]]]
        let live = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        let result = TunnelReport.render(saved: saved, live: live)
        XCTAssertTrue(result.contains("state (live)"))
        XCTAssertTrue(result.contains("guard_write_pressure_events"))
        XCTAssertTrue(result.contains("\"failure\":\"descriptor closed\""))
        XCTAssertEqual(result.components(separatedBy: TunnelReport.coreLine(line)).count, 2)
    }
    func testMissingOrOldExtensionUsesPersistedHistory() {
        for live in [nil, "not JSON"] as [String?] {
            let result = TunnelReport.render(saved: ["12:00:00.000  error: saved failure"], live: live)
            XCTAssertTrue(result.contains("saved failure"))
            XCTAssertTrue(result.contains("live extension unavailable"))
        }
    }
    func testSecretsAndUnexpectedStatusFieldsStayOutOfExport() {
        let uuid = "12345678-1234-1234-1234-123456789abc"
        let key = String(repeating: "A", count: 43) + "="
        let input = "vless://\(uuid)@example.invalid:443 private_key=\(key) https://example.invalid/sub/private-token"
        let text = TunnelReport.render(saved: [input], live: nil)
        XCTAssertFalse(text.contains(uuid)); XCTAssertFalse(text.contains(key)); XCTAssertFalse(text.contains("private-token"))
        let summary = TunnelReport.summary(["up": true, "config": input, "endpoint": "example.invalid:443", "diagnostics": ["counters": ["secret": 1, "guard_host_read_packets": 3]]])
        XCTAssertFalse(summary.contains("example.invalid")); XCTAssertFalse(summary.contains("secret"))
        XCTAssertTrue(summary.contains("guard_host_read_packets"))
    }
    func testStoreMigratesLegacyAndSerializesWriters() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("tunnel.log")
        try "old session".write(to: legacy, atomically: true, encoding: .utf8)
        let store = TunnelLogStore(url: root.appendingPathComponent("Library/Caches/Caelo/tunnel.log"), legacyURL: legacy)
        XCTAssertEqual(store.read(), ["old session"])
        DispatchQueue.concurrentPerform(iterations: 100) { i in store.write(lines: ["line \(i)"]) }
        XCTAssertEqual(Set(store.read()).count, 101)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        store.write(lines: ["new session"], truncate: true)
        XCTAssertEqual(store.read(), ["new session"])
        store.clear(); XCTAssertEqual(store.read(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        let bounded = TunnelLogStore(url: root.appendingPathComponent("bounded.log"), limit: 3)
        bounded.write(lines: ["1", "2", "2", "3", "4"])
        XCTAssertEqual(bounded.read(), ["2", "3", "4"])
    }
    func testRacingIPCReplyCompletesExactlyOnce() {
        let lock = NSLock(); var count = 0
        let reply = TunnelReply { _ in lock.lock(); count += 1; lock.unlock() }
        DispatchQueue.concurrentPerform(iterations: 100) { i in reply.finish(i == 0 ? nil : "late reply") }
        XCTAssertEqual(count, 1)
        var result: String? = "untouched"
        let timeout = TunnelReply { result = $0 }
        timeout.finish(nil); timeout.finish("late")
        XCTAssertNil(result)
    }
    func testMonitorIgnoresPressureAndReportsPermanentFailureOnce() {
        let lock = NSLock(); var failed = false; var callbacks = 0
        let signalled = DispatchSemaphore(value: 0)
        let inspected = DispatchSemaphore(value: 0)
        let monitor = TunnelHealthMonitor()
        monitor.start(interval: .milliseconds(2), read: {
            lock.lock(); let failure = failed; lock.unlock()
            if !failure { inspected.signal() }
            return ["up": !failure, "diagnostics": ["failure": failure ? "closed descriptor" : "", "counters": ["guard_write_pressure_events": 100]]]
        }, onFailure: { reason in
            XCTAssertEqual(reason, "closed descriptor")
            callbacks += 1
            monitor.stop() // Safe from the monitor's own queue too.
            signalled.signal()
        })
        XCTAssertEqual(inspected.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(signalled.wait(timeout: .now() + .milliseconds(5)), .timedOut)
        lock.lock(); failed = true; lock.unlock()
        XCTAssertEqual(signalled.wait(timeout: .now() + 1), .success)
        monitor.stop()
        XCTAssertEqual(callbacks, 1)
        monitor.start(interval: .milliseconds(2), read: { nil }, onFailure: { _ in XCTFail("missing data is not a fatal packet failure") })
        monitor.stop()
        XCTAssertNil(TunnelReport.failure(["up": false]))
    }
}
