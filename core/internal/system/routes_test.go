//go:build linux || windows

package system

import (
	"fmt"
	"testing"

	"github.com/TeamGDB/Caelo/core/internal/split"
)

func TestDesktopSplit(t *testing.T) {
	cfg := Config{Address: "192.0.2.1", DNS: []string{"192.0.2.2"}, EndpointHost: "203.0.113.1"}
	allowed := []string{"0.0.0.0/0", "::/0"}
	if err := cfg.SetSplit(nil, allowed); err != nil || len(cfg.routes) != 0 {
		t.Fatal(err)
	}
	err := cfg.SetSplit(&split.Policy{Mode: split.Only, Prefixes: []string{"198.51.100.0/24", "2001:db8::/32", cfg.EndpointHost}}, allowed)
	if err != nil || fmt.Sprint(cfg.routes) != "[192.0.2.2/32 198.51.100.0/24]" {
		t.Fatal(cfg.routes, err)
	}
}
