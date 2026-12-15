package vless

import (
	"errors"
	"io"
	"net"
	"sync"
	"sync/atomic"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet/finalmask"
)

// The typed Xray configuration crosses a serialization boundary. Keep
// operational counters on this side and remove the reference on Close.
var observers sync.Map
var observerSequence atomic.Uint64

type peerCounters struct {
	id                                                                    uint64
	attempts, connected, failed, firstWrite, firstRead, readErr, writeErr atomic.Uint64
	tx, rx, closed, eof, ioErrors                                         atomic.Uint64
}

func newPeerCounters() *peerCounters {
	c := &peerCounters{id: observerSequence.Add(1)}
	observers.Store(c.id, c)
	return c
}

func (c *peerCounters) release() {
	if c != nil {
		observers.Delete(c.id)
	}
}
func (c *peerCounters) snapshot(m map[string]uint64) {
	m["peer_tcp_attempts"] = c.attempts.Load()
	m["peer_tcp_connected"] = c.connected.Load()
	m["peer_tcp_failed"] = c.failed.Load()
	m["peer_first_write"] = c.firstWrite.Load()
	m["peer_first_read"] = c.firstRead.Load()
	m["peer_read_failed"] = c.readErr.Load()
	m["peer_write_failed"] = c.writeErr.Load()
	m["peer_tx_bytes"] = c.tx.Load()
	m["peer_rx_bytes"] = c.rx.Load()
	m["peer_closed"] = c.closed.Load()
	m["peer_eof"] = c.eof.Load()
	m["peer_io_errors"] = c.ioErrors.Load()
}

var _ finalmask.TCPMask = (*PeerObserver)(nil)
var _ finalmask.TcpMaskConn = (*observedConn)(nil)

func (*PeerObserver) HandleDial() {}
func (*PeerObserver) WrapConnServer(net.Conn) (net.Conn, error) {
	return nil, errors.New("client observer only")
}

func (o *PeerObserver) WrapConnClient(_ net.Conn, dest *xnet.Destination, dialer *finalmask.Dialer) (net.Conn, error) {
	value, ok := observers.Load(o.ObserverId)
	if !ok {
		return dialer.DialTCP(*dest)
	}
	c := value.(*peerCounters)
	c.attempts.Add(1)
	conn, err := dialer.DialTCP(*dest)
	if err != nil {
		c.failed.Add(1)
		return nil, err
	}
	c.connected.Add(1)
	return &observedConn{Conn: conn, c: c}, nil
}

// First I/O events are counted once per connection. No addresses, contents
// or application destinations are observed or retained.
type observedConn struct {
	net.Conn
	c                         *peerCounters
	read, written             atomic.Bool
	closing, sawEOF, sawError atomic.Bool
}

func (*observedConn) TcpMaskConn()        {}
func (c *observedConn) RawConn() net.Conn { return c.Conn }
func (*observedConn) Splice() bool        { return true }
func (c *observedConn) Close() error {
	if c.closing.CompareAndSwap(false, true) {
		c.c.closed.Add(1)
	}
	return c.Conn.Close()
}

// A pooled connection may fail long after its first successful exchange.
// Count each indication once per socket, excluding reads woken by Close.
func (c *observedConn) observeError(err error) {
	if err == nil || c.closing.Load() {
		return
	}
	if errors.Is(err, io.EOF) {
		if c.sawEOF.CompareAndSwap(false, true) {
			c.c.eof.Add(1)
		}
	} else if c.sawError.CompareAndSwap(false, true) {
		c.c.ioErrors.Add(1)
	}
}
func (c *observedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 {
		c.c.rx.Add(uint64(n))
	}
	c.observeError(err)
	if (n > 0 || err != nil) && !c.read.Load() && c.read.CompareAndSwap(false, true) {
		if n > 0 {
			c.c.firstRead.Add(1)
		} else {
			c.c.readErr.Add(1)
		}
	}
	return n, err
}
func (c *observedConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	if n > 0 {
		c.c.tx.Add(uint64(n))
	}
	c.observeError(err)
	if (n > 0 || err != nil) && !c.written.Load() && c.written.CompareAndSwap(false, true) {
		if n > 0 {
			c.c.firstWrite.Add(1)
		} else {
			c.c.writeErr.Add(1)
		}
	}
	return n, err
}
