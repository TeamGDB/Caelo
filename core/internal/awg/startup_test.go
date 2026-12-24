package awg_test

import (
	"bytes"
	"encoding/base64"
	"errors"
	"net"
	"sync"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

type closableBind struct{ fakeBind }

func (b *closableBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) { return nil, port, nil }
func (b *closableBind) Close() error                                         { return nil }

func TestNoLateWriteAfterBindClose(t *testing.T) {
	raw := new(closableBind)
	b := selected().WrapBind(raw)
	packets := [][]byte{{1}, {2}, {3}, make([]byte, 200)}
	if err := b.Close(); err != nil {
		t.Fatal(err)
	}
	if err := b.Send(packets, nil); !errors.Is(err, net.ErrClosed) || len(raw.batches) != 0 {
		t.Fatal("отправка после закрытия", err)
	}
	if _, _, err := b.Open(0); err != nil {
		t.Fatal(err)
	}
	if err := b.Send(packets, nil); err != nil || len(raw.batches) != 2 {
		t.Fatal("повторное открытие", err)
	}
}

type fakeBind struct {
	conn.Bind
	mu      sync.Mutex
	batches [][][]byte
	at      []time.Time
	fail    bool
}

func (b *fakeBind) Send(bufs [][]byte, _ conn.Endpoint) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.batches = append(b.batches, bufs)
	b.at = append(b.at, time.Now())
	if b.fail {
		return net.ErrClosed
	}
	return nil
}

func selected() *awg.Config {
	// Synthetic keys keep this parser fixture independent of any device.
	testKey := func(fill byte) string {
		return base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{fill}, 32))
	}
	cfg, err := awg.Parse(zapret2.LegacyPrefix + "[Interface]\n" +
		"PrivateKey = " + testKey(1) + "\n" +
		"Address = 192.0.2.1/32\nJc = 3\n[Peer]\n" +
		"PublicKey = " + testKey(2) + "\n")
	if err != nil {
		panic(err)
	}
	return cfg
}
func TestOnlyLocalOptInWithNoise(t *testing.T) {
	raw := &fakeBind{}
	cfg := &awg.Config{Obfuscation: map[string]string{"jc": "3"}}
	if cfg.WrapBind(raw) != raw {
		t.Fatal("ordinary configuration changed")
	}
}

func TestOneJunkPacketOnFreshTunnel(t *testing.T) {
	raw := &fakeBind{}
	bind := selected().WrapBind(raw)
	handshake := bytes.Repeat([]byte{7}, 220)
	first := [][]byte{{81}, {82}, {1}, {2}, {3}, handshake}
	if err := bind.Send(first, nil); err != nil {
		t.Fatal(err)
	}
	if len(raw.batches) != 2 || len(raw.batches[0]) != 3 || len(raw.batches[1]) != 1 {
		t.Fatal("unexpected startup batches")
	}
	pre := raw.batches[0]
	if !bytes.Equal(pre[0], first[0]) || !bytes.Equal(pre[1], first[1]) || len(pre[2]) != 1600 || pre[2][0] != 3 {
		t.Fatal("incorrect signature or noise")
	}
	if raw.at[1].Sub(raw.at[0]) < 160*time.Millisecond || !bytes.Equal(raw.batches[1][0], handshake) {
		t.Fatal("changed initiation or did not pause")
	}
	if len(first[4]) != 1 || first[2][0] != 1 {
		t.Fatal("mutated caller buffers")
	}
	if err := bind.Send(first, nil); err != nil {
		t.Fatal(err)
	}
	if len(raw.batches) != 3 || len(raw.batches[2]) != len(first) {
		t.Fatal("reapplied profile during rekey")
	}
}

func TestStartupWriteFailureIsNotSilentlyIgnored(t *testing.T) {
	raw := &fakeBind{fail: true}
	bind := selected().WrapBind(raw)
	for range 2 {
		if err := bind.Send([][]byte{{1}, {2}, {3}, make([]byte, 200)}, nil); !errors.Is(err, net.ErrClosed) {
			t.Fatal(err)
		}
	}
	if len(raw.batches) != 1 {
		t.Fatal("unexpected sends after failed startup")
	}
}

func TestSimultaneousSendDoesNotOvertakePreamble(t *testing.T) {
	raw := &fakeBind{}
	bind := selected().WrapBind(raw)
	var wg sync.WaitGroup
	for range 4 {
		wg.Go(func() {
			if err := bind.Send([][]byte{{1}, {2}, {3}, make([]byte, 200)}, nil); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if len(raw.batches) != 5 || len(raw.batches[0][0]) != 1600 {
		t.Fatal("expected exactly one preamble")
	}
	for _, at := range raw.at[1:] {
		if at.Sub(raw.at[0]) < 160*time.Millisecond {
			t.Fatal("premature send")
		}
	}
}
