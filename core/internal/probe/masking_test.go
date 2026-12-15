package probe

import (
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

type observedBind struct {
	conn.Bind
	covers     atomic.Int64
	signatures atomic.Int64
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
