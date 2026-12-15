package zapret2

import (
	"context"
	"errors"
	"time"
)

// Stages in a local program operate on bundled, expendable samples only.
// No address or application data is accepted from a stage.
type coverStep struct {
	Sample string
	Size   int
	Digits int
	Count  int
	Hops   int
	Pause  int
}

type sessionRule struct {
	IdleSeconds     int
	IntervalSeconds int
	Steps           []coverStep
}

func knownSample(sample string) bool {
	switch sample {
	case "default", "dtls", "quic", "dht", "stun", "ntp":
		return true
	}
	return false
}

func validSteps(steps []coverStep) bool {
	if len(steps) > 4 {
		return false
	}
	budget := 0
	for _, s := range steps {
		if !knownSample(s.Sample) || (s.Size != 0 && (s.Size < 8 || s.Size > 1600)) ||
			s.Count < 0 || s.Count > 5 || s.Hops < 0 || s.Hops > 255 ||
			s.Pause < 0 || s.Pause > 500 || s.Digits < 0 || s.Digits > 32 ||
			(s.Digits > 0 && s.Sample != "dht") {
			return false
		}
		budget += s.Pause
	}
	return budget <= 1000
}

func (s *strategy) valid() bool {
	if s.PaddingMax < 0 || s.PaddingMax > 255 || (s.Fake != "" && !knownSample(s.Fake)) || s.Repeats < 0 || s.Repeats > 20 ||
		s.TTL < 0 || s.TTL > 255 || s.FakeTTL < 0 || s.FakeTTL > 255 ||
		(s.FakeTTL > 0 && (s.TTL > 0 || s.Fake == "")) ||
		s.Spacing < 0 || s.Spacing > 50 || s.Delay < 0 || s.Delay > 1000 ||
		s.Resize < -1 || s.Resize > 1600 || s.Extra < 0 || s.Extra > 1600 ||
		!validSteps(s.Before) || !validSteps(s.After) {
		return false
	}
	if s.JunkOrder != "" && !s.Junk {
		return false
	}
	switch s.JunkOrder {
	case "", "first", "only", "late", "clean":
	default:
		return false
	}
	if (s.DropJunk || s.DropSignatures) && (s.Junk || s.Strip || s.DropJunk && s.DropSignatures) {
		return false
	}
	if r := s.Session; r != nil {
		if (r.IdleSeconds == 0) == (r.IntervalSeconds == 0) || min(r.IdleSeconds, r.IntervalSeconds) < 0 ||
			max(r.IdleSeconds, r.IntervalSeconds) < 5 || max(r.IdleSeconds, r.IntervalSeconds) > 3600 ||
			len(r.Steps) != 1 || !validSteps(r.Steps) || r.Steps[0].Count > 1 || r.Steps[0].Pause > 50 {
			return false
		}
	}
	return true
}

func runCover(ctx context.Context, out Output, steps []coverStep) error {
	for _, step := range steps {
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := step.emit(ctx, out); err != nil {
			return err
		}
		if err := wait(ctx, time.Duration(step.Pause)*time.Millisecond); err != nil {
			return err
		}
	}
	return nil
}

func (s coverStep) emit(ctx context.Context, out Output) (err error) {
	digits := s.Digits
	if digits == 0 {
		digits = 3
	}
	packets, err := samplePackets(s.Sample, digits)
	if err != nil {
		return err
	}
	if s.Hops != 0 {
		if out.SetTTL == nil {
			return ErrProfile
		}
		value, err := profileTTL(s.Hops)
		if err != nil {
			return err
		}
		reset, err := out.SetTTL(value)
		if err != nil {
			return err
		}
		if reset == nil {
			return ErrProfile
		}
		defer func() { err = errors.Join(err, reset()) }()
	}
	for _, p := range packets {
		if s.Size > 0 && len(p) != s.Size {
			shaped, err := shape(p, action{Increment: s.Size - len(p)})
			if err != nil {
				return err
			}
			p = shaped.Packet
		}
		for range max(1, s.Count) {
			if err := ctx.Err(); err != nil {
				return err
			}
			if err := out.Send([][]byte{p}); err != nil {
				return err
			}
		}
	}
	return nil
}

// DatagramSession is owned by a single socket. Its caller serializes Send.
// The clock advances only on real outgoing traffic. There is no worker
// sending packets while the app is idle or after a tunnel has closed.
type DatagramSession struct {
	lastWrite time.Time
	lastCover time.Time
}

func (d *Datagram) HasSessionActions() bool { return d.Session != nil }

func (s *DatagramSession) Send(ctx context.Context, now time.Time, plan *Datagram, initiation bool, bufs [][]byte, out Output) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if initiation {
		if err := plan.Start(ctx, bufs, out); err != nil {
			return err
		}
		s.lastWrite, s.lastCover = now, now
		return nil
	}
	if r := plan.Session; r != nil && !s.lastWrite.IsZero() && len(bufs) > 0 {
		idle := r.IdleSeconds > 0 && now.Sub(s.lastWrite) >= time.Duration(r.IdleSeconds)*time.Second
		due := r.IntervalSeconds > 0 && now.Sub(s.lastCover) >= time.Duration(r.IntervalSeconds)*time.Second
		if idle || due {
			if err := runCover(ctx, out, r.Steps); err != nil {
				return err
			}
			s.lastCover = now
		}
	}
	if err := out.Send(bufs); err != nil {
		return err
	}
	s.lastWrite = now
	return nil
}
