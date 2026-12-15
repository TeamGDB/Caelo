package vless

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptrace"
	"sync/atomic"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
)

// Start with the same HTTPS request as the picker. Reserve part of the
// original startup deadline for an independent destination without DNS.
// Downlink bytes from unrelated flows cannot confirm either request.
func confirmStartup(ctx context.Context, check func(context.Context, string) protocol.PathCheck) bool {
	deadline, bounded := ctx.Deadline()
	if !bounded {
		deadline = time.Now().Add(12 * time.Second)
	}
	for i, target := range []string{"https://ifconfig.me/ip", checkURL} {
		if ctx.Err() != nil {
			break
		}
		end := deadline
		if i == 0 {
			end = end.Add(-time.Until(deadline) / 3)
		}
		attempt, cancel := context.WithDeadline(ctx, end)
		result := check(attempt, target)
		ok := result.Result == "ok" && attempt.Err() == nil
		cancel()
		diag.Verbosef("event=proxy_proof source=startup attempt=%d stage=%s result=%s http=%d ms=%d", i+1, result.Stage, result.Result, result.HTTP, result.Elapsed)
		if ok {
			return true
		}
	}
	return false
}

// CheckProxyPath runs a fresh HTTPS exchange through this exact instance,
// without using the device's TUN input. The check is explicitly requested
// after a failed system check and has no path to a plain system dialer.
func (in *instance) CheckProxyPath(ctx context.Context) protocol.PathCheck {
	return checkProxyHTTPS(ctx, in.Dial, checkURL, nil)
}

func checkProxyHTTPS(ctx context.Context, dial func(context.Context, string, string) (net.Conn, error), target string, tlsConfig *tls.Config) (out protocol.PathCheck) {
	start := time.Now()
	defer func() { out.Elapsed = time.Since(start).Milliseconds() }()
	tr := &http.Transport{DialContext: dial, DisableKeepAlives: true, TLSClientConfig: tlsConfig}
	defer tr.CloseIdleConnections()
	client := &http.Client{Transport: tr, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	var phase atomic.Int32
	trace := &httptrace.ClientTrace{
		TLSHandshakeStart: func() { phase.Store(1) },
		TLSHandshakeDone: func(_ tls.ConnectionState, err error) {
			if err == nil {
				phase.Store(2)
			}
		},
	}
	req, err := http.NewRequestWithContext(httptrace.WithClientTrace(ctx, trace), http.MethodGet, target, nil)
	if err != nil {
		return protocol.PathCheck{Stage: "request", Result: "invalid"}
	}
	resp, err := client.Do(req)
	out.Stage = []string{"dispatch", "tls", "http"}[phase.Load()]
	if err == nil {
		defer resp.Body.Close()
		out.HTTP = resp.StatusCode
		if out.HTTP < 200 || out.HTTP >= 300 {
			out.Result = "http_status"
			return
		}
		out.Stage = "body"
		var n int64
		n, err = io.Copy(io.Discard, io.LimitReader(resp.Body, 4097))
		if err == nil {
			if n == 0 || n > 4096 {
				out.Result = "invalid_body"
				return
			}
			out.Stage, out.Result = "complete", "ok"
			return
		}
	}
	var ne net.Error
	switch {
	case errors.Is(err, context.Canceled):
		out.Result = "cancelled"
	case errors.Is(err, context.DeadlineExceeded) || errors.As(err, &ne) && ne.Timeout():
		out.Result = "timeout"
	case errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF):
		out.Result = "closed"
	default:
		out.Result = "failed"
	}
	return
}
