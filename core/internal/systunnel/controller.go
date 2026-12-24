//go:build darwin || linux || windows

// Package systunnel owns a tunnel that carries the whole machine's traffic.
//
// Unlike the in-process tunnel in package tunnel, this creates a real interface
// and takes over routing, so every application goes through it. That needs
// root, which is why the callers are caelo-tun, run under sudo by hand, and the
// privileged service the desktop app talks to.
package systunnel

import (
	"errors"
	"fmt"
	"net"
	"strings"
	"sync"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/handshake"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	_ "github.com/TeamGDB/Caelo/core/internal/protocol/all"
	"github.com/TeamGDB/Caelo/core/internal/rtt"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/system"
)

// Status describes what the controller is currently doing.
type Status struct {
	Up         bool   `json:"up"`
	Split      bool   `json:"split,omitempty"`
	Interface  string `json:"interface,omitempty"`
	Endpoint   string `json:"endpoint,omitempty"`
	Protocol   string `json:"protocol,omitempty"`
	Obfuscated bool   `json:"obfuscated,omitempty"`
	SinceUnix  int64  `json:"since_unix,omitempty"`

	// HandshakeUnix is when the peer last answered (#118).
	HandshakeUnix int64 `json:"handshake_unix,omitempty"`

	// LatencyMs is the round trip to the server, measured from the traffic
	// the tunnel carries (#156). Absent until a connection has been seen.
	LatencyMs int64 `json:"latency_ms,omitempty"`
}

// HandshakeTimeout is how long a new tunnel has to hear from its server
// before Start gives up on it (#117).
const HandshakeTimeout = 10 * time.Second

// Controller brings the machine's traffic in and out of a tunnel. It is safe
// for concurrent use: the caller is a socket server handling one request while
// another is still in flight.
type Controller struct {
	mu          sync.Mutex
	keepDNS     bool
	gatewayBind func() conn.Bind

	device  *device.Device
	state   *system.State
	network system.Config
	status  Status
	meter   *rtt.Meter

	// tunnel is a node of a registered protocol, up instead of device.
	tunnel protocol.Tunnel
}

// New returns a Controller with nothing up.
func New(verbose bool) *Controller {
	diag.SetVerbose(verbose)
	return &Controller{}
}

// NewGateway оставляет DNS хоста под управлением прошивки. Сетевое
// пространство изолирует маршруты, но не файл /etc/resolv.conf.
func NewGateway() *Controller {
	c := New(false)
	c.keepDNS = true
	return c
}

// NewGatewayWithBind сохраняет штатный сокет для профилей с дополнительной
// обработкой пакетов, которым нужен доступ к дескриптору и настройкам TTL.
func NewGatewayWithBind(makeBind func() conn.Bind) *Controller {
	c := NewGateway()
	c.gatewayBind = makeBind
	return c
}

// Start brings the tunnel up and points the machine at it.
//
// Any tunnel already up is torn down first. Two tunnels would mean two sets of
// routes fighting over the same default, and whichever lost would leave its
// routes behind.
func (c *Controller) Start(configText string) (*Status, error) {
	return c.StartWithPolicy(configText, nil)
}

