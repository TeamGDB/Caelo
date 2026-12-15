package main

import (
	"encoding/json"
	"errors"
	"io"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/probe"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

// Trial output deliberately excludes the node, credentials, URL and response
// body. A device can time out before or after a successful AWG handshake.
type trialResult struct {
	Profile     string `json:"profile"`
	Sent        int64  `json:"udp_sent"`
	Received    int64  `json:"udp_received"`
	Handshake   bool   `json:"handshake"`
	HTTP        int    `json:"http,omitempty"`
	Elapsed     int64  `json:"elapsed_ms"`
	Initiation  int64  `json:"initial_bytes,omitempty"`
	Largest     int64  `json:"max_udp_bytes,omitempty"`
	FirstReply  int64  `json:"first_udp_ms,omitempty"`
	HandshakeMS int64  `json:"handshake_ms,omitempty"`
	ReusedPort  bool   `json:"reused_port,omitempty"`
	localPort   uint16
}

func trialFrom(input io.Reader, output io.Writer, profile, target string, timeout time.Duration, pair string) error {
	const limit = 256 << 10
	raw, err := io.ReadAll(io.LimitReader(input, limit+1))
	if err != nil || len(raw) > limit {
		return errors.New("cannot read node configuration (limit 256 KiB)")
	}
	text := strings.TrimPrefix(string(raw), "\ufeff")
	u, err := url.Parse(target)
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil {
		return errors.New("trial requires an HTTPS URL")
	}
	return compare(output, text, profile, target, timeout, pair)
}

// Change one variable at a time. Reuse the port chosen by the OS, without
// exposing the port in the report or accepting port numbers from input.
func compare(output io.Writer, text, profile, target string, timeout time.Duration, pair string) error {
	if strings.HasPrefix(text, "caelo-mask/") || strings.HasPrefix(text, zapret2.LegacyPrefix) {
		return errors.New("expected an unmodified configuration")
	}
	_, registered := protocol.Find(text)
	if registered {
		if pair != "" {
			return errors.New("port pairing requires AmneziaWG")
		}
		selected, err := zapret2.ForTrial(profile, true)
		if profile == "app" {
			// XHTTP over HTTP/3 uses the first compatible UDP preamble.
			selected.UDP = "dtls"
		} else if err != nil {
			selected, err = zapret2.ForTrial(profile, false)
		}
		if err != nil {
			return err
		}
		node, err := protocol.Parse(selected.Wrap(text))
		if err != nil || (profile != "baseline" && node.Describe().MaskProfile == "") {
			return errors.New("unsupported node or stream profile")
		}
		return streamTrial(output, selected.Wrap(text), profile, node.Describe().Variant, target, timeout)
	}
	selected, err := zapret2.ForTrial(profile, false)
	if err != nil {
		return err
	}
	// Reject incompatible profiles before sending even the baseline.
	cfg, err := awg.Parse(selected.Wrap(text))
	if errors.Is(err, zapret2.ErrNoNoise) || errors.Is(err, zapret2.ErrNoTrailers) || errors.Is(err, zapret2.ErrIPv4) {
		return err
	}
	if err != nil || cfg.Peer.Endpoint == "" {
		return errors.New("invalid AWG configuration or profile")
	}
	if profile == "baseline" && pair != "" {
		return errors.New("comparison requires a non-baseline profile")
	}
	order := []string{profile}
	switch pair {
	case "baseline-first":
		order = []string{"baseline", profile}
	case "profile-first":
		order = append(order, "baseline")
	case "":
	default:
		return errors.New("unknown comparison order")
	}
	var port uint16
	var trialErr error
	for i, name := range order {
		if i > 0 {
			time.Sleep(time.Second)
		}
		raw := text
		if name != "baseline" {
			raw = selected.Wrap(text)
		}
		result, err := trialOnPort(raw, name, target, timeout, port)
		if result == nil {
			return err
		}
		if writeErr := json.NewEncoder(output).Encode(result); writeErr != nil {
			return writeErr
		}
		if result.localPort == 0 || result.Sent == 0 {
			return errors.New("trial did not open and send on the requested socket")
		}
		port = result.localPort
		if name == profile {
			trialErr = err
		}
	}
	return trialErr
}

func streamTrial(output io.Writer, text, profile, variant, target string, timeout time.Duration) error {
	start := time.Now()
	reply, err := probe.Run(text, probe.Options{URL: target, Timeout: timeout, NoRedirect: true})
	code := 0
	if err == nil {
		status, _, _ := strings.Cut(reply.Status, " ")
		code, _ = strconv.Atoi(status)
	}
	if writeErr := json.NewEncoder(output).Encode(map[string]any{"profile": profile, "variant": variant, "http": code, "elapsed_ms": time.Since(start).Milliseconds()}); writeErr != nil {
		return writeErr
	}
	if code < 200 || code >= 300 {
		return errors.New("request through stream failed")
	}
	return nil
}

func trialOnPort(text, profile, target string, timeout time.Duration, port uint16) (*trialResult, error) {
	result := &trialResult{Profile: profile}
	start := time.Now()
	b := &coverBind{Bind: conn.NewDefaultBind(), start: start, requestPort: port}
	reply, err := probe.Run(text, probe.Options{
		AWGBind: b,
		URL:     target,
		Timeout: timeout,
		OnHandshake: func(elapsed time.Duration) {
			result.Handshake = true
			result.HandshakeMS = max(1, elapsed.Milliseconds())
		},
	})
	result.Elapsed = time.Since(start).Milliseconds()
	result.Sent = b.sent.Load()
	result.Received = b.received.Load()
	result.localPort = uint16(b.localPort.Load())
	result.ReusedPort = port != 0 && result.localPort == port
	result.FirstReply = b.firstReply.Load()
	if profile == "baseline" {
		result.Initiation = b.initSize.Load()
	}
	result.Largest = b.maxSize.Load()
	if err != nil {
		if result.Sent == 0 {
			return result, errors.New("AWG could not send")
		}
		if !result.Handshake {
			return result, errors.New("no authenticated handshake")
		}
		return result, errors.New("request through AWG failed")
	}
	// Never echo a remote server's reason phrase into a diagnostic report.
	code, _, _ := strings.Cut(reply.Status, " ")
	result.HTTP, _ = strconv.Atoi(code)
	if !result.Handshake || result.HTTP < 200 || result.HTTP >= 300 {
		return result, errors.New("expected AWG handshake and successful HTTP response")
	}
	return result, nil
}
