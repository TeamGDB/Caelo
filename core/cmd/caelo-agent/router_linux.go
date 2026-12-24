package main

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"syscall"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
)

// DNS провайдера может отвечать только с его адресов. После поднятия
// полного туннеля используем DNS профиля внутри него. До подключения
// остаётся локальная копия настроек WAN, чтобы найти сам сервер VPN.
func tunnelResolver(raw string) netip.Addr {
	if cfg, err := awg.Parse(raw); err == nil {
		for _, ip := range cfg.DNS {
			if ip.Is4() && ip.IsGlobalUnicast() {
				return ip
			}
		}
	} else if cfg, err := protocol.Parse(raw); err == nil {
		for _, server := range cfg.Describe().DNS {
			if ip, err := netip.ParseAddr(server); err == nil && ip.Is4() && ip.IsGlobalUnicast() {
				return ip
			}
		}
	}
	return netip.MustParseAddr("1.1.1.1")
}

func (g *gateway) resolver() *net.Resolver {
	return &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, addr string) (net.Conn, error) {
		var d net.Dialer
		if server := g.dns.Load(); server != nil {
			d.Control = bindTunnel
			addr = netip.AddrPortFrom(*server, 53).String()
		}
		return d.DialContext(ctx, network, addr)
	}}
}

// На старых ядрах после перезапуска порт ещё занят. Пока освобождается
// адрес панели, основной цикл продолжает восстанавливать сам VPN.
func listenPanel(ctx context.Context, listen func() (net.Listener, error)) (net.Listener, error) {
	delay := 200 * time.Millisecond
	for {
		l, err := listen()
		if !errors.Is(err, syscall.EADDRINUSE) {
			return l, err
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(delay):
			delay = min(delay*2, 2*time.Second)
		}
	}
}
