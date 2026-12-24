//go:build netns

package main

import (
	"encoding/json"
	"net"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
)

// Только в одноразовом контейнере. Генерируем настоящий профиль в памяти,
// чтобы проверить путь от клиента локального WG до HTTP за внешним AWG.
func TestGatewayFixture(t *testing.T) {
	if _, err := net.InterfaceByName("testwan"); err != nil {
		t.Skip("нет тестовой сети")
	}
	srv := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
	raw := strings.Replace(srv.ClientConfig, "127.0.0.1:", "169.254.217.1:", 1)
	raw = strings.Replace(raw, "AllowedIPs = 10.154.0.0/16", "AllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25", 1)
	data, err := json.Marshal(settings{Device: "test", features: features{Mode: "direct", GatewayMTU: 1376}, Routes: "198.51.100.7", AutoStart: true, Nodes: []node{{choice: choice{ID: "1", Name: "Test"}, Config: raw}}, Check: "10.154.1.1:80"})
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile("/tmp/test-state.json", data, 0600); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 350; i++ {
		if srv.Requests() > 0 {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("запрос через оба туннеля не получен")
}
