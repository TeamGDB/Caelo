package zapret2

import (
	"context"
	"errors"
	"time"
)

// DatagramLayout describes the protocol's initial outgoing batch. Its last
// datagram is the initiation. Optional signatures come before any disposable
// noise. Only bytes beyond MinimumSize may be trimmed from a variable initial.
type DatagramLayout struct {
	Noise        int
	MinimumSize  int
	VariableSize bool
	IPv6         bool
}

type strategy struct {
	Fake           string
	Repeats        int
	Duplicate      bool
	Delay          int
	Strip          bool
	Resize         int
	Extra          int
	Junk           bool
	JunkOrder      string
	TTL            int
	FakeTTL        int
	Before         []coverStep
	After          []coverStep
	Session        *sessionRule
	Spacing        int
	DropJunk       bool
	DropSignatures bool
	PaddingMax     int
}

// Datagram is an immutable plan. No Lua state, buffers, timers or socket
// handles are shared between connections.
type Datagram struct {
	strategy
	layout DatagramLayout
}

var (
	ErrNoNoise    = errors.New("profile requires noise packets")
	ErrNoTrailers = errors.New("profile requires variable-length handshake padding")
	ErrIPv4       = errors.New("profile requires an IPv4 socket")
)

func (s Selection) Datagram(layout DatagramLayout) (*Datagram, error) {
	if s.UDP == "" {
		return nil, nil
	}
	rule := catalog[s.UDP].UDP
	if rule == nil {
		return nil, ErrProfile
	}
	if layout.Noise < 0 || layout.MinimumSize <= 0 || rule.Spacing > 0 && layout.Noise > 1000/rule.Spacing-5 {
		return nil, ErrProfile
	}
	if rule.DropJunk && layout.Noise == 0 {
		return nil, ErrNoNoise
	}
	if rule.Junk {
		if layout.Noise < 1 {
			return nil, ErrNoNoise
		}
	} else if rule.Resize != 0 || rule.Extra != 0 {
		if !layout.VariableSize {
			return nil, ErrNoTrailers
		}
		if rule.Resize > 0 && rule.Resize < layout.MinimumSize {
			return nil, ErrProfile
		}
	}
	if (rule.TTL != 0 || rule.FakeTTL != 0) && layout.IPv6 {
		return nil, ErrIPv4
	}
	return &Datagram{*rule, layout}, nil
}

// QUIC permits a standalone preamble or a delay only. AWG-specific
// fields, socket options and changes to real datagrams are incompatible.
func (s Selection) QUIC() (*Datagram, error) {
	d, err := s.Datagram(DatagramLayout{MinimumSize: 1})
	if err != nil || d == nil {
		return nil, ErrProfile
	}
	if d.Strip || d.DropJunk || d.DropSignatures || d.Spacing != 0 || d.Duplicate || d.PaddingMax > 0 ||
		d.TTL != 0 || d.FakeTTL != 0 || d.Session != nil || len(d.After) > 0 ||
		(d.Fake == "" && len(d.Before) == 0 && d.Delay == 0) {
		return nil, ErrProfile
	}
	for _, step := range d.Before {
		if step.Hops != 0 {
			return nil, ErrProfile
		}
	}
	return d, nil
}

// Output is provided by the protocol adapter. The peer is fixed by the
// caller. Lua cannot change it or send additional packets on its own.
type Output struct {
	Send     func([][]byte) error
	Received func() bool
	SetTTL   func(int) (restore func() error, err error)
}

type batch struct {
	before, after [][]byte
	pause         time.Duration
	duplicate     bool
}