func (c *Controller) StartWithPolicy(configText string, policy *split.Policy) (*Status, error) {
	c.mu.Lock()
	defer c.mu.Unlock()

	if c.device != nil || c.tunnel != nil {
		c.stopLocked()
	}

	if node, err := protocol.Parse(configText); !errors.Is(err, protocol.ErrNotClaimed) {
		if err != nil {
			return nil, fmt.Errorf("reading configuration: %w", err)
		}
		return c.startRegistered(node, policy)
	}

	cfg, err := awg.Parse(configText)
	if err != nil {
		return nil, fmt.Errorf("reading configuration: %w", err)
	}

	endpointHost, err := EndpointAddress(cfg.Peer.Endpoint)
	if err != nil {
		return nil, err
	}

	// Snapshot before anything is touched, so there is always something to
	// restore from even if the first change fails.
	state, err := system.Snapshot()
	if err != nil {
		return nil, err
	}

	tunDevice, err := tun.CreateTUN(deviceName, cfg.MTU)
	if err != nil {
		return nil, fmt.Errorf("creating the tunnel interface: %w", err)
	}
	// Asked rather than assumed: on macOS the name above is a prefix and the
	// kernel picks the number.
	name, err := tunDevice.Name()
	if err != nil {
		tunDevice.Close()
		return nil, fmt.Errorf("naming the tunnel interface: %w", err)
	}

	// Only the device sees the wrapper. tunDevice itself stays the platform's
	// own type: deviceHandle reads the Windows LUID from it by type, and a
	// wrapper there would hand routing an adapter handle of zero.
	meter := rtt.New()
	makeBind := conn.NewDefaultBind
	if c.gatewayBind != nil && cfg.MaskProfile == "" && net.ParseIP(endpointHost).To4() != nil {
		makeBind = c.gatewayBind
	}
	dev := device.NewDevice(rtt.Wrap(tunDevice, meter), cfg.WrapBind(makeBind()), diag.DeviceLogger())

	fail := func(err error) (*Status, error) {
		dev.Close()
		return nil, err
	}

	if err := dev.IpcSet(cfg.IPC()); err != nil {
		return fail(fmt.Errorf("configuring the device: %w", err))
	}
	if err := dev.Up(); err != nil {
		return fail(fmt.Errorf("bringing the device up: %w", err))
	}

	dns := []string{"1.1.1.1"}
	if len(cfg.DNS) > 0 {
		dns = dns[:0]
		for _, addr := range cfg.DNS {
			dns = append(dns, addr.String())
		}
	}

	network := system.Config{
		KeepDNS:      c.keepDNS,
		Interface:    name,
		Handle:       deviceHandle(tunDevice),
		Address:      cfg.Addresses[0].String(),
		MTU:          cfg.MTU,
		EndpointHost: endpointHost,
		DNS:          dns,
	}

	if err := network.SetSplit(policy, cfg.Peer.AllowedIPs); err != nil {
		return fail(err)
	}
	if err := system.Apply(state, network); err != nil {
		// Apply changes things before it fails. Unwinding here rather than
		// leaving it to the caller means a failed Start cannot leave the
		// machine half-rerouted.
		_ = system.Restore(state, network)
		return fail(err)
	}

	// A configured device says nothing about the far end. Reporting the
	// tunnel up before the server has answered is how "connected" came to be
	// shown over a server that no longer existed (#117). After the routes,
	// because the handshake has to leave by the pinned endpoint route.
	read := func() (string, error) {
		var out strings.Builder
		err := dev.IpcGetOperation(&out)
		return out.String(), err
	}
	if !handshake.Wait(read, HandshakeTimeout) {
		_ = system.Restore(state, network)
		return fail(errors.New("the server did not answer the handshake"))
	}

	protocol := "AmneziaWG"
	if len(cfg.Obfuscation) == 0 {
		protocol = "WireGuard"
	}

	c.device = dev
	c.meter = meter
	c.state = state
	c.network = network
	c.status = Status{
		Split:      policy != nil,
		Up:         true,
		Interface:  name,
		Endpoint:   cfg.Peer.Endpoint,
		Protocol:   protocol,
		Obfuscated: len(cfg.Obfuscation) > 0,
		SinceUnix:  time.Now().Unix(),
	}

	status := c.status
	return &status, nil
}

// Stop tears the tunnel down and restores the machine's routing.
//
// Calling it with nothing up is not an error: the caller asked for a state, and
// that state is what they get.
func (c *Controller) Stop() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.stopLocked()
}

func (c *Controller) stopLocked() error {
	if c.tunnel != nil {
		// Routing first, for the same reason as below.
		err := system.Restore(c.state, c.network)
		c.tunnel.Close()
		c.tunnel = nil
		c.state = nil
		c.status = Status{}
		return err
	}
	if c.device == nil {
		return nil
	}

	// Routing comes back first. If closing the device panicked or hung, the
	// machine would otherwise be left pointing at an interface that is gone,
	// which is indistinguishable from having no network at all.
	err := system.Restore(c.state, c.network)

	c.device.Close()
	c.device = nil
	c.meter = nil
	c.state = nil
	c.status = Status{}

	return err
}

// Status reports what is up without disturbing it.
func (c *Controller) Status() Status {
	c.mu.Lock()
	defer c.mu.Unlock()
	status := c.status
	if !status.Up {
		return status
	}
	if c.tunnel != nil {
		if at := c.tunnel.LastAlive(); !at.IsZero() {
			status.HandshakeUnix = at.Unix()
		}
		return status
	}
	if c.device != nil {
		var out strings.Builder
		if err := c.device.IpcGetOperation(&out); err == nil {
			if at := handshake.Parse(out.String()); !at.IsZero() {
				status.HandshakeUnix = at.Unix()
			}
		}
	}
	status.LatencyMs = c.meter.Milliseconds()
	return status
}

// EndpointAddress resolves the host part of an endpoint to an address that can
// be pinned to the physical route.
func EndpointAddress(endpoint string) (string, error) {
	if endpoint == "" {
		return "", fmt.Errorf("the configuration has no Endpoint")
	}

	host, _, err := net.SplitHostPort(endpoint)
	if err != nil {
		return "", fmt.Errorf("endpoint %q is not host:port: %w", endpoint, err)
	}
	if ip := net.ParseIP(host); ip != nil {
		return host, nil
	}

	// Resolved now, while the ordinary resolver still works. Once the tunnel is
	// up, resolution goes through it, and looking the endpoint up then would
	// need the tunnel that needs the endpoint.
	addrs, err := net.LookupHost(host)
	if err != nil {
		return "", fmt.Errorf("resolving endpoint %q: %w", host, err)
	}
	for _, addr := range addrs {
		if ip := net.ParseIP(addr); ip != nil && ip.To4() != nil {
			return addr, nil
		}
	}
	return "", fmt.Errorf("endpoint %q has no IPv4 address", host)
}
