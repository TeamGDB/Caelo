//go:build linux && !android

package awg

import (
	"errors"
	"net"
	"net/netip"
	"sync"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"golang.org/x/net/ipv4"
	"golang.org/x/sys/unix"
)

// У шлюза один внешний IPv4-узел и фиксированный маршрут к нему.
// Небольшой буфер для recvmmsg помогает ARM при коротких сериях пакетов.
const routerBatch = 8

type routerBind struct {
	mu     sync.RWMutex
	socket *net.UDPConn
}

// NewRouterBind предназначен только для отдельной IPv4-сети шлюза.
func NewRouterBind() conn.Bind { return &routerBind{} }

func (*routerBind) BatchSize() int { return routerBatch }

func (*routerBind) ParseEndpoint(s string) (conn.Endpoint, error) {
	ep, err := netip.ParseAddrPort(s)
	if err != nil {
		return nil, err
	}
	if !ep.Addr().Is4() {
		return nil, unix.EAFNOSUPPORT
	}
	return &conn.StdNetEndpoint{AddrPort: ep}, nil
}

func (b *routerBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.socket != nil {
		return nil, 0, conn.ErrBindAlreadyOpen
	}
	socket, err := net.ListenUDP("udp4", &net.UDPAddr{Port: int(port)})
	if err != nil {
		return nil, 0, err
	}
	b.socket = socket
	// Ядро может ограничить размер очереди. Не меняем общие sysctl роутера.
	_ = socket.SetReadBuffer(2 << 20)
	_ = socket.SetWriteBuffer(2 << 20)
	return []conn.ReceiveFunc{reader4(socket)}, uint16(socket.LocalAddr().(*net.UDPAddr).Port), nil
}

func reader4(socket *net.UDPConn) conn.ReceiveFunc {
	pc := ipv4.NewPacketConn(socket)
	var msgs [routerBatch]ipv4.Message
	var slots [routerBatch][]byte
	for i := range msgs {
		msgs[i].Buffers = slots[i : i+1]
	}
	return func(bufs [][]byte, sizes []int, eps []conn.Endpoint) (int, error) {
		count := min(len(bufs), len(msgs), len(sizes), len(eps))
		if count == 0 {
			return 0, unix.EINVAL
		}
		copy(slots[:count], bufs)
		n, err := pc.ReadBatch(msgs[:count], 0)
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return 0, net.ErrClosed
			}
			return 0, err
		}
		for i := range n {
			m := &msgs[i]
			sizes[i] = 0
			eps[i] = nil
			addr, ok := m.Addr.(*net.UDPAddr)
			if !ok || m.Flags&unix.MSG_TRUNC != 0 {
				continue
			}
			ep := addr.AddrPort()
			sizes[i] = m.N
			eps[i] = &conn.StdNetEndpoint{AddrPort: netip.AddrPortFrom(ep.Addr().Unmap(), ep.Port())}
		}
		return n, nil
	}
}

func (b *routerBind) socket4() *net.UDPConn {
	b.mu.RLock()
	defer b.mu.RUnlock()
	return b.socket
}

func (b *routerBind) SetMark(mark uint32) error {
	socket := b.socket4()
	if socket == nil {
		return net.ErrClosed
	}
	raw, err := socket.SyscallConn()
	if err != nil {
		return err
	}
	var cause error
	if err = raw.Control(func(fd uintptr) { cause = unix.SetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_MARK, int(mark)) }); err != nil {
		return err
	}
	return cause
}

func (b *routerBind) Send(bufs [][]byte, ep conn.Endpoint) error {
	dst, ok := ep.(*conn.StdNetEndpoint)
	if !ok || dst == nil {
		return conn.ErrWrongEndpointType
	}
	socket := b.socket4()
	if socket == nil {
		return net.ErrClosed
	}
	for _, packet := range bufs {
		if _, err := socket.WriteToUDPAddrPort(packet, dst.AddrPort); err != nil {
			return err
		}
	}
	return nil
}

func (b *routerBind) Close() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.socket == nil {
		return nil
	}
	err := b.socket.Close()
	b.socket = nil
	return err
}
