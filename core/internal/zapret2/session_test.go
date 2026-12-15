package zapret2

import (
	"bytes"
	"context"
	"errors"
	"testing"
	"time"
)

func TestSessionTriggersOnlyOnTraffic(t *testing.T) {
	for _, id := range []string{"session-idle", "session-periodic", "session-jumbo"} {
		t.Run(id, func(t *testing.T) {
			plan, err := (Selection{UDP: id}).Datagram(DatagramLayout{MinimumSize: 40, Noise: 1})
			if err != nil {
				t.Fatal(err)
			}
			start := time.Unix(100, 0)
			var session DatagramSession
			var packets [][]byte
			out := Output{Send: func(batch [][]byte) error { packets = append(packets, batch...); return nil }}
			if err = session.Send(t.Context(), start, plan, true, [][]byte{{1}, make([]byte, 40)}, out); err != nil {
				t.Fatal(err)
			}
			payload := []byte("original data")
			deliver := func(sec int, cover bool) {
				t.Helper()
				packets = nil
				if err := session.Send(t.Context(), start.Add(time.Duration(sec)*time.Second), plan, false, [][]byte{payload}, out); err != nil {
					t.Fatal(err)
				}
				if len(packets) == 0 || (len(packets) > 1) != cover || !bytes.Equal(packets[len(packets)-1], []byte("original data")) {
					t.Fatal("wrong session timing or changed payload", sec)
				}
			}
			deliver(1, false)
			deliver(11, id != "session-periodic")
			deliver(12, false)
			deliver(30, true)
			deliver(31, false)
		})
	}
}

func TestChainedSamplesAndTemporaryLimit(t *testing.T) {
	sentinel := errors.New("send failed")
	reset := false
	err := runCover(t.Context(), Output{
		Send: func([][]byte) error { return sentinel },
		SetTTL: func(v int) (func() error, error) {
			if v != 8 {
				t.Fatal(v)
			}
			return func() error { reset = true; return nil }, nil
		},
	}, []coverStep{{Sample: "ntp", Hops: 8}})
	if !errors.Is(err, sentinel) || !reset {
		t.Fatal("limit leaked on failure", err)
	}
	var output [][]byte
	err = runCover(context.Background(), Output{
		Send: func(batch [][]byte) error { output = append(output, batch...); return nil },
	}, []coverStep{{Sample: "dht", Digits: 6}, {Sample: "ntp", Size: 96, Count: 2}})
	if err != nil || len(output) != 3 || !bytes.HasPrefix(output[0], []byte("d6:0000001:x")) || len(output[2]) != 96 {
		t.Fatal("invalid chain", err)
	}
}

func TestQUICRejectsIncompatiblePlans(t *testing.T) {
	for _, id := range []string{"none", "udplen-jumbo-late", "dtls-ttl", "udplen-trim", "quic-delay", "send", "noise-only", "session-periodic"} {
		if _, err := (Selection{UDP: id}).QUIC(); err == nil {
			t.Fatal(id)
		}
	}
}
