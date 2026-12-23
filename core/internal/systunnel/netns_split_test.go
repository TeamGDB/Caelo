//go:build linux && netns

package systunnel

import (
	"io"
	"net/http"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/vless/vlesstest"
)

// Только в отдельном сетевом пространстве, как netns_test.go. Роль обычной
// сети играет uplink, а ответ HTTP можно получить только через тестовый VPN.
func TestNetnsSplitRoutes(t *testing.T) {
	network(t)
	route := func(t *testing.T, address, device string) {
		t.Helper()
		out, err := exec.Command("ip", "-4", "route", "get", address).CombinedOutput()
		if err != nil || !strings.Contains(string(out), "dev "+device+" ") {
			t.Fatalf("%s: нужен %s, получили %s (%v)", address, device, out, err)
		}
	}
	for _, protocol := range []string{"awg", "vision", "xhttp"} {
		t.Run(protocol, func(t *testing.T) {
			var config, target, want string
			if protocol == "awg" {
				server := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
				config = strings.Replace(server.ClientConfig, "Endpoint = 127.0.0.1:", "Endpoint = "+serverHost+":", 1)
				config = strings.Replace(config, "AllowedIPs = 10.154.0.0/16", "AllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25", 1)
				target, want = awgtest.Address.String(), awgtest.Address.String()
			} else {
				variant := vlesstest.RealityVision
				if protocol == "xhttp" {
					variant = vlesstest.RealityXHTTP
				}
				server := vlesstest.StartWith(t, variant, vlesstest.Options{Listen: "0.0.0.0", Redirect: true})
				config = strings.Replace(server.Link, "@127.0.0.1:", "@"+serverHost+":", 1)
				target, want = "203.0.113.80", vlesstest.Body
			}
			const bypass = "198.51.100.15"
			for _, mode := range []string{split.Only, split.Direct} {
				t.Run(mode, func(t *testing.T) {
					prefixes := []string{target}
					if mode == split.Direct {
						// Даже при явном исключении DNS туннеля должен идти через него.
						prefixes = []string{bypass, "1.1.1.1"}
					}
					ctrl := New(true)
					status, err := ctrl.StartWithPolicy(config, &split.Policy{Mode: mode, Prefixes: prefixes})
					if err != nil {
						t.Fatal(err)
					}
					defer func() {
						if err := ctrl.Stop(); err != nil {
							t.Error(err)
						}
						route(t, target, "uplink")
						route(t, "1.1.1.1", "uplink")
					}()
					if !status.Up || !status.Split || !ctrl.Status().Split {
						t.Fatalf("потерян режим подключения: %+v", status)
					}
					route(t, target, status.Interface)
					route(t, "1.1.1.1", status.Interface)
					route(t, bypass, "uplink")
					client := &http.Client{Timeout: 8 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
					resp, err := client.Get("http://" + target + "/")
					if err != nil {
						t.Fatal(err)
					}
					defer resp.Body.Close()
					body, err := io.ReadAll(resp.Body)
					if err != nil || strings.TrimSpace(string(body)) != strings.TrimSpace(want) {
						t.Fatalf("ответ через туннель: %q, %v", body, err)
					}
				})
			}
		})
	}
}
