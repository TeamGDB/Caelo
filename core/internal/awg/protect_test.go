package awg

import (
	"testing"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

type testSockets struct {
	conn.Bind
	opened int
	closed int
}

func (s *testSockets) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	s.opened++
	return make([]conn.ReceiveFunc, 2), port, nil
}
func (s *testSockets) Close() error                      { s.closed++; return nil }
func (s *testSockets) PeekLookAtSocketFd4() (int, error) { return 11, nil }
func (s *testSockets) PeekLookAtSocketFd6() (int, error) { return 12, nil }

func TestProtectEveryOpenBeforeHandshake(t *testing.T) {
	raw := &testSockets{}
	seen := map[int]int{}
	b := &protectedBind{Bind: raw, protect: func(fd int) bool { seen[fd]++; return true }}
	for range 2 {
		fns, port, err := b.Open(1234)
		if err != nil || port != 1234 || len(fns) != 2 {
			t.Fatal(err)
		}
		_ = b.Close()
	}
	if raw.opened != 2 || seen[11] != 2 || seen[12] != 2 {
		t.Fatal(seen)
	}
	b.protect = func(fd int) bool { return fd == 11 }
	if fns, _, err := b.Open(0); err == nil || len(fns) > 0 || raw.closed != 3 {
		t.Fatal("unprotected IPv6 bind not closed")
	}
}
