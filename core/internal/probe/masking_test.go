package probe

import (
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

type observedBind struct {
	conn.Bind
	covers     atomic.Int64
	signatures atomic.Int64
}

// Exercise the Android socket wrapper with a real local peer. An unprotected
// desktop probe would miss failures between the wrapper and the startup plan.
func TestProtectedSocketProfiles(t *testing.T) {
	previous := awg.ProtectSocket
	t.Cleanup(func() { awg.ProtectSocket = previous })
	var sockets atomic.Int32
	awg.ProtectSocket = func(fd int) bool {
		sockets.Add(1)
		return fd >= 0
	}
	for _, profile := range []string{
		"pktmod-64", "pktmod-128", "pktmod-255", "dtls-ttl", "quic-ttl", "dtls-hops", "quic-hops",
	} {
		t.Run(profile, func(t *testing.T) {
			server := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
			before := sockets.Load()
			config := zapret2.Selection{UDP: profile}.Wrap(server.ClientConfig)
			result, err := run(t.Context(), config, Options{
				URL: server.URL, Timeout: 3 * time.Second,
			}, &stabilityCheck{interval: 15 * time.Millisecond})
			if err != nil {
				t.Fatal(err)
			}
			if sockets.Load() == before || result.StabilityChecks != stabilityRequests ||
				server.Requests() != stabilityRequests {
				t.Fatal("expected all stability requests over a protected socket")
			}
		})
	}
}

func (b *observedBind) Send(bufs [][]byte, ep conn.Endpoint) error {
	for _, p := range bufs {
		if len(p) == 1600 {
			b.covers.Add(1)
		}
		if len(p) == 2 && p[0] == 0xaa && p[1] == 0xff {
			b.signatures.Add(1)
		}
	}
	return b.Bind.Send(bufs, ep)
}

func TestMaskedRekeyOnLivePeer(t *testing.T) {
	// Only the local client initiates timed rekeys. Both sides enable AWG
	// header protection, random handshake trailers and the same magic ranges.
	headerKey, _ := awgtest.KeyPair(t)
	server := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation +
		"S3 = 16\nS4 = 16\nRandomTrailers = on\nHeaderProtectionKey = " + headerKey + "\n"})
	raw := "RekeyAfterTime = 1\nRekeyTimeout = 1\nI1 = <b 0xaaff>\n"
	text := strings.Replace(server.ClientConfig, "[Peer]", raw+"[Peer]", 1)
	bind := &observedBind{Bind: conn.NewDefaultBind()}
	selection := zapret2.Selection{UDP: zapret2.DefaultUDP}
	got, err := run(t.Context(), selection.Wrap(text), Options{URL: server.URL, Timeout: 6 * time.Second, AWGBind: bind}, &stabilityCheck{interval: 1250 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	if got.StabilityChecks != 4 || bind.covers.Load() < 2 || bind.signatures.Load() != bind.covers.Load() {
		t.Fatalf("checks=%d masked initiations=%d signatures=%d", got.StabilityChecks, bind.covers.Load(), bind.signatures.Load())
	}
}
