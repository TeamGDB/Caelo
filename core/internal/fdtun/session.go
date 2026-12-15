// Only the platforms that hand an application a descriptor for a device the
// system opened. Windows has no such arrangement, and without this the
// package half-compiles there: the file that declares adopt is excluded by
// its own constraint and this one is not.
//go:build android || linux || darwin

// Package fdtun runs a tunnel on a device the host platform created.
//
// On Android an application cannot open a tun device itself: the system does
// it, through VpnService, and hands back a file descriptor. Routing, addresses,
// MTU and DNS are configured on that side too. So unlike the macOS path, this
// package does not touch the machine's networking at all — it is handed a
// device that is already wired up and runs AmneziaWG over it.
package fdtun

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/handshake"
	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/probe"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	_ "github.com/TeamGDB/Caelo/core/internal/protocol/all"
	"github.com/TeamGDB/Caelo/core/internal/rtt"
)

// Status describes a live tunnel.
type Status struct {
	Diagnostics *protocol.TunnelDiagnostics `json:"diagnostics,omitempty"`
	Variant     string                      `json:"variant,omitempty"`
	MaskProfile string                      `json:"mask_profile,omitempty"`
	FullIPv4    bool                        `json:"full_ipv4"`
	Up          bool                        `json:"up"`
	Endpoint    string                      `json:"endpoint,omitempty"`
	Protocol    string                      `json:"protocol,omitempty"`
	Obfuscated  bool                        `json:"obfuscated,omitempty"`
	SinceUnix   int64                       `json:"since_unix,omitempty"`

	// HandshakeUnix is when the peer last answered. A live session
	// re-handshakes at least every two minutes, so an old one means the
	// server has gone quiet (#118).
	HandshakeUnix int64 `json:"handshake_unix,omitempty"`

	// LatencyMs is the round trip to the server, measured from the traffic
	// the tunnel carries (#156). Absent until a connection has been seen.
	LatencyMs int64 `json:"latency_ms,omitempty"`
}

// Session is one tunnel on a host-provided device.
type Session struct {
	mu sync.Mutex

	device *device.Device
	bind   conn.Bind
	status Status
	meter  *rtt.Meter

	// tunnel is a node of a registered protocol, up instead of device.
	tunnel                protocol.Tunnel
	preparationGeneration uint64
	preparationCancel     context.CancelFunc
	prepared              protocol.Config
	preparedHash          [32]byte
	preparedAt            time.Time
}

// New returns a Session with nothing up.
func New() *Session { return &Session{} }

// Start runs AmneziaWG over the tun device behind fd.
//
// The descriptor is taken over: it is closed when the tunnel stops, and the
// caller must not close it itself. Handing the same descriptor in twice would
// leave two devices reading one queue, each seeing half the packets.
func (s *Session) Start(fd int, configText string) (*Status, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	prepared := s.takePreparedLocked(configText)
	if s.device != nil || s.tunnel != nil {
		s.stopLocked()
	}

	if node, err := protocol.Parse(configText); !errors.Is(err, protocol.ErrNotClaimed) {
		if err != nil {
			return nil, fmt.Errorf("reading configuration: %w", err)
		}
		if prepared != nil {
			node = prepared
		}
		return s.startRegistered(fd, node)
	}

	cfg, err := awg.Parse(configText)
	if err != nil {
		return nil, fmt.Errorf("reading configuration: %w", err)
	}

	// How a descriptor is adopted differs by platform; what happens to it
	// afterwards does not. See adopt_*.go.
	//
	// MTU is not passed: it is not ours to set. Whoever created the device
	// applied it, and on both platforms that is the system.
	tunDevice, err := adopt(fd, cfg.MTU)
	if err != nil {
		return nil, fmt.Errorf("adopting the tun descriptor: %w", err)
	}
	// Не выставляем, но сообщаем. См. mtu.go: с 3.1 от этого числа зависит
	// размер довеска к каждому пакету, и при нуле довесок не ограничен ничем.
	tunDevice = withMTU(tunDevice, cfg.MTU)

	bind := conn.NewDefaultBind()
	meter := rtt.New()
	// Keep the underlying bind in s.bind for Android socket protection.
	dev := device.NewDevice(rtt.Wrap(tunDevice, meter), cfg.WrapBind(bind), diag.DeviceLogger())

	if err := dev.IpcSet(cfg.IPC()); err != nil {
		dev.Close()
		return nil, fmt.Errorf("configuring the device: %w", err)
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, fmt.Errorf("bringing the device up: %w", err)
	}

	// Mobile networks change the source address under a live connection often
	// enough that WireGuard's roaming behaviour, which trusts the address a
	// packet arrived from, works against us here. The reference Android client
	// disables it for the same reason.
	dev.DisableSomeRoamingForBrokenMobileSemantics()

	protocol := "AmneziaWG"
	if len(cfg.Obfuscation) == 0 {
		protocol = "WireGuard"
	}

	s.device = dev
	s.bind = bind
	s.meter = meter
	s.status = Status{
		Up:          true,
		MaskProfile: cfg.MaskProfile,
		FullIPv4:    slices.Contains(cfg.Peer.AllowedIPs, "0.0.0.0/0"),
		Endpoint:    cfg.Peer.Endpoint,
		Protocol:    protocol,
		Obfuscated:  len(cfg.Obfuscation) > 0,
		SinceUnix:   time.Now().Unix(),
	}

	status := s.status
	return &status, nil
}

