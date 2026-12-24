# Attribution

What came from where, so credit is given and licence obligations stay traceable. The app
repository keeps [its own copy](https://github.com/TeamGDB/Caelo/blob/main/ATTRIBUTION.md)
covering the interface side.

## Dependencies

Consumed as published. Nothing below is copied into this tree.

| Project | Licence | Version | Notes |
| --- | --- | --- | --- |
| [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go) | MIT | v3.1.20260814 | The AmneziaWG implementation, including the obfuscation layer and the gVisor netstack device. |
| [wireguard-go](https://git.zx2c4.com/wireguard-go/) | MIT | via `amneziawg-go` | Upstream of the above; its copyright notices travel with that dependency. |
| [Xray-core](https://github.com/XTLS/Xray-core) | MPL-2.0 | v26.12.22 | VLESS: REALITY, TLS, Vision, XHTTP, uTLS fingerprints, and the TUN input the tunnels run on. Imported as published, never copied; its own dependencies (among them [uTLS](https://github.com/refraction-networking/utls), BSD-3-Clause) travel with it. `scripts/update-xray.sh <tag>` moves it to another release. |
| [gVisor](https://github.com/google/gvisor) | Apache-2.0 | [ffb2f097392e](https://github.com/google/gvisor/commit/ffb2f097392e) | Userspace network stack shared by AmneziaWG and Xray-core. Includes the ARM64 race detector fix. |
| [wireguard-windows](https://git.zx2c4.com/wireguard-windows/) | MIT | v1.0.1 | Only `tunnel/winipcfg`: addresses, routes, MTU and DNS on a Windows adapter through the IP Helper API. Used so that none of that is done by parsing the output of `netsh`, which prints in the machine's own language. |
| [go-winio](https://github.com/Microsoft/go-winio) | MIT | v0.6.2 | Named pipes on Windows, with a security descriptor. The pipe is what decides who may drive the tunnel there. |
| [GopherLua](https://github.com/yuin/gopher-lua) | MIT | v1.1.2 | Embedded Lua interpreter for shared datagram and stream profiles. |
| [gozxing](https://github.com/makiuchi-d/gozxing) | MIT | v0.1.1 | Локальное чтение QR-кодов в SteamOS и OpenWrt. |

## zapret2

The [Lua functions and samples](internal/zapret2/zapret2/) include material from
[bol-van/zapret2 v1.0.9](https://github.com/bol-van/zapret2/tree/7ed891086e276c9b749825d4d4b4d4e23180a593),
commit `7ed891086e276c9b749825d4d4b4d4e23180a593`,
© 2016–2026 bol-van, [MIT](internal/zapret2/zapret2/LICENSE.txt).

- `fake.lua` and `udp.lua` contain the `fake`, `drop`, `send`,
  `send_timer_delayed`, `pktmod`, `udplen` and `dht_dn` functions from
  `lua/zapret-antidpi.lua` and selected helpers from `lua/zapret-lib.lua`.
  Caelo supplies the entry points and socket adapters in `host.lua`.
  The application and diagnostic command share a [profile catalogue](internal/zapret2/profiles.json).
- `stream.lua` contains `multisplit` and `tcpseg` from `lua/zapret-antidpi.lua`
  and helpers from `lua/zapret-lib.lua`. Caelo supplies validated byte ranges
  and a length model to the bundled routines. Xray-core supplies native
  fragment and TLS record support for the other stream profiles.
- `dtls_clienthello_w3_org.bin`, `quic2_example_com.bin`, `dht_find_node.bin`
  and `ntp4.bin` are unmodified copies from `files/fake/`. The core
  randomises fields in copies of the DTLS and NTP samples in memory.

## Wintun

The Windows tunnel adapter. Not a Go dependency and not in this tree: `wintun.dll` is
fetched at packaging time from [wintun.net](https://www.wintun.net/) against a pinned
version and SHA-256, and shipped beside `caelo-service.exe`.

| What | Licence |
| --- | --- |
| [Wintun](https://git.zx2c4.com/wintun/) source | GPL-2.0 |
| The prebuilt `wintun.dll` from wintun.net/builds | WireGuard LLC's own [Prebuilt Binaries License](https://git.zx2c4.com/wintun/tree/prebuilt-binaries-license.txt) |

The prebuilt licence is not a free-software one. It permits redistribution only
"insofar as the Software is distributed alongside other software that uses the Software
only via the Permitted API", and forbids reverse engineering, removing its notices, and
using WireGuard's or Wintun's names to imply endorsement. Caelo uses only the documented
API, through `golang.zx2c4.com/wintun`, and ships the DLL unmodified.

It is aggregated with Caelo rather than combined into it: a separate program, loaded at
run time, distributed alongside. Nothing in this repository is a derivative of it, and no
part of Caelo's own GPL-3.0-or-later licensing extends to it or is restricted by it.

## Forks

None, by design.

## Copied material

See [zapret2](#zapret2) for the source paths, revision and licence of the
bundled Lua functions and sample data.
