package main

import (
	"context"
	"fmt"
	"net/netip"
	"os/exec"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
)

// Прошивка отправляет в локальный WireGuard весь трафик устройства. В обход
// внешнего туннеля могут выйти только явно указанные адреса из списка direct.
type gateway struct {
	dns atomic.Pointer[netip.Addr]
	*systunnel.Controller
	native *kernelTunnel
	engine string
	useGo  bool
}

func (g *gateway) Status() systunnel.Status {
	if g.native != nil {
		return g.native.read()
	}
	return g.Controller.Status()
}

func bypass(p *split.Policy) error {
	var b strings.Builder
	b.WriteString("*filter\n:CAELO_BYPASS - [0:0]\n-F CAELO_BYPASS\n")
	if p != nil && p.Mode == split.Direct {
		for _, s := range p.Prefixes {
			prefix, err := netip.ParsePrefix(s)
			if err != nil || !prefix.Addr().Is4() || prefix.Bits() == 0 {
				return split.ErrList
			}
			fmt.Fprintf(&b, "-A CAELO_BYPASS -d %s -j ACCEPT\n", prefix.Masked())
		}
	}
	b.WriteString("COMMIT\n")
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "iptables-restore", "--noflush")
	cmd.Stdin = strings.NewReader(b.String())
	return cmd.Run()
}

func (g *gateway) StartWithPolicy(raw string, p *split.Policy) (*systunnel.Status, error) {
	if err := bypass(nil); err != nil {
		return nil, err
	}
	s, err := g.Controller.StartWithPolicy(raw, p)
	if err != nil {
		return nil, err
	}
	if err = bypass(p); err != nil {
		_ = g.Controller.Stop()
		return nil, err
	}
	return s, nil
}

func (g *gateway) Stop() error {
	g.dns.Store(nil)
	cleanup := bypass(nil)
	g.engine = ""
	if g.native != nil {
		e := g.native.stop()
		g.native = nil
		if e != nil {
			return e
		}
		return cleanup
	}
	if err := g.Controller.Stop(); err != nil {
		return err
	}
	return cleanup
}

func validMTU(n int) bool { return n == 0 || n == 1280 || n == 1376 || n == 1420 }

// Подписка может заново выдать профиль с другим MTU. Пользовательская
// настройка относится только к внешнему WG шлюза и не меняет сам профиль.
func (g *gateway) start(raw string, p *split.Policy, mtu int, mode string) error {
	if err := g.startEngine(raw, p, mtu, mode); err != nil {
		return err
	}
	if p == nil || p.Mode == split.Direct {
		server := tunnelResolver(raw)
		g.dns.Store(&server)
	}
	return nil
}

func (g *gateway) startEngine(raw string, p *split.Policy, mtu int, mode string) error {
	if !validMTU(mtu) {
		return fmt.Errorf("invalid gateway MTU")
	}
	if err := g.Stop(); err != nil {
		return err
	}
	if mode == "kernel" && !g.useGo {
		if k, err := tryNative(raw, p, mtu); err == nil {
			if err = bypass(p); err != nil {
				_ = k.stop()
				return err
			}
			g.native = k
			g.engine = "kernel"
			return nil
		}
		g.useGo = true
	}
	g.Controller = systunnel.NewGateway()
	g.engine = "standard"
	if mode != "standard" && !strings.HasPrefix(raw, "caelo-mask/") && !strings.HasPrefix(raw, "caelo-awg-start/") {
		g.Controller = systunnel.NewGatewayWithBind(awg.NewRouterBind)
		g.engine = "go"
	}
	s, err := g.StartWithPolicy(raw, p)
	if err != nil {
		return err
	}
	if s.Protocol == "VLESS" {
		g.engine = "xray"
	}
	if mtu == 0 || (s.Protocol != "AmneziaWG" && s.Protocol != "WireGuard") {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	if err = exec.CommandContext(ctx, "ip", "link", "set", "dev", s.Interface, "mtu", strconv.Itoa(mtu)).Run(); err != nil {
		_ = g.Stop()
	}
	return err
}
