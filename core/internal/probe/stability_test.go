package probe

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"github.com/TeamGDB/Caelo/core/internal/vless/vlesstest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

func TestStabilityOverOneMaskedTunnel(t *testing.T) {
	for _, name := range []string{"awg", "vision", "xhttp"} {
		t.Run(name, func(t *testing.T) {
			var raw, target string
			switch name {
			case "awg":
				s := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
				raw, target = s.ClientConfig, s.URL
				t.Cleanup(func() {
					if s.Requests() != stabilityRequests {
						t.Errorf("got %d requests", s.Requests())
					}
				})
			default:
				variant := vlesstest.RealityVision
				if name == "xhttp" {
					variant = vlesstest.RealityXHTTP
				}
				s := vlesstest.Start(t, variant)
				raw, target = s.Link, s.URL
			}
			choice := zapret2.Selection{UDP: zapret2.DefaultUDP, TCP: zapret2.DefaultTCP}
			var events []int
			result, err := run(t.Context(), choice.Wrap(raw), Options{
				URL: target, Timeout: 8 * time.Second, MeasureLatency: true,
				LatencyTarget: awgtest.FarAddress.String() + ":80",
			}, &stabilityCheck{interval: 15 * time.Millisecond, progress: func(count int) { events = append(events, count) }})
			if err != nil {
				t.Fatalf("after %d successful requests: %v", len(events), err)
			}
			if !slices.Equal(events, []int{1, 2, 3, 4}) || result.StabilityChecks != 4 ||
				result.LatencyMs == nil || result.Status != "200 OK" {
				t.Fatal("incomplete confirmation", events)
			}
		})
	}
}

func TestStabilityRefusesShortLivedTraffic(t *testing.T) {
	for _, tc := range []struct {
		name string
		want int
	}{
		{"initial-rejection", 0}, {"redirect", 1}, {"empty", 1}, {"hang", 1},
		{"truncated", 1}, {"late-failure", 3}, {"lost-stream", 1}, {"cancel", 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var requests atomic.Int32
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				n := requests.Add(1)
				if n == 1 && tc.name == "lost-stream" {
					w.Header().Set("Connection", "close")
				}
				if n == int32(tc.want+1) {
					switch tc.name {
					case "initial-rejection", "late-failure":
						http.Error(w, "unavailable", http.StatusServiceUnavailable)
						return
					case "redirect":
						http.Redirect(w, r, "/other", http.StatusFound)
						return
					case "empty":
						w.WriteHeader(http.StatusNoContent)
						return
					case "hang":
						<-r.Context().Done()
						return
					case "truncated":
						w.Header().Set("Content-Length", "500")
					}
				}
				_, _ = w.Write([]byte("ok"))
			}))
			defer server.Close()
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			transport := server.Client().Transport.(*http.Transport).Clone()
			transport.DialContext = (&net.Dialer{}).DialContext
			keepOneStream(transport)
			check := &stabilityCheck{interval: time.Millisecond}
			if tc.name == "cancel" {
				check.interval = time.Minute
			}
			var seen int
			check.progress = func(n int) {
				seen = n
				if tc.name == "cancel" {
					cancel()
				}
			}
			result, err := runHTTP(ctx, Options{URL: server.URL, Timeout: time.Second}, check, transport, Result{}, latencySources{})
			if err == nil || result != nil || seen != tc.want {
				t.Fatalf("seen %d, want %d, err=%v", seen, tc.want, err)
			}
			if tc.name == "cancel" && !errors.Is(err, context.Canceled) {
				t.Fatal(err)
			}
			if tc.name == "lost-stream" && requests.Load() != 1 {
				t.Fatal("silently redialled")
			}
		})
	}
}

func TestStabilityWindowOutlivesInitialDeadline(t *testing.T) {
	if testing.Short() {
		t.Skip("real-time stability interval")
	}
	t.Parallel()
	var count atomic.Int32
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		count.Add(1)
		_, _ = w.Write([]byte("ok"))
	}))
	defer server.Close()
	transport := server.Client().Transport.(*http.Transport).Clone()
	transport.DialContext = (&net.Dialer{}).DialContext
	keepOneStream(transport)
	start := time.Now()
	result, err := runHTTP(t.Context(), Options{URL: server.URL, Timeout: 2 * time.Second},
		&stabilityCheck{interval: stabilityInterval}, transport, Result{}, latencySources{})
	if err != nil {
		t.Fatal(err)
	}
	if count.Load() != 4 || result.StabilityChecks != 4 || time.Since(start) < 15*time.Second || result.Elapsed >= 2*time.Second {
		t.Fatalf("count=%d, cold=%v, total=%v", count.Load(), result.Elapsed, time.Since(start))
	}
}

