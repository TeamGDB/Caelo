// Package system takes over the machine's routing so that every application's
// traffic goes through the tunnel, and puts it back afterwards.
//
// Everything here is reversible and every change is recorded before it is made.
// A tool that reroutes a machine and then fails to restore it has done more
// damage than the censorship it was meant to get around.
//
// Each platform has its own file, because there is no useful abstraction over
// "how this operating system is told where packets go" — only three ways of
// saying it. What they share is the shape: Snapshot before touching anything,
// Apply, and Restore from the snapshot. State is per platform; what has to be
// remembered on macOS is not what has to be remembered on Linux.
package system

import (
	"net/netip"
	"runtime"

	"github.com/TeamGDB/Caelo/core/internal/split"
)

// Config describes the tunnel the routes should point at.
//
// Declared once rather than per platform: three copies of the same five fields
// would drift, and the drift would show up as a platform quietly ignoring
// something the others act on.
type Config struct {
	// На Linux шлюз не должен менять общий DNS хоста.
	KeepDNS bool

	// Interface is the tunnel device: utun4 on macOS, caelo0 on Linux, Caelo
	// on Windows.
	Interface string

	// Handle identifies the device to the platform's own API where a name will
	// not do. On Windows it is the adapter's LUID, which is what every call
	// that configures an adapter takes; elsewhere it is zero and unused.
	Handle uint64

	// Address is the tunnel's own address, without a prefix length.
	Address string

	// MTU for the tunnel interface.
	MTU int

	// EndpointHost is the server's address. Its traffic must keep using the
	// physical route, or the tunnel would carry its own packets.
	EndpointHost string

	// DNS is what to resolve with while the tunnel is up. These must be
	// reachable through it.
	DNS []string

	// Empty for the normal full tunnel. Every split route belongs to the
	// temporary interface, leaving no physical exceptions to clean up.
	routes []netip.Prefix
}

// SetSplit prepares the routes before making any system changes. Desktop
// tunnels currently carry IPv4 only. The endpoint already has a pinned /32.
func (cfg *Config) SetSplit(policy *split.Policy, allowed []string) error {
	if policy == nil {
		return nil
	}
	// The macOS app uses NetworkExtension instead of the service.
	if runtime.GOOS == "darwin" {
		return split.ErrRoutes
	}
	plan, err := policy.Routes(split.Network{Allowed: allowed, Addresses: []string{cfg.Address}, DNS: cfg.DNS})
	if err != nil {
		return err
	}
	endpoint, err := netip.ParseAddr(cfg.EndpointHost)
	if err != nil {
		return split.ErrRoutes
	}
	pinned := netip.PrefixFrom(endpoint.Unmap(), 32)
	for _, p := range plan.Included {
		if !p.Addr().Is4() || p.Bits() == 0 {
			return split.ErrRoutes
		}
		if p != pinned {
			cfg.routes = append(cfg.routes, p)
		}
	}
	if len(cfg.routes) == 0 {
		return split.ErrRoutes
	}
	return nil
}
