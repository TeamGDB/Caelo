// Package main builds the core as a C shared library for the desktop apps to
// load.
//
// The surface is deliberately tiny and string-shaped: every call takes and
// returns C strings, and every returned string is owned by the caller, who must
// hand it back to caelo_free. This is scaffolding for the gRPC contract, not a
// replacement for it — the core cannot push events through a function that
// returns once, so the app has to ask rather than be told.
//
// Every call blocks. Callers must not make them on a thread that renders.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"
	"unsafe"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/probe"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	_ "github.com/TeamGDB/Caelo/core/internal/protocol/all"
	"github.com/TeamGDB/Caelo/core/internal/release"
	"github.com/TeamGDB/Caelo/core/internal/tunnel"
	"github.com/TeamGDB/Caelo/core/internal/version"
)

func main() {}

// session is process-wide because the tunnel is. One application, one tunnel;
// handing the app an opaque handle would imply it could have two, which it
// cannot.
var session = tunnel.New()

// caelo_version returns a JSON object describing this build.
//
//export caelo_version
func caelo_version() *C.char {
	versions := map[string]string{
		"core":      version.Version,
		"amneziawg": version.AmneziaWG(),
	}
	// What implements each other protocol, under its own name: "vless" →
	// "Xray-core 26.11.9". Read from the linked code, so it cannot drift.
	for name, implementation := range protocol.Versions() {
		versions[name] = implementation
	}
	return marshal(versions)
}

// caelo_capabilities reports what this build of the core can connect to: the
// protocols it runs and, for each kind of connection, the name a subscription
// is told it by.
//
// The core is the only place that can answer honestly — it is what has to
// run them — and the app passes the answer on to subscription servers rather
// than keeping a list of its own that a build could outgrow or fall short of.
//
//export caelo_capabilities
func caelo_capabilities() *C.char {
	return marshal(map[string]any{
		"ok":        true,
		"protocols": protocol.Names(),
		"variants":  protocol.Capabilities(),
		"versions":  protocol.Versions(),
	})
}

// caelo_connect brings up the tunnel described by a configuration and leaves it
// up.
//
// The configuration is an AmneziaWG `.conf`, one endpoint object from a
// subscription's sing-box document, or a node of another protocol the core
// carries — a vless:// link. Which one it is stops mattering here: the core
// tells them apart, and the app never has to know the difference or parse
// any of them.
//
// Returning successfully means the device is configured and running. It does
// not mean the peer answered: WireGuard has no connect step, and only traffic
// proves the far end is there. Follow with caelo_check.
//
//export caelo_connect
func caelo_connect(configText *C.char) *C.char {
	info, err := session.Connect(C.GoString(configText))
	if err != nil {
		return failure(err)
	}
	return success(info)
}

// caelo_check fetches url through the live tunnel and reports what came back.
//
//export caelo_check
func caelo_check(url *C.char, timeoutMs C.int) *C.char {
	result, err := session.Check(C.GoString(url), time.Duration(timeoutMs)*time.Millisecond)
	if err != nil {
		return failure(err)
	}
	return success(result)
}

//export caelo_check_stable
func caelo_check_stable(timeoutMs C.int) *C.char {
	result, err := session.CheckStable(time.Duration(timeoutMs) * time.Millisecond)
	if err != nil {
		return failure(err)
	}
	return success(result)
}

// caelo_probe answers whether one configuration carries traffic, without
// touching the machine's networking or the tunnel that may already be up.
//
// It runs on a userspace network stack inside this process: no interface, no
// routes, nothing outside the caller rerouted. That is what makes it usable for
// working down a list of candidates. The alternative — connecting for real and
// checking — means raising and dropping a system tunnel per candidate, which on
// iOS and Android restarts the extension and drops every connection on the
// device each time round.
//
// It is also a stronger answer than a ping. A server can answer ICMP and still
// refuse the handshake, and an obfuscated endpoint is meant to ignore anything
// that is not the right first packet. Only a reply that came back through the
// tunnel proves the node works.
//
//export caelo_probe
func caelo_probe(configText *C.char, url *C.char, timeoutMs C.int) *C.char {
	result, err := probe.Run(C.GoString(configText), probe.Options{
		URL:     C.GoString(url),
		Timeout: time.Duration(timeoutMs) * time.Millisecond,
		// Whatever the application already asked for. Passing false here would
		// have a probe silence a tunnel whose logging someone turned on to
		// watch, which is the moment they are most likely to run one.
		Verbose: diag.Verbose(),
	})
	if err != nil {
		return failure(err)
	}
	return success(result)
}