// startRegistered runs a node of a registered protocol on the device.
func (s *Session) startRegistered(fd int, node protocol.Config) (*Status, error) {
	description := node.Describe()
	tunnel, err := node.Attach(fd, description.MTU)
	if err != nil {
		return nil, err
	}
	s.tunnel = tunnel
	s.status = Status{
		Up:          true,
		MaskProfile: description.MaskProfile,
		FullIPv4:    slices.Contains(description.AllowedIPs, "0.0.0.0/0"),
		Endpoint:    description.Endpoint,
		Protocol:    description.Label,
		Variant:     description.Variant,
		SinceUnix:   time.Now().Unix(),
	}
	status := s.status
	return &status, nil
}

// SocketFds returns the descriptors of the sockets carrying tunnel traffic, so
// the host can exclude them from its own routing.
//
// On Android that means VpnService.protect. It never reports failure: a
// descriptor that cannot be found comes back as -1 and the caller skips it.
// The reference Android client does the same, and for good reason — a device
// with no IPv6 has no v6 socket, and treating that as a broken tunnel would
// refuse to connect on a working network.
//
// The tunnel survives without it in the usual case anyway, because the app
// excludes itself from its own routes. Protecting the sockets is the belt to
// that pair of braces.
//
// The sockets only exist once the device is up, so this cannot happen before
// Start. The handshake is retried, so protecting immediately afterwards is in
// time: the first attempt may be lost, and the second will not be.
// WaitForHandshake ждёт, пока с пиром состоится рукопожатие.
//
// Существует, потому что «интерфейс поднят» и «связь есть» — разные вещи, а
// снаружи их не различить. iOS считает туннель подключённым, как только
// startTunnel вернулся, и человек видит «подключено» до того, как хоть один
// пакет дошёл до сервера. Ждать здесь честнее: пока рукопожатия нет, говорить
// не о чем.
//
// Опрос, а не подписка: устройство не сообщает о рукопожатии наружу, а время
// последнего лежит в его же состоянии и читается через тот же IPC, которым мы
// его настраивали.
//
// Для узла зарегистрированного протокола рукопожатия нет: ждём, пока через
// сервер пройдёт настоящий запрос.
func (s *Session) WaitForHandshake(timeout time.Duration) bool {
	s.mu.Lock()
	tunnel := s.tunnel
	s.mu.Unlock()
	if tunnel != nil {
		return tunnel.WaitAlive(timeout)
	}
	return handshake.Wait(s.uapi, timeout)
}

func (s *Session) WaitForStableProxy(timeout time.Duration) bool {
	s.mu.Lock()
	tunnel, ok := s.tunnel.(protocol.VerifiableTunnel)
	s.mu.Unlock()
	return ok && tunnel.VerifyStartup(timeout, probe.VerifyLive)
}

// uapi reads the device's state, or fails when nothing is up.
func (s *Session) uapi() (string, error) {
	s.mu.Lock()
	dev := s.device
	s.mu.Unlock()
	if dev == nil {
		return "", errors.New("no tunnel is up")
	}
	var out strings.Builder
	err := dev.IpcGetOperation(&out)
	return out.String(), err
}