func TestRunStableRefusesPlainHTTP(t *testing.T) {
	if _, err := RunStable(t.Context(), "invalid", Options{URL: "http://example.invalid"}, nil); err == nil || err.Error() != "stability checks require an HTTPS URL" {
		t.Fatal(err)
	}
}

func TestLiveXHTTPProofKeepsTheWorkingProxy(t *testing.T) {
	var requests atomic.Int32
	exit := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		requests.Add(1)
		_, _ = w.Write([]byte("ok"))
	}))
	defer exit.Close()
	target, err := url.Parse(exit.URL)
	if err != nil {
		t.Fatal(err)
	}
	server := vlesstest.Start(t, vlesstest.RealityXHTTP)
	node, err := protocol.Parse(zapret2.Selection{TCP: "tcp-split"}.Wrap(server.Link))
	if err != nil {
		t.Fatal(err)
	}
	active, err := node.Dial()
	if err != nil {
		t.Fatal(err)
	}
	defer active.Close()
	for _, block := range []bool{false, true} {
		tlsTransport := exit.Client().Transport.(*http.Transport).Clone()
		var count atomic.Int32
		requests.Store(0)
		tlsTransport.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
			if count.Add(1) > 1 && block {
				return nil, errors.New("no new streams")
			}
			return active.DialContext(ctx, network, addr)
		}
		ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
		report := verifyLive(ctx, tlsTransport, target, 5*time.Millisecond)
		ok := report != nil
		if ok && (report.StabilityChecks != stabilityRequests || report.Body != "ok") {
			t.Fatal("incomplete live verification")
		}
		cancel()
		if ok == block || requests.Load() != 4 || count.Load() != 3 {
			t.Fatal("live verification", ok, "requests", requests.Load(), "streams", count.Load())
		}
	}
	// The verifier does not own the active tunnel.
	tr := exit.Client().Transport.(*http.Transport).Clone()
	tr.DialContext = active.DialContext
	defer tr.CloseIdleConnections()
	if _, body, _, err := fetch(t.Context(), &http.Client{Transport: tr, Timeout: 5 * time.Second}, exit.URL); err != nil || body != "ok" {
		t.Fatal("lost the live transport after verifying", err)
	}
}

func TestNewXHTTPInstanceCarriesBothStreams(t *testing.T) {
	exit := httptest.NewTLSServer(http.NotFoundHandler())
	defer exit.Close()
	target, err := url.Parse(exit.URL)
	if err != nil {
		t.Fatal(err)
	}
	roots := exit.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs
	server := vlesstest.Start(t, vlesstest.RealityXHTTP)
	for _, id := range []string{"tcp-sni-boundaries", "tcp-xhttp-share"} {
		t.Run(id, func(t *testing.T) {
			node, err := protocol.Parse(zapret2.Selection{TCP: id}.Wrap(server.Link))
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
			defer cancel()
			if err := coldXHTTPStreams(ctx, node, target, roots); err != nil {
				t.Fatal(err)
			}
			if err := coldXHTTPStreams(ctx, node, target, nil); err == nil {
				t.Fatal("cold connection trusted the unsigned test exit")
			}
		})
	}
}

func TestNewStreamsMustWorkBeforeFinalProgress(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok")) }))
	defer server.Close()
	target, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	base := server.Client().Transport.(*http.Transport)
	for _, blocked := range []bool{false, true} {
		var count atomic.Int32
		dial := func(ctx context.Context, network, addr string) (net.Conn, error) {
			n := count.Add(1)
			if blocked && n == 2 {
				return nil, errors.New("new stream unavailable")
			}
			return (&net.Dialer{}).DialContext(ctx, network, addr)
		}
		seen := 0
		check := &stabilityCheck{
			interval: time.Millisecond,
			progress: func(n int) { seen = n },
			fresh:    func(ctx context.Context) error { return freshStreams(ctx, dial, target, base.TLSClientConfig.RootCAs) },
		}
		tr := base.Clone()
		tr.DialContext = (&net.Dialer{}).DialContext
		keepOneStream(tr)
		result, err := runHTTP(t.Context(), Options{URL: server.URL, Timeout: 2 * time.Second}, check, tr, Result{}, latencySources{})
		if count.Load() != 2 {
			t.Fatal("did not open two additional streams")
		}
		if blocked {
			if err == nil || result != nil || seen != 3 || !strings.Contains(err.Error(), "new proxy stream failed") {
				t.Fatal("accepted a stale stream", err, seen)
			}
		} else if err != nil || result == nil || result.StabilityChecks != 4 || seen != 4 {
			t.Fatal("rejected healthy connections", err)
		}
	}
}
