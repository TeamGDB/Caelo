package awg

import (
	"context"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"

	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

func (c *Config) configureStartup(s zapret2.Selection, legacy bool) error {
	if s.UDP == "" {
		return nil
	}
	count, _ := strconv.Atoi(c.Obfuscation["jc"])
	if legacy && count < 1 {
		return nil
	}
	padding, _ := strconv.Atoi(c.Obfuscation["s1"])
	if padding < 0 || padding > 65535 {
		return zapret2.ErrProfile
	}
	peer, _ := netip.ParseAddrPort(c.Peer.Endpoint)
	plan, err := s.Datagram(zapret2.DatagramLayout{
		Noise:        count,
		MinimumSize:  device.MessageInitiationSize + padding,
		VariableSize: uapiValue("randomtrailers", c.Obfuscation["randomtrailers"]) == "true",
		IPv6:         peer.Addr().Is6(),
	})
	if err != nil {
		return err
	}
	if !legacy {
		c.initiation, err = newInitiationMatcher(c, padding, count)
		if err != nil {
			return err
		}
		if plan.DropSignatures && c.initiation.prefix == count {
			return zapret2.ErrProfile
		}
		if plan.PaddingMax > 0 && c.Obfuscation["contentpaddingaddition"] != "" {
			return zapret2.ErrProfile
		}
	}
	c.MaskProfile = s.UDP
	c.startup = plan
	return nil
}

// WrapBind adapts AWG's [signatures, junk, initiation] batch to a transport
// plan. Protect the outer socket before the first handshake is sent.
func (c *Config) WrapBind(raw conn.Bind) conn.Bind {
	if ProtectSocket != nil {
		raw = &protectedBind{Bind: raw, protect: ProtectSocket}
	}
	if c.startup == nil {
		return raw
	}
	return &startupBind{Bind: raw, plan: c.startup, initiation: c.initiation}
}

type startupBind struct {
	conn.Bind
	plan          *zapret2.Datagram
	initiation    *initiationMatcher
	mu            sync.Mutex
	closed        bool
	legacyStarted bool
	legacyErr     error
	flow          zapret2.DatagramSession
	replied       atomic.Bool
}

// При остановке устройства библиотека закрывает сокет до остановки
// таймеров пиров. Запоздалую отправку отбрасываем до запуска профиля.
func (b *startupBind) Close() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.closed = true
	return b.Bind.Close()
}

func (b *startupBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	reads, bound, err := b.Bind.Open(port)
	b.closed = err != nil
	if err != nil || !b.plan.Duplicate {
		return reads, bound, err
	}
	for i, read := range reads {
		reads[i] = func(packets [][]byte, sizes []int, eps []conn.Endpoint) (int, error) {
			n, e := read(packets, sizes, eps)
			for j := 0; j < n; j++ {
				if sizes[j] > 0 {
					b.replied.Store(true)
					break
				}
			}
			return n, e
		}
	}
	return reads, bound, nil
}

// Serialize an initiation with user traffic, including any temporary socket
// options. Each retry has its own reply window. Never reuse a previous
// initiation, nonce or payload for the next key exchange.
func (b *startupBind) Send(bufs [][]byte, ep conn.Endpoint) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.closed {
		return net.ErrClosed
	}
	legacy := b.initiation == nil
	if legacy && b.legacyStarted {
		if b.legacyErr != nil {
			return b.legacyErr
		}
		return b.Bind.Send(bufs, ep)
	}
	initiating := legacy || b.initiation.matches(bufs)
	if !initiating && !b.plan.HasSessionActions() {
		return b.Bind.Send(bufs, ep)
	}
	if initiating {
		b.replied.Store(false)
	}
	err := b.flow.Send(context.Background(), time.Now(), b.plan, initiating, bufs, zapret2.Output{
		Send:     func(batch [][]byte) error { return b.Bind.Send(batch, ep) },
		Received: b.replied.Load,
		SetTTL:   func(ttl int) (func() error, error) { return b.applyTTL(ep, ttl) },
	})
	if legacy {
		b.legacyStarted, b.legacyErr = true, err
	}
	return err
}
