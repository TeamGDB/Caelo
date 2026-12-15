package zapret2

import (
	"bytes"
	"slices"
	"testing"
)

func TestEmbeddedProfiles(t *testing.T) {
	packets, err := coverPackets("dht")
	if err != nil {
		t.Fatal(err)
	}
	if len(packets) != 1 || !bytes.HasPrefix(packets[0], []byte("d3:0001:x")) {
		t.Fatal("DHT decoy not transformed")
	}
	for name, sizes := range map[string][]int{
		"dtls": {226},
		"quic": {1200, 620},
		"stun": {20, 20},
		"ntp":  {48},
	} {
		t.Run(name, func(t *testing.T) {
			a, err := coverPackets(name)
			if err != nil {
				t.Fatal(err)
			}
			b, err := coverPackets(name)
			if err != nil {
				t.Fatal(err)
			}
			var lengths []int
			for _, packet := range a {
				lengths = append(lengths, len(packet))
			}
			if !slices.Equal(lengths, sizes) {
				t.Fatalf("got %v, want %v", lengths, sizes)
			}
			last := len(a) - 1
			if bytes.Equal(a[last], b[last]) {
				t.Fatal("reused random field")
			}
		})
	}
}
