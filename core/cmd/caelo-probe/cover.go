package main

import (
	"errors"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

// Counting wraps the socket beneath the same plan the application uses.
type coverBind struct {
	conn.Bind
	sent        atomic.Int64
	received    atomic.Int64
	requestPort uint16
	localPort   atomic.Uint32
	start       time.Time
	firstReply  atomic.Int64
	initSize    atomic.Int64
	maxSize     atomic.Int64
}

// Keep the socket capability of the real transport when adding counters.
func (b *coverBind) PeekLookAtSocketFd4() (int, error) {
	if peek, ok := b.Bind.(conn.PeekLookAtSocketFd); ok {
		return peek.PeekLookAtSocketFd4()
	}
	return -1, errors.New("IPv4 socket unavailable")
}

func (b *coverBind) PeekLookAtSocketFd6() (int, error) {
	if peek, ok := b.Bind.(conn.PeekLookAtSocketFd); ok {
		return peek.PeekLookAtSocketFd6()
	}
	return -1, errors.New("IPv6 socket unavailable")
}

func (b *coverBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	if b.requestPort != 0 {
		port = b.requestPort
	}
	readers, actual, err := b.Bind.Open(port)
	if err != nil {
		return nil, 0, err
	}
	if b.requestPort != 0 && b.requestPort != actual {
		_ = b.Bind.Close()
		return nil, 0, errors.New("AWG could not reuse local port")
	}
	b.localPort.Store(uint32(actual))
	for i, read := range readers {
		readers[i] = func(packets [][]byte, sizes []int, eps []conn.Endpoint) (int, error) {
			n, e := read(packets, sizes, eps)
			for j := 0; j < n; j++ {
				if sizes[j] > 0 {
					if b.received.Add(1) == 1 {
						b.firstReply.Store(max(1, time.Since(b.start).Milliseconds()))
					}
				}
			}
			return n, e
		}
	}
	return readers, actual, nil
}

func (b *coverBind) Send(bufs [][]byte, ep conn.Endpoint) error {
	if len(bufs) > 0 {
		b.initSize.CompareAndSwap(0, int64(len(bufs[len(bufs)-1])))
	}

	if err := b.Bind.Send(bufs, ep); err != nil {
		return err
	}
	b.sent.Add(int64(len(bufs)))
	for _, pkt := range bufs {
		for peak := b.maxSize.Load(); int64(len(pkt)) > peak; peak = b.maxSize.Load() {
			if b.maxSize.CompareAndSwap(peak, int64(len(pkt))) {
				break
			}
		}
	}
	return nil
}
