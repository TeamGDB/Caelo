//go:build !windows

package vless

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"net/netip"
	"os"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"golang.org/x/sys/unix"
)

func newIPv6Guard(fd, prefix int) (packetGuard, error) {
	return newPacketGuard(fd, prefix, netip.AddrPort{}, false)
}

func TestGuardCountsPeerAndTransportWithoutCollectingAddresses(t *testing.T) {
	g := fdGuard{peer: netip.MustParseAddrPort("192.0.2.1:443")}
	packet := make([]byte, 40)
	packet[0] = 0x45
	packet[9] = 6
	packet[33] = 2
	copy(packet[16:20], []byte{192, 0, 2, 1})
	binary.BigEndian.PutUint16(packet[22:24], 443)
	g.countIPv4(packet)
	packet[9] = 17
	packet[19] = 3
	g.countIPv4(packet)
	for i := range 24 {
		g.countIPv4(packet[:i])
	}
	s := g.Diagnostics().Counters
	if s["guard_peer_packets"] != 1 || s["guard_tcp_starts"] != 1 || s["guard_udp_packets"] != 1 {
		t.Fatal(s)
	}
}

func socketFiles(t *testing.T) (*os.File, *os.File) {
	t.Helper()
	pair, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	for _, fd := range pair {
		if err := unix.SetNonblock(fd, true); err != nil {
			t.Fatal(err)
		}
	}
	a, b := os.NewFile(uintptr(pair[0]), "test-host"), os.NewFile(uintptr(pair[1]), "test-tun")
	t.Cleanup(func() { a.Close(); b.Close() })
	return a, b
}

func readPacketTest(t *testing.T, f *os.File) []byte {
	t.Helper()
	if err := f.SetReadDeadline(time.Now().Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	b := make([]byte, 65580)
	n, err := f.Read(b)
	if err != nil {
		t.Fatal(err)
	}
	return b[:n]
}

func TestStartupHoldsDeviceTrafficUntilVerified(t *testing.T) {
	host, tun := socketFiles(t)
	g, err := newPacketGuard(int(tun.Fd()), 4, netip.AddrPort{}, true)
	if err != nil {
		t.Fatal(err)
	}
	defer g.Close()
	frame := []byte{0, 0, 0, 2, 0x45, 1, 2, 3}
	if err := writePacket(host, frame); err != nil {
		t.Fatal(err)
	}
	live := &guardedTunnel{instance: &instance{}, guard: g, deferredIPv6: true}
	if live.VerifyStartup(time.Second, func(context.Context, protocol.ProxyDial) bool { return false }) {
		t.Fatal("failed proof opened the tunnel")
	}
	time.Sleep(20 * time.Millisecond)
	if g.Diagnostics().Counters["guard_host_read_packets"] != 0 {
		t.Fatal("user traffic competed with the check")
	}
	if !live.VerifyStartup(time.Second, func(context.Context, protocol.ProxyDial) bool { return true }) {
		t.Fatal("successful proof failed")
	}
	fd, err := unix.Dup(g.FD())
	if err != nil {
		t.Fatal(err)
	}
	engine := os.NewFile(uintptr(fd), "verified-engine")
	defer engine.Close()
	if !bytes.Equal(readPacketTest(t, engine), frame) {
		t.Fatal("device frame lost")
	}
}

func TestAndroidDescriptorOwnerForwardsStartupAndPreservesRawFrames(t *testing.T) {
	host, tun := socketFiles(t)
	g, err := newPacketGuard(int(tun.Fd()), 0, netip.AddrPort{}, true)
	if err != nil {
		t.Fatal(err)
	}
	defer g.Close()
	live := &guardedTunnel{instance: &instance{}, guard: g, deferredIPv6: true}
	owner := &ownedFd{Tunnel: live}
	verifier, ok := any(owner).(protocol.VerifiableTunnel)
	if !ok {
		t.Fatal("Android dropped the startup verifier")
	}
	packet := []byte{0x45, 1, 2, 3}
	if err := writePacket(host, packet); err != nil {
		t.Fatal(err)
	}
	if verifier.VerifyStartup(time.Second, func(context.Context, protocol.ProxyDial) bool { return false }) {
		t.Fatal("failed proof opened the tunnel")
	}
	if !verifier.VerifyStartup(time.Second, func(context.Context, protocol.ProxyDial) bool { return true }) {
		t.Fatal("live proof failed")
	}
	fd, err := unix.Dup(g.FD())
	if err != nil {
		t.Fatal(err)
	}
	engine := os.NewFile(uintptr(fd), "android-engine")
	defer engine.Close()
	if !bytes.Equal(readPacketTest(t, engine), packet) {
		t.Fatal("unexpected Android frame prefix")
	}
}

func TestStartupCloseCancelsLiveProof(t *testing.T) {
	_, tun := socketFiles(t)
	g, err := newPacketGuard(int(tun.Fd()), 4, netip.AddrPort{}, true)
	if err != nil {
		t.Fatal(err)
	}
	defer g.Close()
	live := &guardedTunnel{instance: &instance{}, guard: g, deferredIPv6: true}
	start := time.Now()
	ok := live.VerifyStartup(3*time.Second, func(ctx context.Context, _ protocol.ProxyDial) bool {
		g.Close()
		<-ctx.Done()
		return true
	})
	if ok || time.Since(start) > time.Second {
		t.Fatal("late success after cancellation")
	}
}

func TestDeferredIPv6OnlyOnDemandAndCancelledWithTunnel(t *testing.T) {
	host, tun := socketFiles(t)
	g, err := newIPv6Guard(int(tun.Fd()), 0)
	if err != nil {
		t.Fatal(err)
	}
	defer g.Close()
	started, stopped := make(chan struct{}), make(chan struct{})
	g.checkIPv6OnDemand(func(ctx context.Context) bool {
		close(started)
		<-ctx.Done()
		close(stopped)
		return true
	})
	if err := writePacket(host, []byte{0x45, 1, 2, 3}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
		t.Fatal("IPv4 triggered IPv6 verification")
	case <-time.After(25 * time.Millisecond):
	}
	if err := writePacket(host, ipv6Packet(6, make([]byte, 20))); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("no IPv6 verification")
	}
	g.Close()
	select {
	case <-stopped:
	case <-time.After(time.Second):
		t.Fatal("disconnect did not cancel verification")
	}
}

