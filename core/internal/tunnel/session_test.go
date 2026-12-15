package tunnel

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"github.com/TeamGDB/Caelo/core/internal/vless/vlesstest"
)

func TestStableCheckRequiresALiveSession(t *testing.T) {
	session := New()
	if _, err := session.CheckStable(time.Second); !errors.Is(err, ErrNotConnected) {
		t.Fatal("verified an absent session")
	}
}

func TestDisconnectCancelsLiveXHTTPCheck(t *testing.T) {
	server := vlesstest.Start(t, vlesstest.RealityXHTTP)
	s := New()
	if _, err := s.Connect(server.Link); err != nil {
		t.Fatal(err)
	}
	defer s.Disconnect()
	verifier, ok := s.dialer.(protocol.VerifiableTunnel)
	if !ok {
		t.Fatal("missing startup verifier")
	}
	started := make(chan struct{})
	result := make(chan bool, 1)
	go func() {
		result <- verifier.VerifyStartup(4*time.Second, func(ctx context.Context, _ protocol.ProxyDial) bool {
			close(started)
			<-ctx.Done()
			return true
		})
	}()
	<-started
	s.Disconnect()
	select {
	case ok := <-result:
		if ok {
			t.Fatal("accepted a stale response after disconnect")
		}
	case <-time.After(time.Second):
		t.Fatal("verification outlived its session")
	}
}

// The in-process tunnel carries a VLESS node the way it carries AmneziaWG:
// up, a request through it, and down.
func TestConnectsThroughAVLESSNode(t *testing.T) {
	server := vlesstest.Start(t, vlesstest.RealityXHTTP)
	session := New()
	info, err := session.Connect(server.Link)
	if err != nil {
		t.Fatal(err)
	}
	if info.Protocol != "VLESS" {
		t.Fatalf("info %+v", info)
	}
	if up, endpoint := session.Up(); !up || endpoint == "" {
		t.Fatal("not up")
	}
	result, err := session.Check(server.URL, 15*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	if result.Address != vlesstest.Body {
		t.Fatalf("got %q", result.Address)
	}
	session.Disconnect()
	if up, _ := session.Up(); up {
		t.Fatal("still up")
	}
	if _, err := session.Check(server.URL, time.Second); err != ErrNotConnected {
		t.Fatalf("after disconnect: %v", err)
	}
}
