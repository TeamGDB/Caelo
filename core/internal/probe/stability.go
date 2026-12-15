package probe

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync/atomic"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
)

const (
	stabilityRequests = 4
	stabilityInterval = 5 * time.Second
)

type stabilityCheck struct {
	interval time.Duration
	progress func(int)
	fresh    func(context.Context) error
}

// VerifyLive checks the proxy that already owns the system tunnel. Do not
// create another Xray here. Successful streams stay on its HTTP/2 pool.
func VerifyLive(ctx context.Context, dial func(context.Context, string, string) (net.Conn, error)) bool {
	return MeasureLive(ctx, dial) != nil
}

// MeasureLive also returns the first response for an in-process client,
// which can display its elapsed time without opening a fifth connection.
func MeasureLive(ctx context.Context, dial protocol.ProxyDial) *Result {
	target, _ := url.Parse("https://ifconfig.me/ip")
	return verifyLive(ctx, &http.Transport{DialContext: dial}, target, stabilityInterval)
}

func verifyLive(ctx context.Context, tr *http.Transport, target *url.URL, interval time.Duration) *Result {
	dial := tr.DialContext
	if dial == nil || target.Scheme != "https" {
		return nil
	}
	keepOneStream(tr)
	var roots *x509.CertPool
	if tr.TLSClientConfig != nil {
		roots = tr.TLSClientConfig.RootCAs
	}
	replies := 0
	check := &stabilityCheck{
		interval: interval,
		progress: func(n int) {
			replies = n
			diag.Verbosef("event=live_check replies=%d", n)
		},
		fresh: func(ctx context.Context) error { return freshStreams(ctx, dial, target, roots) },
	}
	result, err := runHTTP(ctx, Options{URL: target.String(), Timeout: 8 * time.Second}, check, tr, Result{}, latencySources{})
	if err != nil {
		reason := "request"
		if strings.Contains(err.Error(), "new proxy stream failed") {
			reason = "fresh_stream"
		} else if errors.Is(err, context.DeadlineExceeded) {
			reason = "timeout"
		}
		diag.Verbosef("event=live_check_failed replies=%d reason=%s", replies, reason)
		return nil
	}
	return result
}

// Multiplexed XHTTP can open both new streams on the original connection.
// The system VPN starts a separate Xray with an empty pool. Reproduce that
// boundary using the same profile, without creating an interface.
func coldXHTTPStreams(ctx context.Context, node protocol.Config, target *url.URL, roots *x509.CertPool) error {
	pinned, _, err := node.Pin(ctx)
	if err != nil {
		return fmt.Errorf("new proxy stream failed: %w", err)
	}
	cold, err := pinned.Dial()
	if err != nil {
		return fmt.Errorf("new proxy stream failed: %w", err)
	}
	defer cold.Close()
	return freshStreams(ctx, cold.DialContext, target, roots)
}

// Two concurrent TLS handshakes after the four warm HTTP checks. No extra
// HTTP bodies or direct fallback. A lazy proxy dial alone proves nothing.
func freshStreams(ctx context.Context, dial func(context.Context, string, string) (net.Conn, error), target *url.URL, roots *x509.CertPool) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	port := target.Port()
	if port == "" {
		port = "443"
	}
	addr := net.JoinHostPort(target.Hostname(), port)
	check := func() error {
		conn, err := dial(ctx, "tcp", addr)
		if err != nil {
			return err
		}
		defer conn.Close()
		stop := context.AfterFunc(ctx, func() { _ = conn.Close() })
		defer stop()
		if deadline, ok := ctx.Deadline(); ok {
			_ = conn.SetDeadline(deadline)
		}
		secured := tls.Client(conn, &tls.Config{ServerName: target.Hostname(), RootCAs: roots, MinVersion: tls.VersionTLS12})
		return secured.HandshakeContext(ctx)
	}
	const count = 2
	results := make(chan error, count)
	for range count {
		go func() { results <- check() }()
	}
	var cause error
	for range count {
		if err := <-results; err != nil && cause == nil {
			cause = fmt.Errorf("new proxy stream failed: %w", err)
			cancel()
		}
	}
	return cause
}

// RunStable keeps one stream open for the entire HTTP series. A timeout
// before the first reply costs exactly as much as an ordinary failed probe.
func RunStable(ctx context.Context, config string, opts Options, progress func(int)) (*Result, error) {
	if opts.URL != "" {
		u, err := url.Parse(opts.URL)
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil {
			return nil, errors.New("stability checks require an HTTPS URL")
		}
	}
	return run(ctx, config, opts, &stabilityCheck{interval: stabilityInterval, progress: progress})
}

// WireGuard keeps its UDP peer across inner HTTP requests. Stream proxies
// open another connection to the peer on each HTTP redial.
func keepOneStream(transport *http.Transport) {
	dial := transport.DialContext
	var opened atomic.Bool
	transport.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if opened.Swap(true) {
			return nil, errors.New("probe stream closed during stability check")
		}
		return dial(ctx, network, address)
	}
}

func (s *stabilityCheck) confirm(ctx context.Context, client *http.Client, opts Options, status, body string) (time.Duration, error) {
	var warm time.Duration
	for n := 1; n <= stabilityRequests; n++ {
		if n > 1 {
			select {
			case <-ctx.Done():
				return 0, ctx.Err()
			case <-time.After(s.interval):
			}
			attempt, cancel := context.WithTimeout(ctx, min(opts.Timeout, stabilityInterval))
			var err error
			status, body, warm, err = fetch(attempt, client, opts.URL)
			cancel()
			if err != nil {
				return 0, err
			}
		}
		if err := ctx.Err(); err != nil {
			return 0, err
		}
		if !strings.HasPrefix(status, "2") || body == "" {
			return 0, errors.New("stability check failed to carry traffic")
		}
		if n == stabilityRequests && s.fresh != nil {
			step, cancel := context.WithTimeout(ctx, min(opts.Timeout, stabilityInterval))
			err := s.fresh(step)
			cancel()
			if err != nil {
				return 0, err
			}
			if err := ctx.Err(); err != nil {
				return 0, err
			}
		}
		if s.progress != nil {
			s.progress(n)
		}
	}
	return warm, nil
}
