package main

import (
	"context"
	"errors"
	"net"
	"strings"
	"syscall"
	"testing"
	"testing/synctest"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
)

func TestPanelCanWaitWithoutStoppingVPN(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		tries := 0
		start := time.Now()
		_, err := listenPanel(t.Context(), func() (net.Listener, error) {
			tries++
			if tries < 9 {
				return nil, &net.OpError{Op: "listen", Err: syscall.EADDRINUSE}
			}
			return nil, syscall.EACCES
		})
		if !errors.Is(err, syscall.EACCES) || tries != 9 || time.Since(start) > 14*time.Second {
			t.Fatal(err, tries)
		}
		ctx, cancel := context.WithCancel(t.Context())
		cancel()
		_, err = listenPanel(ctx, func() (net.Listener, error) { return nil, syscall.EADDRINUSE })
		if !errors.Is(err, context.Canceled) {
			t.Fatal(err)
		}
	})
}

func TestGatewayResolver(t *testing.T) {
	server := awgtest.Start(t, awgtest.Options{})
	raw := strings.Replace(server.ClientConfig, "[Interface]", "[Interface]\nDNS = 192.0.2.53", 1)
	if addr := tunnelResolver(raw); addr.String() != "192.0.2.53" {
		t.Fatal(addr)
	}
	if addr := tunnelResolver(""); addr.String() != "1.1.1.1" {
		t.Fatal(addr)
	}
}