func TestIPv6GuardPreservesPacketsAndCloses(t *testing.T) {
	for _, prefix := range []int{0, 4} {
		t.Run(string(rune('0'+prefix)), func(t *testing.T) {
			host, tun := socketFiles(t)
			g, err := newIPv6Guard(int(tun.Fd()), prefix)
			if err != nil {
				t.Fatal(err)
			}
			defer g.Close()
			engineFD, err := unix.Dup(g.FD())
			if err != nil {
				t.Fatal(err)
			}
			unix.SetNonblock(engineFD, true)
			engine := os.NewFile(uintptr(engineFD), "test-engine")
			defer engine.Close()
			frame := func(p []byte) []byte {
				out := make([]byte, prefix+len(p))
				if prefix == 4 {
					family := uint32(2)
					if p[0]>>4 == 6 {
						family = 30
					}
					binary.BigEndian.PutUint32(out, family)
				}
				copy(out[prefix:], p)
				return out
			}
			v4 := frame([]byte{0x45, 1, 2, 3, 4})
			if err := writePacket(host, v4); err != nil {
				t.Fatal(err)
			}
			if got := readPacketTest(t, engine); !bytes.Equal(got, v4) {
				t.Fatal("outbound IPv4 changed")
			}
			if err := writePacket(engine, v4); err != nil {
				t.Fatal(err)
			}
			if got := readPacketTest(t, host); !bytes.Equal(got, v4) {
				t.Fatal("inbound IPv4 changed")
			}
			v6 := frame(ipv6Packet(6, make([]byte, 20)))
			if err := writePacket(host, v6); err != nil {
				t.Fatal(err)
			}
			got := readPacketTest(t, host)
			if !bytes.Equal(got[:prefix], v6[:prefix]) || !bytes.Equal(got[prefix:], rejectIPv6(v6[prefix:])) {
				t.Fatal("bad IPv6 rejection")
			}
			// A following IPv4 packet must be the next packet Xray sees, never the IPv6 SYN.
			writePacket(host, v4)
			if got := readPacketTest(t, engine); !bytes.Equal(got, v4) {
				t.Fatal("IPv6 reached Xray")
			}
			// A packet arrived before the startup proof. Once the live
			// proxy proves IPv6, the next packet must go through Xray.
			g.checkIPv6OnDemand(func(context.Context) bool { return true })
			deadline := time.Now().Add(time.Second)
			for !g.(*fdGuard).ipv6Allowed.Load() && time.Now().Before(deadline) {
				time.Sleep(time.Millisecond)
			}
			if err := writePacket(host, v6); err != nil {
				t.Fatal(err)
			}
			if got := readPacketTest(t, engine); !bytes.Equal(got, v6) {
				t.Fatal("verified IPv6 packet changed")
			}
			done := make(chan struct{})
			go func() { g.Close(); g.Close(); close(done) }()
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Fatal("close left blocked readers")
			}
			if g.Failed() {
				t.Fatal("normal close marked as failure")
			}
		})
	}
}

func TestGuardPermanentFailureKeepsFirstCause(t *testing.T) {
	_, tun := socketFiles(t)
	raw, err := newIPv6Guard(int(tun.Fd()), 4)
	if err != nil {
		t.Fatal(err)
	}
	g := raw.(*fdGuard)
	g.stop(errors.New("test local descriptor failure"))
	g.stop(errors.New("secondary close wakeup"))
	g.Close()
	if got := g.Diagnostics().Failure; got != "test local descriptor failure" {
		t.Fatalf("first cause lost: %q", got)
	}
	if !g.Failed() {
		t.Fatal("fatal failure was hidden")
	}
}

func TestTransportCleanupOnlyForPermanentGuardFailure(t *testing.T) {
	for _, fatal := range []bool{false, true} {
		_, tun := socketFiles(t)
		raw, err := newIPv6Guard(int(tun.Fd()), 4)
		if err != nil {
			t.Fatal(err)
		}
		guard := raw.(*fdGuard)
		called := false
		done := make(chan struct{})
		go func() { closeOnGuardFailure(guard, func() { called = true }); close(done) }()
		if fatal {
			guard.stop(errors.New("permanent device failure"))
		} else {
			guard.Close()
		}
		select {
		case <-done:
		case <-time.After(time.Second):
			t.Fatal("transport cleanup did not finish")
		}
		guard.Close()
		if called != fatal {
			t.Fatalf("closed=%v fatal=%v", called, fatal)
		}
	}
}
