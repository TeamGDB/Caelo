package vless

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"github.com/TeamGDB/Caelo/core/internal/vless/vlesstest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
	"github.com/xtls/xray-core/app/proxyman"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

func TestMaskedTransport(t *testing.T) {
	for label, variant := range map[string]vlesstest.Variant{
		"reality-vision": vlesstest.RealityVision, "reality-xhttp": vlesstest.RealityXHTTP,
		"tls-vision": vlesstest.TLSVision, "tls-xhttp": vlesstest.TLSXHTTP,
	} {
		t.Run(label, func(t *testing.T) {
			server := vlesstest.Start(t, variant)
			for _, id := range zapret2.Names() {
				choice := zapret2.Selection{TCP: id}
				expected, ok := choice.Stream()
				if !ok {
					continue
				}
				t.Run(id, func(t *testing.T) {
					node, err := protocol.Parse(choice.Wrap(server.Link))
					if expected.SharedXHTTP && variant.Transport != "xhttp" {
						if err == nil {
							t.Fatal("shared XHTTP on Vision")
						}
						return
					}
					if expected.RecordSplit() && variant.Security != "tls" {
						if err == nil {
							t.Fatal("accepted TLS record changes with REALITY")
						}
						return
					}
					if err != nil {
						t.Fatal(err)
					}
					pinned, _, err := node.Pin(context.Background())
					if err != nil || pinned.Describe().MaskProfile != id {
						t.Fatal("lost the profile", err)
					}
					opts := options{}
					if server.RootCA != "" {
						opts.rootCAs = []string{server.RootCA}
					}
					link := pinned.(*config).link
					raw, err := xrayConfig(link, opts)
					if err != nil {
						t.Fatal(err)
					}
					var cfg struct {
						Outbounds []struct {
							StreamSettings struct {
								FinalMask struct {
									TCP []struct {
										Type     string
										Settings struct {
											Packets                 string
											Length, Delay, MaxSplit int
										}
									}
								}
							}
						}
					}
					if json.Unmarshal(raw, &cfg) != nil || len(cfg.Outbounds) == 0 {
						t.Fatal("missing outbound")
					}
					masks := cfg.Outbounds[0].StreamSettings.FinalMask.TCP
					if expected.UsesLua() {
						conf, err := serial.LoadJSONConfig(bytes.NewReader(raw))
						if err != nil || installProfile(conf, link) != nil || len(conf.Outbound) == 0 {
							t.Fatal("custom mask not installed")
						}
						sender, err := conf.Outbound[0].SenderSettings.GetInstance()
						if err != nil {
							t.Fatal(err)
						}
						all := sender.(*proxyman.SenderConfig).StreamSettings.Tcpmasks
						if len(all) != 1 {
							t.Fatal("wrong number of socket profiles")
						}
						instance, err := all[0].GetInstance()
						if err != nil || instance.(*SocketProfile).ProfileId != id {
							t.Fatal("wrong profile")
						}
					} else {
						if len(masks) != 1 || masks[0].Type != "fragment" {
							t.Fatal("missing TCP plan")
						}
						m := masks[0].Settings
						if m.Packets != expected.Packets() || m.Length != expected.Size || m.Delay != expected.Delay || m.MaxSplit != expected.Pieces {
							t.Fatal("unexpected TCP split settings", m)
						}
					}
					in, err := start(link, opts)
					if err != nil {
						t.Fatal(err)
					}
					defer in.Close()
					if got := fetchThrough(t, in, server.URL); got != vlesstest.Body {
						t.Fatal("wrong response")
					}
				})
			}
			plain, err := protocol.Parse(server.Link)
			if err != nil || plain.Describe().MaskProfile != "" {
				t.Fatal("leaked profile to unmasked connection", err)
			}
		})
	}
}

func TestMaskAppliesOnlyToCompatibleStreams(t *testing.T) {
	h3 := strings.Replace(cdnLink, "alpn=h2%2Chttp%2F1.1", "alpn=h3", 1)
	tcp := zapret2.Selection{TCP: zapret2.DefaultTCP}
	plain, err := protocol.Parse(tcp.Wrap(h3))
	if err != nil || plain.Describe().MaskProfile != "" {
		t.Fatal("TCP preference changed an HTTP/3 connection", err)
	}
	both := zapret2.Selection{UDP: zapret2.DefaultUDP, TCP: zapret2.DefaultTCP}
	if _, err := protocol.Parse(both.Wrap(h3)); err == nil {
		t.Fatal("accepted an AWG junk profile for HTTP/3")
	}
	masked, err := protocol.Parse(both.Wrap(visionLink))
	if err != nil || masked.Describe().MaskProfile != both.TCP {
		t.Fatal("wrong transport profile", err)
	}
}

