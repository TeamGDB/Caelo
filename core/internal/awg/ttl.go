package awg

import (
	"errors"
	"syscall"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

// This is called by Send while the AWG device holds its bind open. The
// kernel still builds every IP header. Only this tunnel owns the socket.
func (b *startupBind) applyTTL(ep conn.Endpoint, ttl int) (func() error, error) {
	peek, ok := b.Bind.(conn.PeekLookAtSocketFd)
	if !ok || ep == nil || !ep.DstIP().IsValid() {
		return nil, errors.New("UDP socket unavailable")
	}
	open, level, option := peek.PeekLookAtSocketFd4, syscall.IPPROTO_IP, syscall.IP_TTL
	if ep.DstIP().Unmap().Is6() {
		open, level, option = peek.PeekLookAtSocketFd6, syscall.IPPROTO_IPV6, syscall.IPV6_UNICAST_HOPS
	}
	fd, err := open()
	if err != nil {
		return nil, err
	}
	handle := socketFD(fd)
	prev, err := syscall.GetsockoptInt(handle, level, option)
	if err != nil {
		return nil, err
	}
	set := func(value int) error { return syscall.SetsockoptInt(handle, level, option, value) }
	if err = set(ttl); err != nil {
		return nil, err
	}
	return func() error { return set(prev) }, nil
}
