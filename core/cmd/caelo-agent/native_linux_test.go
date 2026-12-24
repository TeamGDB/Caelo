package main

import (
	"strings"
	"testing"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

func TestKernelGate(t *testing.T) {
	server := awgtest.Start(t, awgtest.Options{Obfuscation: awgtest.Obfuscation})
	raw := server.ClientConfig + "PersistentKeepalive = 25\n"
	_, config, e := kernelConfig(raw)
	if e != nil || !strings.Contains(config, "H1 = ") || strings.Contains(config, "Address =") {
		t.Fatal("несовместимое описание AWG 2.0")
	}
	for _, bad := range []string{
		(zapret2.Selection{UDP: zapret2.DefaultUDP}).Wrap(raw),
		strings.Replace(raw, "[Peer]", "RandomTrailers = true\n[Peer]", 1),
		strings.Replace(raw, "127.0.0.1", "example.org", 1),
		strings.Replace(raw, "Jc = 4", "Jc = 4[Peer]", 1),
	} {
		if _, _, err := kernelConfig(bad); err == nil {
			t.Fatal("нельзя отбросить параметры профиля")
		}
	}
}