// caelo_measure_latency proves a configuration and reports latency_ms: the
// round trip through the server and out of its exit to the nearest CDN, the
// same figure the live ping shows once connected (#154, #156). The proving
// request remains available as elapsed_ms.
//
//export caelo_measure_latency
func caelo_measure_latency(configText *C.char, url *C.char, timeoutMs C.int) *C.char {
	result, err := probe.Run(C.GoString(configText), probe.Options{
		URL:            C.GoString(url),
		Timeout:        time.Duration(timeoutMs) * time.Millisecond,
		Verbose:        diag.Verbose(),
		MeasureLatency: true,
	})
	if err != nil {
		return failure(err)
	}
	return success(result)
}

// caelo_disconnect tears the tunnel down.
//
//export caelo_disconnect
func caelo_disconnect() *C.char {
	session.Disconnect()
	return marshal(map[string]any{"ok": true})
}

// caelo_status reports whether a tunnel is up without disturbing it.
//
//export caelo_status
func caelo_status() *C.char {
	up, endpoint := session.Up()
	return marshal(map[string]any{"ok": true, "up": up, "endpoint": endpoint})
}

// caelo_describe reports the parameters a host needs to create a tun device for
// a configuration. Registered protocols check the exit without creating a system tunnel.
//
// Android's VpnService.Builder wants the address, MTU, DNS servers and routes
// before it will hand back a descriptor. They come from here rather than from a
// parser on the platform side: a second implementation of this format would
// eventually disagree with the one that actually dials.
//
//export caelo_describe
func caelo_describe(configText *C.char) *C.char {
	text := C.GoString(configText)
	if node, err := protocol.Parse(text); !errors.Is(err, protocol.ErrNotClaimed) {
		if err != nil {
			return failure(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		prepared, address, err := prepareRegistered(ctx, text, node)
		cancel()
		if err != nil {
			return failure(err)
		}
		description := prepared.Describe()
		payload := map[string]any{"ok": true, "endpoint_address": address}
		encoded, _ := json.Marshal(description)
		_ = json.Unmarshal(encoded, &payload)
		return marshal(payload)
	}

	cfg, err := awg.Parse(text)
	if err != nil {
		return failure(err)
	}

	addresses := make([]string, 0, len(cfg.Addresses))
	for _, address := range cfg.Addresses {
		addresses = append(addresses, address.String())
	}

	dns := make([]string, 0, len(cfg.DNS))
	for _, server := range cfg.DNS {
		dns = append(dns, server.String())
	}
	if len(dns) == 0 {
		// Resolution has to happen inside the tunnel, so a device with no DNS
		// configured still needs one that is reachable through it.
		dns = []string{"1.1.1.1"}
	}

	return marshal(map[string]any{
		"ok":           true,
		"addresses":    addresses,
		"mtu":          cfg.MTU,
		"dns":          dns,
		"allowed_ips":  cfg.Peer.AllowedIPs,
		"endpoint":     cfg.Peer.Endpoint,
		"obfuscated":   len(cfg.Obfuscation) > 0,
		"mask_profile": cfg.MaskProfile,
	})
}

// caelo_validate reads a node and says whether this build can run it, and as
// what — without resolving or dialling anything.
//
// For the app's subscription refresh: a node this build cannot honour is
// left out of the list with the reason, rather than offered and then failing
// when someone picks it. The reason is the core's, because the core is what
// decides; the app has no parser of its own to disagree with it.
//
//export caelo_validate
func caelo_validate(configText *C.char) *C.char {
	text := C.GoString(configText)
	if node, err := protocol.Parse(text); !errors.Is(err, protocol.ErrNotClaimed) {
		if err != nil {
			return failure(err)
		}
		d := node.Describe()
		return marshal(map[string]any{
			"ok": true, "protocol": d.Protocol, "variant": d.Variant,
			"label": d.Label, "name": d.Name, "endpoint": d.Endpoint,
			"mask_profile": d.MaskProfile,
		})
	}
	cfg, err := awg.Parse(text)
	if err != nil {
		return failure(err)
	}
	label := "AmneziaWG"
	if len(cfg.Obfuscation) == 0 {
		label = "WireGuard"
	}
	return marshal(map[string]any{
		"ok": true, "protocol": protocol.AmneziaWG, "label": label, "endpoint": cfg.Peer.Endpoint,
		"mask_profile": cfg.MaskProfile,
	})
}

// caelo_log returns the core's recent history, oldest line first.
//
// Kept in memory rather than written anywhere: the core is a library inside
// somebody else's process and has no business choosing where that process
// writes. The application owns persistence, and does so only when its user has
// asked for it.
//
// Key material never reaches these lines. Redaction happens where the line is
// recorded rather than where it is written, because call sites are added by
// people and the one that forgets is the one that matters.
//
//export caelo_log
func caelo_log() *C.char {
	return marshal(map[string]any{
		"ok":      true,
		"verbose": diag.Verbose(),
		"lines":   diag.Lines(),
	})
}

// caelo_set_verbose turns detailed logging on or off, taking effect at once —
// including for a tunnel that is already up, which is the case that matters:
// nobody reconnects to reproduce a problem they have right now.
//
//export caelo_set_verbose
func caelo_set_verbose(on C.int) *C.char {
	diag.SetVerbose(on != 0)
	return marshal(map[string]any{"ok": true, "verbose": diag.Verbose()})
}

// caelo_clear_log forgets everything recorded so far.
//
//export caelo_clear_log
func caelo_clear_log() *C.char {
	diag.Clear()
	return marshal(map[string]any{"ok": true})
}

// caelo_verify_release reports whether a downloaded file was signed by one of
// the keys this build trusts.
//
// Separate from whatever the operating system thinks. Gatekeeper and
// Authenticode answer "may this run here"; this answers "did we produce it", and
// on Windows, where there is no Authenticode signature at all, it is the only
// thing between somebody and a substituted installer.
//
// keysJSON is an array of base64 public keys rather than one key, and that is
// the whole design: a single key cannot be replaced, because adding a second
// would need an update signed with the key you no longer have.
//
//export caelo_verify_release
func caelo_verify_release(path *C.char, signature *C.char, keysJSON *C.char) *C.char {
	var encoded []string
	if err := json.Unmarshal([]byte(C.GoString(keysJSON)), &encoded); err != nil {
		return failure(fmt.Errorf("reading the trusted keys: %w", err))
	}

	keys, err := release.ParseTrusted(encoded)
	if err != nil {
		return failure(err)
	}

	if err := release.VerifyFile(C.GoString(path), C.GoString(signature), keys); err != nil {
		return failure(err)
	}
	return marshal(map[string]any{"ok": true})
}

// caelo_free releases a string returned by any function in this library.
//
//export caelo_free
func caelo_free(s *C.char) {
	if s != nil {
		C.free(unsafe.Pointer(s))
	}
}

// success renders v as a JSON object with ok set.
//
// Failures are reported inside the payload rather than through a status code:
// the caller is a user interface that has to show something either way, and a
// tunnel that did not come up is an ordinary outcome for this product.
func success(v any) *C.char {
	payload := map[string]any{}
	encoded, err := json.Marshal(v)
	if err != nil {
		return failure(err)
	}
	if err := json.Unmarshal(encoded, &payload); err != nil {
		return failure(err)
	}
	payload["ok"] = true
	return marshal(payload)
}

func failure(err error) *C.char {
	return marshal(map[string]any{"ok": false, "error": err.Error()})
}

func marshal(v any) *C.char {
	encoded, err := json.Marshal(v)
	if err != nil {
		// Losing the real error here is acceptable; failing to return a
		// parseable object is not, because the caller has no other channel.
		return C.CString(`{"ok":false,"error":"failed to encode result"}`)
	}
	return C.CString(string(encoded))
}
