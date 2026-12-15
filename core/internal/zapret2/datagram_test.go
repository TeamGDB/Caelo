package zapret2

import (
	"bytes"
	"context"
	"errors"
	"testing"
	"time"
)

func TestStrictLocalSelection(t *testing.T) {
	const node = "opaque node"
	for _, s := range []Selection{{}, {UDP: DefaultUDP, TCP: DefaultTCP}, {UDP: LegacyUDP}, {TCP: "tcp-multi"}} {
		raw, selection, err := Unwrap(s.Wrap(node))
		if err != nil || raw != node || selection != s {
			t.Fatalf("roundtrip: %+v %v", selection, err)
		}
	}
	for _, raw := range []string{"caelo-mask/2 off off\nnode", Prefix + "tcp-split off\nnode", Prefix + "dtls fake-2\nnode", Prefix + "file:///bad off\nnode", Prefix + "off off\n" + LegacyPrefix + node, Prefix + "unknown off\nnode", Prefix + "off off\n", Prefix + "off off"} {
		if _, _, err := Unwrap(raw); !errors.Is(err, ErrProfile) {
			t.Fatal("accepted invalid local profile")
		}
	}
}

func TestGenericUDPPositions(t *testing.T) {
	layout := DatagramLayout{Noise: 3, MinimumSize: 40}
	input := [][]byte{{81}, {82}, {1}, {2}, {3}, bytes.Repeat([]byte{77}, 64)}
	for _, tt := range []struct {
		id            string
		first, second []byte
		delay         time.Duration
	}{
		{DefaultUDP, []byte{3}, []byte{81, 82, 77}, 160 * time.Millisecond},
		{LegacyUDP, []byte{81, 82, 3}, []byte{77}, 160 * time.Millisecond},
		{"udplen-jumbo-clean", []byte{3}, []byte{77}, 160 * time.Millisecond},
		{"udplen-jumbo-first", []byte{81, 82, 3, 1, 2}, []byte{77}, 0},
		{"udplen-jumbo-only", []byte{81, 82, 3}, []byte{77}, 0},
		{"udplen-jumbo-junk", []byte{81, 82, 1, 2, 3}, []byte{77}, 0},
	} {
		t.Run(tt.id, func(t *testing.T) {
			d, err := (Selection{UDP: tt.id}).Datagram(layout)
			if err != nil {
				t.Fatal(err)
			}
			b, err := d.prepare(input)
			if err != nil || b.pause != tt.delay || len(b.before) != len(tt.first) || len(b.after) != len(tt.second) {
				t.Fatal("invalid batches", err)
			}
			for i, p := range b.before {
				if p[0] != tt.first[i] || (len(p) == 1600) != (p[0] == 3) {
					t.Fatal("changed noise or signature")
				}
			}
			for i, p := range b.after {
				if p[0] != tt.second[i] {
					t.Fatal("order")
				}
			}
			if !bytes.Equal(b.after[len(b.after)-1], input[5]) || input[2][0] != 1 || len(input[4]) != 1 {
				t.Fatal("mutated caller buffers")
			}
		})
	}
}

func TestVariableLengthGuard(t *testing.T) {
	init := bytes.Repeat([]byte{77}, 210)
	for name, want := range map[string]int{"udplen-plus2": 212, "udplen-plus32": 242, "udplen-trim": 160, "udplen-620": 620, "udplen-1200": 1200, "udplen-1600": 1600} {
		layout := DatagramLayout{MinimumSize: 160}
		s := Selection{UDP: name}
		if _, err := s.Datagram(layout); !errors.Is(err, ErrNoTrailers) {
			t.Fatal("accepted fixed-length handshake")
		}
		layout.VariableSize = true
		d, err := s.Datagram(layout)
		if err != nil {
			t.Fatal(err)
		}
		b, err := d.prepare([][]byte{init})
		if err != nil || len(b.after[0]) != want || !bytes.Equal(b.after[0][:160], init[:160]) {
			t.Fatal(name, err)
		}
	}
}

func TestUnsupportedAndCancellation(t *testing.T) {
	if _, err := (Selection{UDP: "pktmod-64"}).Datagram(DatagramLayout{IPv6: true, MinimumSize: 1}); !errors.Is(err, ErrIPv4) {
		t.Fatal(err)
	}
	d, err := (Selection{UDP: DefaultUDP}).Datagram(DatagramLayout{MinimumSize: 1, Noise: 1})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.prepare([][]byte{{1}}); err == nil {
		t.Fatal("missing junk")
	}
	ctx, cancel := context.WithCancel(context.Background())
	calls := 0
	out := Output{Send: func(_ [][]byte) error { calls++; cancel(); return nil }}
	if err := d.Start(ctx, [][]byte{{1}, {2}}, out); !errors.Is(err, context.Canceled) || calls != 1 {
		t.Fatal("sent after cancellation")
	}
	if err := d.Start(ctx, [][]byte{{1}, {2}}, out); !errors.Is(err, context.Canceled) || calls != 1 {
		t.Fatal("already cancelled")
	}
}

func TestDuplicateAndDelay(t *testing.T) {
	for _, tt := range []struct {
		id    string
		reply bool
		want  int
	}{
		{"send", false, 3}, {"send", true, 2}, {"send-delay", false, 2}, {"drop-noise", false, 1},
	} {
		d, err := (Selection{UDP: tt.id}).Datagram(DatagramLayout{MinimumSize: 1})
		if err != nil {
			t.Fatal(err)
		}
		count := 0
		err = d.Start(context.Background(), [][]byte{{1}, {2}}, Output{
			Send:     func(batch [][]byte) error { count += len(batch); return nil },
			Received: func() bool { return tt.reply },
		})
		if err != nil || count != tt.want {
			t.Fatal(tt.id, count, err)
		}
	}
}
