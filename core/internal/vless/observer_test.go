package vless

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/protocol"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet"
)

func TestPeerObserverCountsFirstIOAndReleases(t *testing.T) {
	counters := newPeerCounters()
	defer counters.release()
	observer := PeerObserver{ObserverId: counters.id}
	dialer := &internet.MaskDialer{DialTCP: func(context.Context, xnet.Destination) (net.Conn, error) {
		t.Fatal("наблюдатель открыл второй сокет")
		return nil, io.EOF
	}}
	left, right := net.Pipe()
	defer right.Close()
	_ = right.SetDeadline(time.Now().Add(2 * time.Second))
	wrapped, err := observer.WrapConnClient(t.Context(), left, &xnet.Destination{}, dialer)
	if err != nil {
		t.Fatal(err)
	}
	defer wrapped.Close()
	_ = wrapped.SetDeadline(time.Now().Add(2 * time.Second))
	go func() { _, _ = io.Copy(right, right) }()
	for range 3 {
		if _, err = wrapped.Write([]byte("ping")); err != nil {
			t.Fatal(err)
		}
		var data [4]byte
		if _, err = io.ReadFull(wrapped, data[:]); err != nil || string(data[:]) != "ping" {
			t.Fatal("payload changed", err)
		}
	}
	m := map[string]uint64{}
	counters.snapshot(m)
	if m["peer_tcp_connected"] != 1 ||
		m["peer_first_write"] != 1 || m["peer_first_read"] != 1 ||
		m["peer_tx_bytes"] != 12 || m["peer_rx_bytes"] != 12 {
		t.Fatalf("counters %v", m)
	}
	counters.release()
	if passthrough, err := observer.WrapConnClient(t.Context(), left, nil, dialer); err != nil || passthrough != left {
		t.Fatal("после остановки диагностики соединение должно остаться прежним", err)
	}
	if _, loaded := observers.Load(counters.id); loaded {
		t.Fatal("per-tunnel observer leaked")
	}
}

func TestPeerLifetimeSeparatesReadEndFromLocalClose(t *testing.T) {
	counters := newPeerCounters()
	defer counters.release()
	l, r := net.Pipe()
	conn := &observedConn{Conn: l, c: counters}
	go func() {
		_, _ = r.Write([]byte{1})
		r.Close()
	}()
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(time.Second))
	var b [1]byte
	if _, err := conn.Read(b[:]); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if _, err := conn.Read(b[:]); !errors.Is(err, io.EOF) {
			t.Fatal(err)
		}
	}
	if _, err := conn.Write(b[:]); err == nil {
		t.Fatal("write to closed peer succeeded")
	}
	conn.Close()
	conn.Close()
	l, r = net.Pipe()
	defer r.Close()
	local := &observedConn{Conn: l, c: counters}
	local.Close()
	_, _ = local.Read(b[:])
	_, _ = local.Write(b[:])
	m := map[string]uint64{}
	counters.snapshot(m)
	if m["peer_eof"] != 1 || m["peer_io_errors"] != 1 || m["peer_closed"] != 2 || m["peer_rx_bytes"] != 1 {
		t.Fatal(m)
	}
}

func TestStartupProofTriesPickerFirstAndBoundsFallback(t *testing.T) {
	for _, success := range []int{1, 2, 0} {
		ctx, cancel := context.WithTimeout(t.Context(), 12*time.Second)
		end, _ := ctx.Deadline()
		n := 0
		ok := confirmStartup(ctx, func(attempt context.Context, target string) protocol.PathCheck {
			n++
			deadline, _ := attempt.Deadline()
			if n == 1 && (target != "https://ifconfig.me/ip" || !deadline.Before(end)) {
				t.Fatal("startup did not reserve time for the IP check")
			}
			if n == 2 && (target != checkURL || !deadline.Equal(end)) {
				t.Fatal("fallback deadline or address changed")
			}
			if n == success {
				return protocol.PathCheck{Stage: "complete", Result: "ok", HTTP: 200}
			}
			return protocol.PathCheck{Stage: "body", Result: "closed", HTTP: 200}
		})
		cancel()
		if ok != (success != 0) || n != 2 && !(success == 1 && n == 1) {
			t.Fatal("incomplete or duplicate startup proof", success, ok, n)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	calls := 0
	if confirmStartup(ctx, func(context.Context, string) protocol.PathCheck {
		calls++
		cancel()
		return protocol.PathCheck{Result: "timeout"}
	}) || calls != 1 {
		t.Fatal("cancelled startup issued a fallback")
	}
}

func TestProxyCheckRequiresCompleteSuccessfulHTTPS(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/ok":
			fmt.Fprint(w, "ok")
		case "/empty":
			w.WriteHeader(204)
		case "/redirect":
			http.Redirect(w, r, "/ok", http.StatusFound)
		case "/short":
			w.Header().Set("Content-Length", "20")
			fmt.Fprint(w, "hi")
		default:
			w.WriteHeader(500)
		}
	}))
	defer server.Close()
	roots := server.Client().Transport.(*http.Transport).TLSClientConfig
	dialer := &net.Dialer{}
	for _, tc := range []struct{ path, want string }{
		{"ok", "ok"}, {"empty", "invalid_body"}, {"redirect", "http_status"}, {"bad", "http_status"}, {"short", "closed"},
	} {
		got := checkProxyHTTPS(t.Context(), dialer.DialContext, server.URL+"/"+tc.path, roots)
		if got.Result != tc.want {
			t.Fatal(tc.path, got)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if got := checkProxyHTTPS(ctx, dialer.DialContext, server.URL+"/ok", &tls.Config{}); got.Result != "cancelled" {
		t.Fatal(got)
	}
}