func TestSharedXHTTPOnlyAffectsChosenLink(t *testing.T) {
	choice := zapret2.Selection{TCP: "tcp-xhttp-share"}
	h1 := strings.Replace(cdnLink, "alpn=h2%2Chttp%2F1.1", "alpn=http%2F1.1", 1)
	extra := strings.Replace(xhttpLink, "#", "&extra=%7B%22xPaddingBytes%22%3A%2230-60%22%7D#", 1)
	for _, text := range []string{visionLink, h1, extra} {
		if _, err := protocol.Parse(text); err != nil {
			t.Fatal("invalid fixture", err)
		}
		if _, err := protocol.Parse(choice.Wrap(text)); err == nil {
			t.Fatal("applied to incompatible settings")
		}
	}
	for _, selected := range []bool{false, true, false} {
		text := xhttpLink
		if selected {
			text = choice.Wrap(text)
		}
		node, err := protocol.Parse(text)
		if err != nil {
			t.Fatal(err)
		}
		raw, err := xrayConfig(node.(*config).link, options{})
		if err != nil {
			t.Fatal(err)
		}
		if bytes.Contains(raw, []byte(`"maxConnections":1`)) != selected {
			t.Fatal("shared connection preference leaked or missing")
		}
	}
}

func TestSharedXHTTPMultipleStreams(t *testing.T) {
	server := vlesstest.Start(t, vlesstest.RealityXHTTP)
	selection := zapret2.Selection{TCP: "tcp-xhttp-share"}
	node, err := protocol.Parse(selection.Wrap(server.Link))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := xrayConfig(node.(*config).link, options{})
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := serial.LoadJSONConfig(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	counters := newPeerCounters()
	defer counters.release()
	if err = configureSocket(parsed, node.(*config).link, counters); err != nil {
		t.Fatal(err)
	}
	x, err := core.New(parsed)
	if err != nil {
		t.Fatal(err)
	}
	defer x.Close()
	if err = x.Start(); err != nil {
		t.Fatal(err)
	}
	in := &instance{xray: x}
	if got := fetchThrough(t, in, server.URL); got != vlesstest.Body {
		t.Fatal("warm-up failed")
	}
	var group sync.WaitGroup
	for range 5 {
		group.Go(func() {
			client := &http.Client{Transport: &http.Transport{DialContext: in.Dial, DisableKeepAlives: true}, Timeout: 10 * time.Second}
			resp, err := client.Get(server.URL)
			if err != nil {
				t.Error(err)
				return
			}
			defer resp.Body.Close()
			b, err := io.ReadAll(resp.Body)
			if err != nil || string(b) != vlesstest.Body {
				t.Error("wrong response", err)
			}
		})
	}
	group.Wait()
	if got := counters.connected.Load(); got != 1 {
		t.Fatalf("expected one outer TCP connection, got %d", got)
	}
}

func TestMaskedHTTP3(t *testing.T) {
	server := vlesstest.StartWith(t, vlesstest.TLSXHTTP, vlesstest.Options{HTTP3: true})
	for _, id := range zapret2.Names() {
		if _, err := (zapret2.Selection{UDP: id}).QUIC(); err != nil {
			continue
		}
		t.Run(id, func(t *testing.T) {
			choice := zapret2.Selection{UDP: id, TCP: zapret2.DefaultTCP}
			node, err := protocol.Parse(choice.Wrap(server.Link))
			if err != nil || node.Describe().MaskProfile != id {
				t.Fatal("missing H3 profile", err)
			}
			in, err := start(node.(*config).link, options{rootCAs: []string{server.RootCA}})
			if err != nil {
				t.Fatal(err)
			}
			defer in.Close()
			if got := fetchThrough(t, in, server.URL); got != vlesstest.Body {
				t.Fatal("wrong H3 response")
			}
		})
	}
}
