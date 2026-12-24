package probe

import (
	"context"
	"io"
	"net/http"
	"testing"
)

type downloadTransport func(*http.Request) (*http.Response, error)

func (fn downloadTransport) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

type bytesSent struct {
	read   int64
	closed bool
}

func (b *bytesSent) Read(p []byte) (int, error) { b.read += int64(len(p)); return len(p), nil }
func (b *bytesSent) Close() error               { b.closed = true; return nil }
func TestDownload(t *testing.T) {
	for _, test := range []struct {
		name             string
		status           int
		declared, actual int64
		ok               bool
	}{
		{"success", 200, DownloadSize, DownloadSize, true}, {"redirect", 302, DownloadSize, 0, false},
		{"truncated", 200, DownloadSize, 123, false}, {"large", 200, DownloadSize, DownloadSize * 10, false},
		{"unknown", 200, -1, DownloadSize, false}, {"error", 500, 100, 100, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			b := &bytesSent{}
			tr := downloadTransport(func(r *http.Request) (*http.Response, error) {
				if r.URL.String() != downloadURL || r.Header.Get("Authorization") != "" || r.Header.Get("Accept-Encoding") != "identity" {
					t.Fatal("неожиданный запрос")
				}
				body := struct {
					io.Reader
					io.Closer
				}{io.LimitReader(b, test.actual), b}
				return &http.Response{StatusCode: test.status, ContentLength: test.declared, Body: body}, nil
			})
			n, err := download(t.Context(), tr)
			if (err == nil) != test.ok || (n > 0) != test.ok || !b.closed || b.read > DownloadSize+1 {
				t.Fatal(n, err, b)
			}
		})
	}
	if _, err := DownloadVia(t.Context(), nil); err == nil {
		t.Fatal("нужен туннель")
	}
	c, cancel := context.WithCancel(t.Context())
	cancel()
	if _, err := Download(c, ""); err != context.Canceled {
		t.Fatal(err)
	}
}
