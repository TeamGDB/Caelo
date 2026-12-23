package vless

import (
	"bytes"
	"errors"
	"io"
	"net"
	"slices"
	"sync"
	"testing"
	"time"
)

type memoryConn struct {
	net.Conn
	parts []int
	data  bytes.Buffer
	short bool
}

func (c *memoryConn) Write(data []byte) (int, error) {
	if c.short {
		data = data[:len(data)-1]
	}
	c.parts = append(c.parts, len(data))
	return c.data.Write(data)
}
func (c *memoryConn) Close() error { return nil }

func TestSocketWriteBoundaries(t *testing.T) {
	raw := new(memoryConn)
	plan := SocketProfile{ProfileId: "tcp-resume"}
	conn, err := plan.WrapConnClient(t.Context(), raw, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	data := bytes.Repeat([]byte{27}, 32)
	for i := 0; i < 3; i++ {
		if i == 2 {
			conn.(*splitConn).last = time.Now().Add(-20 * time.Second)
		}
		if n, err := conn.Write(data); err != nil || n != len(data) {
			t.Fatal(n, err)
		}
	}
	if !slices.Equal(raw.parts, []int{8, 8, 16, 32, 8, 8, 16}) || !bytes.Equal(raw.data.Bytes(), bytes.Repeat(data, 3)) {
		t.Fatal("changed stream", raw.parts)
	}
}

func TestSocketShortWriteAndConcurrency(t *testing.T) {
	plan := SocketProfile{ProfileId: "tcp-series"}
	dest := &memoryConn{short: true}
	conn, err := plan.WrapConnClient(t.Context(), dest, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	n, err := conn.Write(make([]byte, 16))
	if n != 4 || !errors.Is(err, io.ErrShortWrite) {
		t.Fatal(n, err)
	}
	_ = conn.Close()
	raw := new(memoryConn)
	conn, err = plan.WrapConnClient(t.Context(), raw, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	var wg sync.WaitGroup
	for i := range 8 {
		wg.Go(func() {
			n, err := conn.Write(bytes.Repeat([]byte{byte(i)}, 128))
			if n != 128 || err != nil {
				t.Errorf("n=%d err=%v", n, err)
			}
		})
	}
	wg.Wait()
	if raw.data.Len() != 1024 {
		t.Fatal("missing data")
	}
	for i := 0; i < 1024; i += 128 {
		write := raw.data.Bytes()[i : i+128]
		if !bytes.Equal(write, bytes.Repeat(write[:1], 128)) {
			t.Fatal("interleaved writes")
		}
	}
}

type memoryPacketConn struct {
	net.PacketConn
	sent [][]byte
}

func (c *memoryPacketConn) Close() error { return nil }
func (c *memoryPacketConn) WriteTo(p []byte, _ net.Addr) (int, error) {
	c.sent = append(c.sent, bytes.Clone(p))
	return len(p), nil
}

func TestH3OnlyPrependsOnce(t *testing.T) {
	raw := new(memoryPacketConn)
	cfg := SocketProfile{ProfileId: "quic-sized"}
	conn, err := cfg.WrapPacketConnClient(t.Context(), raw, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	data := bytes.Repeat([]byte{42}, 1200)
	for range 2 {
		if n, err := conn.WriteTo(data, nil); n != len(data) || err != nil {
			t.Fatal(n, err)
		}
	}
	if len(raw.sent) != 4 || len(raw.sent[0]) != 620 || len(raw.sent[1]) != 1200 || !bytes.Equal(raw.sent[2], data) || !bytes.Equal(raw.sent[3], data) {
		t.Fatal("corrupt QUIC data")
	}
}
