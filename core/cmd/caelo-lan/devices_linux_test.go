package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const tablet = "02:00:00:00:00:AB"
const player = "02:00:00:00:00:CD"
const other = "02:00:00:00:00:EF"
const untouched = "config rule\n\toption from 'src_mac8'\n\tlist from_mac '" + other + "'\n\n"
const fileData = untouched + "config rule\n\toption from 'src_mac9'\n\tlist from_mac '" + tablet + "'\n\n# next\nconfig policy 'global'\n"

func TestDevices(t *testing.T) {
	b := newTest(t)
	check(t, b, post("/devices", "{}"), 401)
	cookie := check(t, b, post("/auth/password", pw), 204).Cookies()[0]
	path := filepath.Join(t.TempDir(), "route_policy")
	if err := os.WriteFile(path, []byte(fileData), 0600); err != nil {
		t.Fatal(err)
	}
	b.devices.path = path
	set := []string{tablet}
	writes := 0
	change, fail, conflict, stale := false, false, false, false
	b.devices.run = func(ctx context.Context, name string, args ...string) ([]byte, error) {
		switch name {
		case "/sbin/uci":
			if change {
				return []byte("editing"), nil
			}
			return nil, nil
		case "/usr/bin/ucode":
			rules := []sourceRule{{ID: "9", Source: "src_mac9", MACs: set, Managed: true, Kill: true}, {ID: "8", Source: "src_mac8", MACs: []string{other}}}
			if conflict {
				rules[1].Managed = true
			}
			return json.Marshal(map[string]any{"rules": rules, "clients": []clientDevice{{MAC: strings.ToLower(player), Online: true, IP: "192.168.10.2"}, {MAC: other, Online: true}, {MAC: "02:00:00:00:00:01", Online: false}}})
		case "/usr/sbin/nft":
			if args[0] == "-j" {
				elems := set
				if stale {
					elems = []string{other}
				}
				return json.Marshal(map[string]any{"nftables": []any{map[string]any{"set": map[string]any{"family": "inet", "table": "vpn_table", "name": "src_mac9", "type": "ether_addr", "elem": elems}}}})
			}
			if strings.Join(args[1:], " ") != "element inet vpn_table src_mac9 { "+player+" }" {
				t.Fatal("чужое правило", args)
			}
			writes++
			if args[0] == "add" {
				set = append(set, player)
				if fail {
					stale = true
				}
			} else if args[0] == "delete" {
				set = set[:1]
			} else {
				t.Fatal(args)
			}
			return nil, nil
		}
		t.Fatal("неожиданный вызов")
		return nil, nil
	}
	read := func() deviceList {
		r := check(t, b, post("/devices", "{}", cookie), 200)
		var list deviceList
		if e := json.NewDecoder(r.Body).Decode(&list); e != nil {
			t.Fatal(e)
		}
		return list
	}
	s := read()
	if len(s.Clients) != 3 || !s.Clients[0].Selected || !s.Clients[1].Current || !s.Clients[2].Conflict || !s.Kill {
		t.Fatal(s)
	}
	send := func(mac, rev string, selected bool, code int) {
		t.Helper()
		check(t, b, post("/devices", fmt.Sprintf(`{"revision":%q,"mac":%q,"selected":%t}`, rev, mac, selected), cookie), code)
	}
	check(t, b, post("/devices", `{"mac":"x"}`, cookie), 400)
	send(tablet, s.Revision, false, 422)
	send(other, s.Revision, true, 422)
	send("01:00:00:00:00:01", s.Revision, true, 422)
	send("02:00:00:00:00:01", s.Revision, true, 422)
	send("x;id", s.Revision, true, 422)
	send(player, "old", true, 409)
	change = true
	send(player, s.Revision, true, 409)
	change = false
	conflict = true
	send(player, s.Revision, true, 422)
	conflict = false
	stale = true
	send(player, s.Revision, true, 409)
	stale = false
	if writes != 0 {
		t.Fatal("отклонённые запросы попали в nft")
	}
	fail = true
	send(player, s.Revision, true, 409)
	if !slices.Equal(set, []string{tablet}) || writes != 2 {
		t.Fatal("нет отката")
	}
	stale, fail = false, false
	send(player, s.Revision, true, 200)
	if !slices.Equal(set, []string{tablet, player}) {
		t.Fatal(set)
	}
	after, err := os.ReadFile(path)
	if err != nil || !strings.HasPrefix(string(after), untouched) || !strings.Contains(string(after), player) {
		t.Fatal(err)
	}
	send(player, s.Revision, false, 409)
	send(player, read().Revision, false, 200)
	after, err = os.ReadFile(path)
	if err != nil || string(after) != fileData || writes != 4 {
		t.Fatal("побочные изменения", err, string(after), writes)
	}
}