func (d *Datagram) prepare(bufs [][]byte) (batch, error) {
	n := len(bufs) - 1
	if n < d.layout.Noise || len(bufs[n]) < d.layout.MinimumSize {
		return batch{}, errors.New("unexpected startup datagrams")
	}
	prefix, initial := bufs[:n], bufs[n]
	if !d.Junk && d.Resize == 0 && d.Extra == 0 && !d.Strip && d.Delay == 0 && !d.Duplicate && !d.DropJunk && !d.DropSignatures && d.Spacing == 0 {
		return batch{after: bufs}, nil
	}
	packet := initial
	increment := d.Extra
	if d.Junk {
		packet = prefix[n-1]
		increment = 64
	}
	if d.Resize < 0 {
		increment = d.layout.MinimumSize - len(packet)
	} else if d.Resize > 0 {
		increment = d.Resize - len(packet)
	}
	if !d.Junk && len(packet)+increment < d.layout.MinimumSize {
		return batch{}, ErrProfile
	}
	out, err := shape(packet, action{Increment: increment, Duplicate: d.Duplicate, DelayMS: d.Delay, Strip: d.Strip})
	if err != nil {
		return batch{}, err
	}
	b := batch{before: prefix, after: [][]byte{initial}, pause: out.Delay, duplicate: out.Duplicate}
	if out.Strip {
		b.before = nil
	}
	if d.DropJunk {
		b.before = prefix[:n-d.layout.Noise]
	}
	if d.DropSignatures {
		b.before = prefix[n-d.layout.Noise:]
	}
	if !d.Junk {
		b.after[0] = out.Packet
		return b, nil
	}
	// Never mutate slices owned by the protocol. Preserve the order of its
	// signature packets even when sending them after the pause.
	signatures := prefix[:n-d.layout.Noise]
	switch d.JunkOrder {
	case "late":
		b.before = [][]byte{out.Packet}
		b.after = append(append([][]byte(nil), signatures...), initial)
	case "clean":
		b.before = [][]byte{out.Packet}
	case "only":
		b.before = append(append([][]byte(nil), signatures...), out.Packet)
	case "first":
		b.before = append(append([][]byte(nil), signatures...), out.Packet)
		b.before = append(b.before, prefix[len(signatures):n-1]...)
	default:
		b.before = append(append([][]byte(nil), prefix[:n-1]...), out.Packet)
	}
	return b, nil
}

func wait(ctx context.Context, delay time.Duration) error {
	if delay == 0 {
		return ctx.Err()
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(delay):
		return nil
	}
}

func (d *Datagram) preamble(ctx context.Context, o Output) error {
	if d.Fake == "" {
		return nil
	}
	packets, err := coverPackets(d.Fake)
	if err != nil {
		return err
	}
	for i, packet := range packets {
		for range max(1, d.Repeats) {
			if err := ctx.Err(); err != nil {
				return err
			}
			if err := o.Send([][]byte{packet}); err != nil {
				return err
			}
		}
		if d.Repeats > 0 {
			continue
		}
		delay := 90 * time.Millisecond
		if i == len(packets)-1 {
			delay += 240 * time.Millisecond
		}
		if err := wait(ctx, delay); err != nil {
			return err
		}
	}
	return nil
}

// Start operates on one initiation supplied and identified by the adapter.
func (d *Datagram) Start(ctx context.Context, bufs [][]byte, o Output) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	b, err := d.prepare(bufs)
	if err != nil {
		return err
	}
	if err := runCover(ctx, o, d.Before); err != nil {
		return err
	}
	var restore func() error
	if ttl := max(d.TTL, d.FakeTTL); ttl > 0 {
		if o.SetTTL == nil {
			return ErrIPv4
		}
		value, err := profileTTL(ttl)
		if err != nil {
			return err
		}
		restore, err = o.SetTTL(value)
		if err != nil {
			return err
		}
	}
	err = d.preamble(ctx, o)
	if d.FakeTTL > 0 && restore != nil {
		if reset := restore(); reset != nil {
			return reset
		}
	}
	if err != nil {
		return err
	}
	if d.Spacing > 0 {
		for _, packet := range b.before {
			if err := o.Send([][]byte{packet}); err != nil {
				return err
			}
			if err := wait(ctx, time.Duration(d.Spacing)*time.Millisecond); err != nil {
				return err
			}
		}
	} else if len(b.before) > 0 {
		if err := o.Send(b.before); err != nil {
			return err
		}
	}
	if err := wait(ctx, b.pause); err != nil {
		return err
	}
	if b.duplicate {
		if err := o.Send(b.after); err != nil {
			return err
		}
		// Do not race a second handshake against an already responsive peer.
		if err := wait(ctx, 250*time.Millisecond); err != nil {
			return err
		}
		if o.Received != nil && o.Received() {
			return nil
		}
	}
	if err := o.Send(b.after); err != nil {
		return err
	}
	return runCover(ctx, o, d.After)
}
