package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

func directTrial(text, profile, target string, timeout time.Duration) (*trialResult, error) {
	var out bytes.Buffer
	err := compare(&out, text, profile, target, timeout, "")
	var r trialResult
	if out.Len() != 0 {
		if decodeErr := json.Unmarshal(out.Bytes(), &r); decodeErr != nil {
			return nil, decodeErr
		}
	}
	return &r, err
}

func TestTrialThroughRealAWG(t *testing.T) {
	for _, name := range append([]string{"baseline", "app"}, zapret2.Names()...) {
		if _, err := zapret2.ForTrial(name, false); err != nil {
			continue
		}
		t.Run(name, func(t *testing.T) {
			// Run through a peer with both signature packets and trailers,
			// including profiles that omit the optional noise on the first try.
			s := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation + "I1 = <b 0xaaff>\nRandomTrailers = on\n"})
			r, err := directTrial(s.ClientConfig, name, s.URL, 15*time.Second)
			if err != nil || !r.Handshake || r.Sent == 0 || r.Received == 0 || r.HTTP != 200 || s.Requests() != 1 {
				t.Fatalf("result=%+v err=%v requests=%d", r, err, s.Requests())
			}
		})
	}
}

func TestTrialDistinguishesFailedHandshakeFromFailedRequest(t *testing.T) {
	s := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
	wrong := strings.Replace(s.ClientConfig, "H1 = 1000000-1000100", "H1 = 123456", 1)
	bad, err := directTrial(wrong, "dtls", s.URL, 1400*time.Millisecond)
	if err == nil || bad.Handshake || bad.Sent == 0 || bad.HTTP != 0 {
		t.Fatalf("wrong header: %+v %v", bad, err)
	}
	var out bytes.Buffer
	err = trialFrom(strings.NewReader(s.ClientConfig), &out, "baseline", "https://"+awgtest.Address.String()+":80", 15*time.Second, "")
	var got trialResult
	if err == nil || json.Unmarshal(out.Bytes(), &got) != nil || !got.Handshake || got.HTTP != 0 {
		t.Fatalf("TLS failure after handshake: %+v %v", got, err)
	}
	if strings.Contains(out.String()+err.Error(), awgtest.Address.String()) {
		t.Fatal("destination in trial output")
	}
}

func TestTrialRejectsInputsWithoutEcho(t *testing.T) {
	const secret = "this-does-not-belong-in-the-log"
	for _, input := range []string{secret, strings.Repeat(secret, 10000), "vless://" + secret} {
		var out bytes.Buffer
		err := trialFrom(strings.NewReader(input), &out, "baseline", "https://example.com", time.Second, "")
		if err == nil || strings.Contains(err.Error(), secret) || out.Len() != 0 {
			t.Fatal("expected a redacted input error")
		}
	}
	if _, err := zapret2.ForTrial("unknown", false); err == nil {
		t.Fatal("unknown profile accepted")
	}
}

func TestPairedTrial(t *testing.T) {
	for _, order := range []string{"baseline-first", "profile-first"} {
		t.Run(order, func(t *testing.T) {
			server := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
			var out bytes.Buffer
			if err := compare(&out, server.ClientConfig, "udplen-jumbo-junk", server.URL, 15*time.Second, order); err != nil {
				t.Fatal(err)
			}
			if server.Requests() != 2 || bytes.Contains(out.Bytes(), []byte("127.0.0.1")) || bytes.Contains(out.Bytes(), []byte("localPort")) {
				t.Fatal("expected exactly two requests and no local socket address in output")
			}
			dec := json.NewDecoder(&out)
			for i := 0; i < 2; i++ {
				var r trialResult
				if err := dec.Decode(&r); err != nil {
					t.Fatal(err)
				}
				baseline := (order == "baseline-first") == (i == 0)
				if (r.Profile == "baseline") != baseline || r.ReusedPort != (i == 1) || !r.Handshake || r.HTTP != 200 || r.FirstReply == 0 || r.HandshakeMS == 0 || (baseline && r.Initiation < 148) {
					t.Fatalf("unexpected trial %d: %+v", i, r)
				}
				if !baseline && r.Largest != 1600 {
					t.Errorf("largest datagram=%d", r.Largest)
				}
			}
		})
	}
}

func TestPairRejectsIncompatibleProfileBeforeBaseline(t *testing.T) {
	s := awgtest.Start(t, awgtest.Options{})
	var out bytes.Buffer
	err := compare(&out, s.ClientConfig, "udplen-jumbo-junk", s.URL, time.Second, "baseline-first")
	if !errors.Is(err, zapret2.ErrNoNoise) || s.Requests() != 0 || out.Len() != 0 {
		t.Fatal("baseline ran for incompatible profile")
	}
}
