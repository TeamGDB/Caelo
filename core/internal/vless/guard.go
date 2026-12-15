package vless

import (
	"context"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/protocol"
)

type packetGuard interface {
	FD() int
	Close()
	Failed() bool
	Done() <-chan struct{}
	allowTraffic()
	checkIPv6OnDemand(func(context.Context) bool)
	Diagnostics() protocol.TunnelDiagnostics
}

type guardedTunnel struct {
	*instance
	guard        packetGuard
	deferredIPv6 bool
}

func (g *guardedTunnel) Close() { g.guard.Close(); g.instance.Close() }
func (g *guardedTunnel) LastAlive() time.Time {
	if g.guard.Failed() {
		return time.Time{}
	}
	return g.instance.LastAlive()
}
func (g *guardedTunnel) WaitAlive(timeout time.Duration) bool {
	if g.guard.Failed() {
		return false
	}
	if !g.deferredIPv6 {
		return g.instance.WaitAlive(timeout) && !g.guard.Failed()
	}
	return g.VerifyStartup(timeout, func(ctx context.Context, dial protocol.ProxyDial) bool {
		return confirmStartup(ctx, func(ctx context.Context, target string) protocol.PathCheck {
			return checkProxyHTTPS(ctx, dial, target, nil)
		})
	})
}

// Keep device traffic behind the guard until the exact live outbound is
// verified. Closing the guard cancels both the request and stability waits.
func (g *guardedTunnel) VerifyStartup(timeout time.Duration, verify protocol.StartupVerifier) bool {
	if !g.deferredIPv6 || g.guard.Failed() || !g.verifyStartup(timeout, g.guard.Done(), verify) || g.guard.Failed() {
		return false
	}
	g.guard.allowTraffic()
	g.guard.checkIPv6OnDemand(func(ctx context.Context) bool {
		return ipv6Reachable(ctx, g.Dial, ipv6Targets, nil)
	})
	return true
}

func (d dialer) VerifyStartup(timeout time.Duration, verify protocol.StartupVerifier) bool {
	return d.verifyStartup(timeout, d.stop, verify)
}

func (in *instance) verifyStartup(timeout time.Duration, done <-chan struct{}, verify protocol.StartupVerifier) bool {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	go func() {
		select {
		case <-done:
			cancel()
		case <-ctx.Done():
		}
	}()
	if !verify(ctx, in.Dial) || ctx.Err() != nil {
		return false
	}
	select {
	case <-done:
		return false
	default:
		in.alive.Store(time.Now().UnixNano())
		return true
	}
}

var _ protocol.Tunnel = (*guardedTunnel)(nil)

func (g *guardedTunnel) CheckProxyPath(ctx context.Context) protocol.PathCheck {
	if g.guard.Failed() {
		return protocol.PathCheck{Stage: "guard", Result: "stopped"}
	}
	return g.instance.CheckProxyPath(ctx)
}

func (g *guardedTunnel) Diagnostics() protocol.TunnelDiagnostics {
	d := g.instance.Diagnostics()
	guard := g.guard.Diagnostics()
	d.Failure = guard.Failure
	for k, v := range guard.Counters {
		d.Counters[k] = v
	}
	return d
}

// A broken bridge must not leave Xray reading a dead datagram peer. The host
// still owns the real device and its routes; only transport resources close.
func closeOnGuardFailure(guard packetGuard, closeTransport func()) {
	<-guard.Done()
	if guard.Failed() {
		closeTransport()
	}
}
