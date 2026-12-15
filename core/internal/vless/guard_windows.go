//go:build windows

package vless

import (
	"errors"
	"net/netip"
)

func newPacketGuard(int, int, netip.AddrPort, bool) (packetGuard, error) {
	return nil, errors.New("a descriptor guard is unavailable on Windows")
}
