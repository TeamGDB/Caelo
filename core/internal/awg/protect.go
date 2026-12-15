package awg

import (
	"errors"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

// ProtectSocket is installed once by the Android host during package init.
var ProtectSocket func(int) bool

type protectedBind struct {
	conn.Bind
	protect func(int) bool
}

// Startup profiles can change socket options after Open. Forward each
// lookup so a reopened bind never uses a stale file descriptor.
func (b *protectedBind) PeekLookAtSocketFd4() (int, error) {
	if sockets, ok := b.Bind.(conn.PeekLookAtSocketFd); ok {
		return sockets.PeekLookAtSocketFd4()
	}
	return -1, errors.ErrUnsupported
}

func (b *protectedBind) PeekLookAtSocketFd6() (int, error) {
	if sockets, ok := b.Bind.(conn.PeekLookAtSocketFd); ok {
		return sockets.PeekLookAtSocketFd6()
	}
	return -1, errors.ErrUnsupported
}

// The default bind opens one socket per available family, including when
// reopened. Protect each before returning its receive function to the device.
func (b *protectedBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	reads, actual, err := b.Bind.Open(port)
	if err != nil {
		return nil, 0, err
	}
	protected := 0
	for _, peek := range []func() (int, error){b.PeekLookAtSocketFd4, b.PeekLookAtSocketFd6} {
		if fd, err := peek(); err == nil && fd >= 0 && b.protect(fd) {
			protected++
		}
	}
	if protected == 0 || protected != len(reads) {
		_ = b.Close()
		return nil, 0, errors.New("VPN socket protection failed")
	}
	return reads, actual, nil
}
