# core

The engine behind Caelo: the tunnel, subscriptions, node selection, connection state,
statistics, scheduling.

It is a Go module inside the application's repository rather than beside it. The FFI
surface between the two changes often enough that having to land it in two repositories,
in order, was the more expensive arrangement.

> **Status: early development.** The AmneziaWG transport works end to end. Nothing above
> it exists yet.

## Design

What lives here is everything about a configuration: what is in one, whether it carries
traffic, and how to raise it. One at a time.

What does not live here is subscriptions. A subscription is a way of delivering a document
— a link, a request, a refresh interval, a cached last-good copy, a remaining-traffic
header, several sources merged. A tunnel executes none of it, and the app is where the user
edits it, so that is where it belongs. Nor does choosing which node to use: that is the
app's, measured from the device, because the server cannot know where the device is.

What must stay in one place is connection state, because state kept in two will eventually
disagree with itself about what is connected.

**Nothing will be forked.** AmneziaWG comes from
[amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go) and VLESS from
[Xray-core](https://github.com/XTLS/Xray-core), both as published Go modules. Upgrading
either is a version bump. See [ATTRIBUTION.md](ATTRIBUTION.md) for licences and
[the app's README](../README.md#architecture) for why the alternative — forking
`sagernet/wireguard-go` and porting the obfuscation in — was rejected.

Pinned versions:

| Dependency | Version |
| --- | --- |
| amneziawg-go | v3.1.20260814 |
| Xray-core | v26.11.9 (a pseudo-version in `go.mod`; see below) |

### Protocols

AmneziaWG is the path the core was built around, and it is left exactly as it was.
Everything else registers itself in `internal/protocol` with what the rest of the core
asks of any node:

| | |
| --- | --- |
| `Describe` | addresses, MTU, DNS, routes and endpoint, for a host building a device |
| `Pin` | the server's address, resolved now, for a host routing it around the tunnel |
| optional `Prepare` | verify exit capabilities before a hosted platform creates its device |
| `Dial` | carry this process's own connections, with no device: the probe and the in-process tunnel |
| `Attach` | run over a device the platform created (Android, iOS, macOS extension) |
| `Create` | make a device of its own (the Linux and Windows service) |

`caelo_describe`, `caelo_probe`, `caelo_connect`, `caelo_connect_fd`, the service and
`caelo-probe` ask the registry first; a configuration nothing claims is AmneziaWG.
`caelo_capabilities` reports what is registered, and `caelo_validate` whether a node can
run, for the app's subscription reader. Adding a protocol is a package that implements
`protocol.Config` and calls `protocol.Register` from `init`, and a line in
`internal/protocol/all`.

### Xray-core

`internal/vless` reads a `vless://` link, refuses what it cannot honour with a reason,
renders Xray's own JSON configuration, and runs it. JSON rather than Xray's protobuf types,
because the JSON is the configuration language Xray keeps compatible across releases.
Packets reach Xray through its own TUN input: the platform's descriptor on Android and Apple
platforms, a device Xray creates on Linux and Windows. "The server is there" is bytes coming
back from it, and a quiet tunnel is asked once when someone wants to know.

Xray tags releases `v26.11.9` but its module path has no `/v26`, so Go cannot take a tag by
name; the tag's commit is pinned instead. `scripts/update-xray.sh v26.12.1` (from the
repository root) resolves the tag, pins it, checks that the linked Xray reports that
release, updates the attribution tables, and runs the VLESS tests against a real Xray
server from the same release. The release is what diagnostics show, read from Xray itself.

Android builds pass `-checklinkname=0`, as Xray's own Android releases do:
`github.com/wlynxg/anet`, which Xray uses to list interfaces on Android, links into the
standard library.

### VLESS address families on hosted devices

Before Android or an Apple packet extension creates its interface, `caelo_describe`
pins the endpoint. For masked VLESS on iOS and masked XHTTP on Android,
the live Xray instance checks IPv6
once the tunnel has passed its startup check and the phone requests IPv6.
Other hosted clients check during preparation. Two explicit IPv6
destinations receive certificate-verified TLS handshakes. Either success enables
IPv6, and the probe is bounded to three seconds. Failure or timeout means IPv4-only.
Validation and subscription parsing remain network-free. The prepared configuration
is consumed once by the matching `caelo_connect_fd`, expires after 30 seconds, and
is invalidated by cancellation or a new preparation.

When preparation determines the exit is IPv4-only, Android advertises only
the supported family in `VpnService.Builder`. Omitting IPv6
addresses, routes and DNS leaves that family blocked by Android, with no bypass
([VpnService.Builder contract](https://developer.android.com/reference/android/net/VpnService.Builder#allowFamily(int))).
Apple and Android's live XHTTP startup keep the IPv6 capture route.
When IPv6 is unconfirmed, a packet guard returns
ICMPv6 no-route errors before Xray can accept TCP, allowing browser IPv4 fallback.
The guard never sends those packets outside the VPN. A direct unprepared Android
attach uses the same guard. Desktop system-tunnel IPv6 blocking is unchanged.

Tests exercise real Xray exits with IPv6 enabled and blocked, certificate checks,
cancellation, packet framing and checksums, plus a complete hosted FD path using
an in-process client network stack without touching the host's routes.

### Packet pressure and hosted diagnostics

The Apple IPv6 guard uses bounded Unix datagram queues. Temporary ENOBUFS,
EAGAIN or EINTR writes get at most four attempts with 1/2/4 ms waits; sustained
pressure drops that packet while keeping the bridge alive. Closing interrupts
the wait. This is packet loss under congestion, not an unbounded queue or a
restart of every connection. Permanent local errors preserve the first cause.

`caelo_diagnostics_fd` returns local state without triggering reachability
requests. `diagnostics.counters` contains packet counts in both directions,
IPv6 filtering, temporary write pressure, dropped packets and last activity.
It never contains packet payloads, target URLs or credentials. A permanent
`diagnostics.failure` also makes `up` false; a quiet server or queue pressure
alone does not. The existing status call still supplies its live measurements.

See [issue #176](https://github.com/TeamGDB/Caelo/issues/176) and the
[change journal](../docs/change-journal/0033-ios-packet-pressure-and-diagnostics.md).

## Layout

| Path | What it is |
| --- | --- |
| `internal/protocol` | The registry every protocol other than AmneziaWG plugs into |
| `internal/vless` | VLESS share links, run on Xray-core |
| `internal/awg` | AmneziaWG configuration: parsing `.conf`, rendering the device's UAPI form |
| `internal/tunnel` | A tunnel that stays up, for the app to drive |
| `internal/probe` | One tunnel on a userspace stack, one request through it, nothing on the host |
| `internal/system` | Taking over the machine's routing and DNS, and putting them back |
| `internal/systunnel` | A tunnel that carries the whole machine, for whoever holds the privilege |
| `internal/ipc` | The four commands the app may ask the privileged service for |
| `cmd/caelo-service` | The privileged half on Linux. Started by its socket, gone when idle |
| `cmd/caelo-probe` | Brings up one tunnel and makes one request through it |
| `cmd/caelo-tun` | Routes the whole machine through a tunnel. Needs root |
| `libcaelo` | The core as a C shared library, for the desktop apps |

## caelo-probe

The smallest thing that proves the transport works. It runs entirely in userspace on a
gVisor netstack, so it needs no privileges and creates no interface on the host — nothing
outside the process is routed through the tunnel.

```bash
go run ./cmd/caelo-probe -config /path/to/tunnel.conf
```

```
endpoint    203.0.113.10:45330
address     [10.8.1.23]
mtu         1376
obfuscation jc=6 jmin=10 jmax=50 s1=112 s2=70 s3=33 s4=9
signatures  i1 (310 bytes of chain)

https://ifconfig.me/ip → 200 OK in 7.3s
203.0.113.10
```

If the address it prints is the endpoint's rather than yours, traffic went through the
tunnel. Add `-v` to watch the handshake.

The same thing is available to the app as `caelo_probe(config, url, timeoutMs)`. That is
how a list of candidates is worked down: connecting each one for real to find out would
raise and drop a *system* tunnel per candidate, which on iOS and Android restarts the
tunnel extension and drops every connection on the device each time round. It is also a
stronger answer than a ping — a server can answer ICMP and still refuse the handshake, and
an obfuscated endpoint is supposed to ignore anything that is not the right first packet.
Only a reply that came back through the tunnel proves the node works.

The server list uses the separate
`caelo_measure_latency(config, url, timeoutMs)` call. It performs the same
proving request first. For AWG, `latency_ms` measures a TCP round trip
through the exit, falling back to the handshake or a second HTTPS request.
VLESS times a second HTTPS request. `elapsed_ms` covers the first request,
including establishment.

Junk packets, header magic ranges and signature packets are passed to the device layer as
the strings they arrived as. That grammar already has one implementation and does not need
a second one here to disagree with it.

### Connection masking

The mask or wand on the home screen and **Settings → Connection → Masking** open
the same controls. With the VPN disconnected, select a provisioned server,
run **Test connection**, enable masking and repeat. This checks
HTTPS inside a temporary tunnel and reports the measured latency. It
doesn't switch the selected server until you choose **Use this server**.
The next connection uses the saved settings. UDP and TCP can be turned off
independently. The master switch defaults to off.

The [client's optional auto-selector](../lib/core/mask_picker.dart) uses
`caelo_validate` to skip incompatible profiles before opening a socket. It
tries the last successful profile for that exact configuration, the manual
preference and then the remaining built-in profiles in catalogue order.
By default the first HTTPS 2xx wins. The app probes one candidate per configuration
in background measurements and up to four when connecting. **Find a profile**
allows the entire compatible list for the selected server. Cancellation
discards the pending result and prevents further attempts. A failed search
never enables a plain fallback. Only explicit transport settings can do that.

**Extended check** is an opt-in setting for automatic profile selection.
`caelo_measure_stability` keeps one tunnel open for four nonempty HTTPS
2xx responses. The first request uses the normal cold deadline. Each later
request starts five seconds after the previous reply and has at most five
seconds to complete. Redirects fail the check. AmneziaWG retains one device
and UDP bind. A VLESS probe also forbids reopening the HTTP stream. The
reported latency excludes the waits. `caelo_stability_progress` reads the
reply count or cancels one pending check by its token. For VLESS, the final
step also requires two new concurrent TLS streams to the same target.
In the standalone test XHTTP starts a separate Xray with the same profile and an empty connection
pool so that a surviving connection cannot hide a failed reconnect.
Vision uses the running proxy. Neither test requests additional HTTP bodies.

For a manually selected server the app can consume the last successful
profile test once within 60 seconds. It checks the exact configuration
digest, saved profile, network and settings revisions after subscription
sync. Automatic server selection still probes its candidates independently.

On iOS and Android, a manually selected XHTTP node with a single configuration
can start the first automatic TCP profile directly in the system VPN.
Without a recent manual result, the client verifies its live Xray before
forwarding device packets. The optional extended check runs the same four
HTTPS requests and two new TLS streams on that instance within 28 seconds.
It retains the working transport on success. A rejected startup can trigger
standalone checks of up to three other profiles for the same node.

The portable Windows client runs the same check in its own Xray instance.
The installed system service has a separate connection lifecycle. The portable
client verifies traffic from Caelo only and leaves other applications' routes
unchanged.

The app requires `stability_checks == 4` before promoting a profile, including
a previous winner. Short background measurements can still populate the
latency list. In this mode they cannot save a profile or trigger a move to a
faster server.

**Test profile** checks exactly the selected compatible profile. A failed
test preserves the last working profile and the server's previous latency.
The local history contains at most 128 SHA-256 digests and their profile
IDs. For a known Wi-Fi or mobile data path, the digest includes the path
type and the exact configuration. Forgetting the account clears it. No selection data is
included in subscription requests. The core receives the verified profile
using the same header as a manual choice.

Flutter and [the Go core](internal/zapret2/) read the same
[catalogue](internal/zapret2/profiles.json). The app prefixes a runtime
copy of the node with `caelo-mask/1 <udp-id> <tcp-id>\n`. Each field is a
built-in ID or `off`. The core validates the version, IDs and transport.
No marker goes into subscription storage or requests to the provider.
The old `caelo-awg-start/1` marker retains the signatures-first behaviour.
Use a matching core in the app, tunnel service and extension.

Registered protocols opt in by implementing
[`protocol.Maskable`](internal/protocol/protocol.go). Apply the relevant
part of `zapret2.Selection` to a connection-local copy. Preserve the plan
in `Pin`, `Prepare`, `Dial`, `Attach` and `Create`. A UDP adapter can
describe the initial batch with `DatagramLayout` and provide send, reply
and TTL callbacks. A stream adapter uses `Selection.Stream()` at the
socket boundary. Each adapter checks its own compatibility constraints.

AmneziaWG uses [a bind wrapper](internal/awg/startup.go). With positive
`Jc`, the default `udplen-jumbo-late` sends one 1600-byte noise datagram,
waits 160 ms, then sends any I1–I5 signatures and the original initiation.
The bind recognises new initiations using the peer's MAC1, including
retries and rekeys. The old local header keeps its one-shot behaviour.
The previous `udplen-jumbo-only-delay` sends
the signatures before the noise. The [bundled Lua functions](ATTRIBUTION.md#zapret2)
work with local options and packet data. No external scripts are accepted.

VLESS over TCP uses Xray's per-outbound `finalmask` fragment settings
below TLS or REALITY. `tcp-split`, `tcp-multi` and `tcp-compact` change the
way Xray splits the first write while preserving its bytes. The OS may
coalesce writes. Other profiles apply bounded, ordered byte ranges through
a per-outbound Xray mask. TLS record changes require TLS. HTTP/3-only XHTTP
can use compatible UDP preambles. Neither adapter requires a packet
interception driver or a second server. The optional `tcp-xhttp-share`
profile uses one XHTTP client for compatible HTTP/2 links without custom
`extra` settings. It cannot help if the first connection carries no response.

### Direct AmneziaWG trials

`caelo-probe -trial` reads one local AWG configuration, one endpoint JSON
object or a VLESS link from standard input. Run each profile sequentially.
Use a test peer that has no other live sessions.

```sh
go build -o build/caelo-probe ./cmd/caelo-probe
build/caelo-probe -trial list
for profile in baseline app baseline; do
  build/caelo-probe -trial "$profile" -timeout 10s < /path/to/test.conf
done
build/caelo-probe -trial tcp-split -timeout 10s < /path/to/test.link
```

`baseline` preserves the supplied configuration, including existing
obfuscation. `app` runs the default profile for that transport through the
same Go path as the application. For an AWG comparison, pass
`-trial app -pair baseline-first` or `-trial app -pair profile-first`.
The second probe reopens the port selected by the OS for the first probe
after a one-second pause. A new process starts with a fresh socket. Compare
both orders and report reused ports separately. Port reuse on the host does
not guarantee the same external mapping.

| Profiles | Effect |
| --- | --- |
| `dtls`, `quic`, `stun`, `ntp`, `dht-dn`, `fake-*` | Send a preamble before the first AWG batch. The DHT operation applies to the sample. The numbered profiles repeat the upstream default QUIC sample. |
| `send`, `send-delay`, `drop-noise` | Retry the first initiation once after 250 ms of silence, delay it, or omit its optional signature and junk packets. |
| `udplen-junk*`, `udplen-jumbo-*`, `udplen-1200-only*`, `dht-junk` | Resize the last junk datagram. Some variants move it first or omit other junk. Requires a positive `Jc`. The initiation is unchanged. |
| Other `udplen-*` and `stun-pad` | Adjust only the random trailer of the first initiation. Requires `RandomTrailers`. |
| `pktmod-*`, `dtls-ttl`, `quic-ttl` | Set the IPv4 TTL on this tunnel's socket. The latter two restore the original value before the AWG batch. |

Other profiles combine these actions. Each trial uses the same destination
as its input. Some profiles act on outgoing traffic after an idle period
or at a bounded interval. Transport padding is applied by AWG before
encryption. Lua sees lengths and sample data.
The Go code enforces the minimum initiation size. The OS decides whether
to fragment an oversized UDP datagram. A successful send cannot prove
fragmentation on the wire. A profile incompatible with a node fails explicitly.

Each run reports the profile, HTTP status when available and elapsed time
as JSON. VLESS reports the transport variant. AWG also reports packet
counts and the authenticated handshake. The CLI omits response bodies and peer
addresses. Handshake timing starts at the device initiation event, including
any preamble delay. The largest UDP payload is measured before OS fragmentation.
The default request is to `https://ifconfig.me/ip`. Use `-url` to supply a
different HTTPS endpoint. Success requires a 2xx response and, for AWG,
an authenticated handshake.
Zero received datagrams alone cannot establish where packets were lost.

**Never point this at a config you care about keeping private from your shell history, and
never commit one.** Keep real configs outside the working tree.

## caelo-tun

The same tunnel, but on a real `utun` interface with the default route pointed at it, so
every application on the machine goes through it. This needs root.

```bash
make tun
sudo ./build/caelo-tun -config /path/to/tunnel.conf -duration 60s
```

Use `-duration` while developing. The tunnel tears itself down after that long whatever
else happens, so a mistake costs you a minute rather than your network. Without it, the
tunnel runs until Ctrl-C.

What it changes, and puts back on exit — including on Ctrl-C and SIGTERM:

- creates a `utun` interface with the tunnel's address and MTU;
- pins a host route to the endpoint via the original gateway, so the tunnel's own packets
  do not get routed into the tunnel;
- adds `0.0.0.0/1` and `128.0.0.0/1` pointing at the interface. Two halves rather than
  overwriting the default route: they are more specific, so they win while they exist and
  leave nothing to rebuild when they go;
- sets DNS on the active network service;
- **switches IPv6 off.** This configuration has no v6 address inside the tunnel, so v6
  traffic would leave outside it. A tunnel that quietly carries half your traffic in the
  clear is worse than no tunnel, because you would not think to check.

If restoring fails it says so loudly and names what did not come back, because someone
whose network is broken needs to know what to undo by hand.

This is the hands-on path, and the only one: what ships is a NetworkExtension, where the
system owns the tunnel and no part of Caelo runs as root at all. A user-facing application
has no business asking anyone to type `sudo`.

## Building and testing

```bash
go test ./...
```

## Licence

GPL-3.0-or-later. See [LICENSE](LICENSE).
