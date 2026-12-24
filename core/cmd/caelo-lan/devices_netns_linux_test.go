//go:build netns && linux

package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// В одноразовой сети вызывается настоящий nft. Рабочие правила хоста
// и основной каталог UCI недоступны тесту.
func TestDeviceSelectionNetns(t *testing.T) {
	if _, err := os.Stat("/.dockerenv"); err != nil {
		t.Skip("только Docker")
	}
	if _, err := os.Stat("/sys/class/net/eth0"); !os.IsNotExist(err) {
		t.Fatal("ожидается изолированная сеть")
	}
	ctx := t.Context()
	nft := func(args ...string) {
		t.Helper()
		if _, err := runPolicy(ctx, "/usr/sbin/nft", args...); err != nil {
			t.Fatal(args, err)
		}
	}
	nft("add", "table", "inet", "vpn_table")
	for _, s := range []string{"src_mac8", "src_mac9"} {
		nft("add", "set", "inet", "vpn_table", s, "{ type ether_addr; }")
	}
	nft("add", "element", "inet", "vpn_table", "src_mac8", "{", other, "}")
	nft("add", "element", "inet", "vpn_table", "src_mac9", "{", tablet, "}")
	path := filepath.Join(t.TempDir(), "route_policy")
	if err := os.WriteFile(path, []byte(fileData), 0600); err != nil {
		t.Fatal(err)
	}
	m := policyManager{path: path}
	m.run = func(ctx context.Context, name string, args ...string) ([]byte, error) {
		switch name {
		case "/sbin/uci":
			return nil, nil
		case "/usr/bin/ucode":
			data, err := os.ReadFile(path)
			if err != nil {
				return nil, err
			}
			macs := []string{tablet}
			if strings.Contains(string(data), player) {
				macs = append(macs, player)
			}
			return json.Marshal(map[string]any{
				"rules":   []sourceRule{{ID: "9", Source: "src_mac9", MACs: macs, Managed: true, Kill: true}},
				"clients": []clientDevice{{MAC: player, Online: true}}})
		}
		return runPolicy(ctx, name, args...)
	}
	for _, on := range []bool{true, false} {
		p, err := m.read(ctx, "")
		if err != nil {
			t.Fatal(err)
		}
		if err = m.apply(ctx, p, deviceRequest{MAC: player, Selected: &on, Revision: p.Revision}); err != nil {
			t.Fatal(err)
		}
		if _, err = m.read(ctx, ""); err != nil {
			t.Fatal(err)
		}
		if err = m.match(ctx, "src_mac8", []string{other}); err != nil {
			t.Fatal("побочные изменения", err)
		}
	}
	if data, err := os.ReadFile(path); err != nil || string(data) != fileData {
		t.Fatal("не восстановлен исходный файл", err)
	}
}