func (s *Session) SocketFds() (v4 int, v6 int) {
	s.mu.Lock()
	bind := s.bind
	s.mu.Unlock()

	peeker, ok := bind.(conn.PeekLookAtSocketFd)
	if !ok {
		return -1, -1
	}

	v4, err := peeker.PeekLookAtSocketFd4()
	if err != nil {
		v4 = -1
	}
	v6, err = peeker.PeekLookAtSocketFd6()
	if err != nil {
		v6 = -1
	}
	return v4, v6
}

// Stop tears the tunnel down and closes the descriptor it was given.
func (s *Session) Stop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.cancelPreparationLocked()
	s.stopLocked()
}

func (s *Session) stopLocked() {
	if s.tunnel != nil {
		s.tunnel.Close()
		s.tunnel = nil
		s.status = Status{}
	}
	if s.device == nil {
		return
	}
	s.device.Close()
	s.device = nil
	s.bind = nil
	s.meter = nil
	s.status = Status{}
}

// Status reports what is up without disturbing it.
func (s *Session) Status() Status {
	s.mu.Lock()
	status := s.status
	meter := s.meter
	tunnel := s.tunnel
	s.mu.Unlock()
	if tunnel != nil {
		status = localDiagnostics(status, tunnel)
		if !status.Up {
			return status
		}

		// No live round trip: packets end at Xray's own stack on this
		// device, so a SYN is answered here rather than by anything far
		// away, and timing it would time nothing.
		if at := tunnel.LastAlive(); !at.IsZero() {
			status.HandshakeUnix = at.Unix()
		}
		return status
	}
	if status.Up {
		status.LatencyMs = meter.Milliseconds()
		if uapi, err := s.uapi(); err == nil {
			status = withDeviceCounters(status, uapi)
		}
	}
	return status
}

// UAPI also contains keys and addresses. Only these two numeric fields and
// the handshake clock can cross the diagnostic boundary.
func withDeviceCounters(status Status, uapi string) Status {
	if at := handshake.Parse(uapi); !at.IsZero() {
		status.HandshakeUnix = at.Unix()
	}
	counters := make(map[string]uint64, 2)
	for line := range strings.SplitSeq(uapi, "\n") {
		key, value, ok := strings.Cut(line, "=")
		if !ok || (key != "rx_bytes" && key != "tx_bytes") {
			continue
		}
		if n, err := strconv.ParseUint(value, 10, 64); err == nil {
			counters[key] = n
		}
	}
	if len(counters) > 0 {
		status.Diagnostics = &protocol.TunnelDiagnostics{Counters: counters}
	}
	return status
}

// Diagnostics reads local state only. An extension health timer must not
// turn every quiet tunnel into periodic background reachability requests.
func (s *Session) Diagnostics() Status {
	s.mu.Lock()
	status, tunnel := s.status, s.tunnel
	s.mu.Unlock()
	if tunnel == nil && status.Up {
		if data, err := s.uapi(); err == nil {
			return withDeviceCounters(status, data)
		}
	}
	return localDiagnostics(status, tunnel)
}

// CheckProxyPath never starts another tunnel or dials directly. The
// instance can stop while this runs, so discard an obsolete result.
func (s *Session) CheckProxyPath(ctx context.Context) protocol.PathCheck {
	s.mu.Lock()
	tunnel := s.tunnel
	s.mu.Unlock()
	checker, ok := tunnel.(protocol.PathChecker)
	if !ok {
		return protocol.PathCheck{Stage: "proxy", Result: "unavailable"}
	}
	result := checker.CheckProxyPath(ctx)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.tunnel != tunnel {
		return protocol.PathCheck{Stage: "proxy", Result: "cancelled"}
	}
	return result
}

func localDiagnostics(status Status, tunnel protocol.Tunnel) Status {
	if inspected, ok := tunnel.(protocol.DiagnosticTunnel); ok {
		snapshot := inspected.Diagnostics()
		status.Diagnostics = &snapshot
		if snapshot.Failure != "" {
			status.Up = false
			status.HandshakeUnix = 0
		}
	}
	return status
}
