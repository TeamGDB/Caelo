package zapret2

import (
	"bytes"
	"crypto/tls"
	"encoding/binary"
	"io"
	"net"
	"slices"
	"testing"
	"time"
)

func clientHello(t *testing.T, serverName string) []byte {
	t.Helper()
	c, s := net.Pipe()
	defer s.Close()
	defer c.Close()
	_ = s.SetDeadline(time.Now().Add(2 * time.Second))
	go func() { _ = tls.Client(c, &tls.Config{ServerName: serverName}).Handshake() }()
	var header [5]byte
	if _, err := io.ReadFull(s, header[:]); err != nil {
		t.Fatal(err)
	}
	body := make([]byte, binary.BigEndian.Uint16(header[3:]))
	if _, err := io.ReadFull(s, body); err != nil {
		t.Fatal(err)
	}
	return append(header[:], body...)
}

func TestStreamRangesOnClientHello(t *testing.T) {
	const host = "node.example.org"
	hello := clientHello(t, host)
	copyHello := bytes.Clone(hello)
	i := bytes.Index(hello, []byte(host))
	if i < 10 {
		t.Fatal("missing test SNI")
	}
	for _, tt := range []struct {
		id   string
		ends []int
	}{
		{"tcp-sni", []int{5, i + 1, len(hello)}},
		{"tcp-sni-boundaries", []int{5, i, i + len(host), len(hello)}},
		{"tcp-sni-middle", []int{1, i + 8, i + len(host), len(hello)}},
		{"tcp-extension", []int{5, i - 8, i + 5, i + 12, len(hello)}},
		{"tcp-seg-name", []int{9, i, i + len(host), len(hello)}},
		{"tcp-edges", []int{8, len(hello) - 8, len(hello)}},
	} {
		t.Run(tt.id, func(t *testing.T) {
			plan, ok := (Selection{TCP: tt.id}).Stream()
			if !ok {
				t.Fatal(tt.id)
			}
			data := append(bytes.Clone(hello), 1, 2, 3)
			ends, err := plan.Segments(data[:len(hello)])
			if err != nil || !slices.Equal(ends, tt.ends) {
				t.Fatalf("ends %v expected %v: %v", ends, tt.ends, err)
			}
			if !bytes.Equal(data[:len(hello)], copyHello) {
				t.Fatal("changed input")
			}
			withExtra, err := plan.Segments(data)
			if err != nil || withExtra[len(withExtra)-1] != len(data) {
				t.Fatal("lost trailing record")
			}
		})
	}
	for length := 0; length < len(hello); length++ {
		if _, ok := clientHelloName(hello[:length]); ok {
			t.Fatal("accepted truncated TLS record", length)
		}
	}
}

func TestInvalidStreamPlansAndMissingName(t *testing.T) {
	for _, s := range []Stream{
		{Method: "arbitrary", Size: 2, Pieces: 3},
		{Method: "multisplit", Positions: []string{"invalid"}},
		{Method: "tcpseg", Positions: []string{"mid+1", "-3"}, Delay: 200},
		{Method: "tcpseg", Positions: []string{"0"}},
		{Method: "tlsrecord", Size: 0, Pieces: 2},
	} {
		if s.valid() {
			t.Fatal("accepted invalid plan")
		}
	}
	for _, method := range []string{"tcpseg", "multisplit"} {
		s := Stream{Method: method, Positions: []string{"host", "mid", "1", "1", "-3", "999"}}
		ends, err := s.Segments([]byte("abcd"))
		if err != nil || !slices.Equal(ends, []int{1, 2, 4}) {
			t.Fatalf("%v %v", ends, err)
		}
	}
}
