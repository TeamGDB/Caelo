package main

// int caelo_protect_transport(int fd);
import "C"

import (
	"errors"
	"syscall"

	"github.com/xtls/xray-core/transport/internet"

	"github.com/TeamGDB/Caelo/core/internal/awg"
)

// Install once, before any probe or tunnel. VpnService owns the callback
// for its lifetime. Only the transport sockets get the bypass, so a client
// request can now go through the same VPN as other applications.
func init() {
	protect := func(fd int) bool { return C.caelo_protect_transport(C.int(fd)) != 0 }
	awg.ProtectSocket = protect
	err := internet.RegisterDialerController(func(_, _ string, raw syscall.RawConn) error {
		var ok bool
		if err := raw.Control(func(fd uintptr) { ok = protect(int(fd)) }); err != nil {
			return err
		}
		if !ok {
			return errors.New("VPN socket protection failed")
		}
		return nil
	})
	if err != nil {
		panic(err)
	}
}
