package vless

import (
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/zapret2"
	"github.com/xtls/xray-core/app/proxyman"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/transport/internet"
)

var _ internet.TCPMask = (*SocketProfile)(nil)
var _ internet.TcpMaskConn = (*splitConn)(nil)
var _ internet.UDPMask = (*SocketProfile)(nil)

// Xray's JSON registry only understands its own mask names. Put our local
// protobuf on the already parsed outbound, before Xray builds its dialer.
// There is no global dial hook, shared default or subscription extension.
func installProfile(config *core.Config, link *Link) error {
	return configureSocket(config, link, nil)
}

func configureSocket(config *core.Config, link *Link, observer *peerCounters) error {
	useStream := link.streamMask != nil && link.streamMask.UsesLua()
	if link.packetMask == nil && !useStream && observer == nil {
		return nil
	}
	for _, out := range config.Outbound {
		if out.Tag != outboundTag || out.SenderSettings == nil {
			continue
		}
		raw, err := out.SenderSettings.GetInstance()
		if err != nil {
			return err
		}
		sender, ok := raw.(*proxyman.SenderConfig)
		if !ok || sender.StreamSettings == nil {
			return zapret2.ErrProfile
		}
		settings := sender.StreamSettings
		mask := serial.ToTypedMessage(&SocketProfile{ProfileId: link.maskID})
		if link.packetMask != nil {
			settings.Udpmasks = append(settings.Udpmasks, mask)
		} else if useStream {
			settings.Tcpmasks = append(settings.Tcpmasks, mask)
		}
		if observer != nil {
			// Xray оборачивает сокет в обратном порядке. Считаем байты на
			// уже открытом соединении, до обработки остальными профилями.
			settings.Tcpmasks = append(settings.Tcpmasks, serial.ToTypedMessage(&PeerObserver{ObserverId: observer.id}))
		}
		out.SenderSettings = serial.ToTypedMessage(sender)
		return nil
	}
	return zapret2.ErrProfile
}

func (p *SocketProfile) WrapConnClient(_ context.Context, conn net.Conn, _ *xnet.Destination, _ *internet.MaskDialer) (net.Conn, error) {
	plan, ok := (zapret2.Selection{TCP: p.ProfileId}).Stream()
	if !ok || !plan.UsesLua() || conn == nil {
		return nil, zapret2.ErrProfile
	}
	return &splitConn{Conn: conn, plan: plan, closed: make(chan struct{})}, nil
}

func (*SocketProfile) WrapConnServer(context.Context, net.Conn) (net.Conn, error) {
	return nil, errors.New("client-only stream profile")
}

// Serialize each original Write as a unit. The payload is never buffered
// across calls. A partial write is reported at its exact byte offset.
type splitConn struct {
	net.Conn
	plan   zapret2.Stream
	mu     sync.Mutex
	writes int
	last   time.Time
	stop   sync.Once
	closed chan struct{}
}

func (*splitConn) TcpMaskConn()        {}
func (c *splitConn) RawConn() net.Conn { return c.Conn }
func (c *splitConn) Splice() bool      { return c.plan.IdleSeconds == 0 && c.plan.Writes <= 1 }

func (c *splitConn) Close() error {
	c.stop.Do(func() { close(c.closed) })
	return c.Conn.Close()
}

func (c *splitConn) Write(data []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(data) == 0 {
		return c.Conn.Write(data)
	}
	now := time.Now()
	resumed := c.plan.IdleSeconds > 0 && !c.last.IsZero() && now.Sub(c.last) >= time.Duration(c.plan.IdleSeconds)*time.Second
	c.last = now
	c.writes++
	if !resumed && c.writes > max(1, c.plan.Writes) {
		return c.Conn.Write(data)
	}
	ends, err := c.plan.Segments(data)
	if err != nil {
		return 0, err
	}
	offset := 0
	for _, end := range ends {
		if offset != 0 && c.plan.Delay > 0 {
			select {
			case <-c.closed:
				return offset, net.ErrClosed
			case <-time.After(time.Duration(c.plan.Delay) * time.Millisecond):
			}
		}
		n, err := c.Conn.Write(data[offset:end])
		offset += n
		if err != nil {
			return offset, err
		}
		if offset != end {
			return offset, io.ErrShortWrite
		}
	}
	return offset, nil
}

// H3 uses QUIC. The adapter can prepend independent datagrams, but can
// never resize, replace or replay an encrypted QUIC packet.
func (p *SocketProfile) WrapPacketConnClient(_ context.Context, conn net.PacketConn, _ *xnet.Destination, _ *internet.MaskDialer) (net.PacketConn, error) {
	plan, err := (zapret2.Selection{UDP: p.ProfileId}).QUIC()
	if err != nil || plan == nil || conn == nil {
		return nil, zapret2.ErrProfile
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &packetConn{PacketConn: conn, plan: plan, ctx: ctx, cancel: cancel}, nil
}

func (*SocketProfile) WrapPacketConnServer(context.Context, net.PacketConn) (net.PacketConn, error) {
	return nil, errors.New("client-only datagram profile")
}

type packetConn struct {
	net.PacketConn
	plan   *zapret2.Datagram
	once   sync.Once
	ctx    context.Context
	cancel context.CancelFunc
	err    error
}

func (c *packetConn) Close() error {
	c.cancel()
	return c.PacketConn.Close()
}

func (c *packetConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	first := false
	c.once.Do(func() {
		first = true
		c.err = c.plan.Start(c.ctx, [][]byte{p}, zapret2.Output{Send: func(batch [][]byte) error {
			for _, packet := range batch {
				n, err := c.PacketConn.WriteTo(packet, addr)
				if err != nil {
					return err
				}
				if n != len(packet) {
					return io.ErrShortWrite
				}
			}
			return nil
		}})
	})
	if c.err != nil {
		return 0, c.err
	}
	if first {
		return len(p), nil
	}
	return c.PacketConn.WriteTo(p, addr)
}
