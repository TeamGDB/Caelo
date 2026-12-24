package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"
)

//go:embed devices.uc
var clientInventory string

type clientDevice struct {
	MAC      string `json:"mac"`
	IP       string `json:"ip,omitempty"`
	Name     string `json:"name,omitempty"`
	Online   bool   `json:"online"`
	Selected bool   `json:"selected"`
	Current  bool   `json:"current,omitempty"`
	Conflict bool   `json:"conflict,omitempty"`
}
type deviceList struct {
	Clients  []clientDevice `json:"clients"`
	Revision string         `json:"revision"`
	Kill     bool           `json:"kill"`
}
type deviceRequest struct {
	MAC      string `json:"mac"`
	Selected *bool  `json:"selected"`
	Revision string `json:"revision"`
}
type sourceRule struct {
	ID, Source    string
	Managed, Kill bool
	MACs          []string
}
type policySnapshot struct {
	deviceList
	rule sourceRule
	file []byte
}
type policyManager struct {
	mu   sync.Mutex
	path string
	run  func(ctx context.Context, name string, args ...string) ([]byte, error)
}

var errPolicy = errors.New("правило недоступно")
var errChanged = errors.New("правило изменилось")
var tunnelNumber = regexp.MustCompile(`^[0-9]{1,9}$`)

func runPolicy(ctx context.Context, name string, args ...string) ([]byte, error) {
	return exec.CommandContext(ctx, name, args...).Output()
}

func macKey(s string) string {
	hw, err := net.ParseMAC(s)
	if err != nil || len(hw) != 6 || hw[0]&1 != 0 || hw.String() == "00:00:00:00:00:00" {
		return ""
	}
	return strings.ToUpper(hw.String())
}

func normalizedMACs(raw []string) ([]string, error) {
	var out []string
	for _, s := range raw {
		k := macKey(s)
		if k == "" || slices.Contains(out, k) {
			return nil, errPolicy
		}
		out = append(out, k)
	}
	slices.Sort(out)
	return out, nil
}

func (m *policyManager) read(ctx context.Context, ip string) (*policySnapshot, error) {
	// UCI может содержать ещё не подтверждённые правки из другой вкладки.
	// Никогда не фиксируем их вместе с выбором клиента.
	file, e := os.ReadFile(m.path)
	if e != nil || len(file) > 1<<20 {
		return nil, errPolicy
	}
	if changes, err := m.run(ctx, "/sbin/uci", "changes", "route_policy"); err != nil || len(bytes.TrimSpace(changes)) > 0 {
		return nil, errChanged
	}
	raw, e := m.run(ctx, "/usr/bin/ucode", "-e", clientInventory)
	var data struct {
		Rules   []sourceRule
		Clients []clientDevice
	}
	if e != nil || json.Unmarshal(raw, &data) != nil {
		return nil, errPolicy
	}
	var rule sourceRule
	conflict := map[string]bool{}
	for _, r := range data.Rules {
		addresses, err := normalizedMACs(r.MACs)
		if err != nil || len(addresses) == 0 || !tunnelNumber.MatchString(r.ID) || r.Source != "src_mac"+r.ID {
			return nil, errPolicy
		}
		if r.Managed {
			if rule.Managed {
				return nil, errPolicy
			}
			rule = r
			rule.MACs = addresses
		} else {
			for _, k := range addresses {
				conflict[k] = true
			}
		}
	}
	if !rule.Managed {
		return nil, errPolicy
	}
	if err := m.match(ctx, rule.Source, rule.MACs); err != nil {
		return nil, err
	}
	p := &policySnapshot{rule: rule, file: file}
	p.Kill = rule.Kill
	p.Revision = fmt.Sprintf("%x", sha256.Sum256(file))
	byMAC := map[string]clientDevice{}
	for _, k := range rule.MACs {
		byMAC[k] = clientDevice{MAC: k, Selected: true, Conflict: conflict[k]}
	}
	for _, c := range data.Clients {
		k := macKey(c.MAC)
		if k == "" {
			continue
		}
		selected := slices.Contains(rule.MACs, k)
		if !selected && !c.Online {
			continue
		}
		addr, err := netip.ParseAddr(c.IP)
		if err != nil || !addr.Is4() || !c.Online {
			c.IP = ""
		}
		byMAC[k] = clientDevice{MAC: k, IP: c.IP, Name: strings.TrimSpace(c.Name), Online: c.Online, Current: c.IP == ip && ip != "", Selected: selected, Conflict: conflict[k]}
	}
	for _, c := range byMAC {
		p.Clients = append(p.Clients, c)
	}
	slices.SortFunc(p.Clients, func(a, b clientDevice) int {
		if a.Selected != b.Selected {
			if a.Selected {
				return -1
			}
			return 1
		}
		if a.Current != b.Current {
			if a.Current {
				return -1
			}
			return 1
		}
		return strings.Compare(a.Name+a.MAC, b.Name+b.MAC)
	})
	return p, nil
}

func (m *policyManager) match(ctx context.Context, set string, want []string) error {
	data, e := m.run(ctx, "/usr/sbin/nft", "-j", "list", "set", "inet", "vpn_table", set)
	var nft struct {
		Nftables []struct {
			Set *struct {
				Name, Family, Table, Type string
				Elem                      []string
			}
		}
	}
	if e != nil || json.Unmarshal(data, &nft) != nil {
		return errPolicy
	}
	for _, item := range nft.Nftables {
		s := item.Set
		if s == nil || s.Name != set || s.Table != "vpn_table" || s.Family != "inet" || s.Type != "ether_addr" {
			continue
		}
		got, err := normalizedMACs(s.Elem)
		if err != nil || !slices.Equal(got, want) {
			return errChanged
		}
		return nil
	}
	return errPolicy
}

// Меняем лишь строки list from_mac целевой секции. Перезапись всей базы
// через uci commit изменила бы и чужие правила, комментарии и порядок.
func editClients(file []byte, rule sourceRule, next []string) ([]byte, error) {
	if len(next) == 0 {
		return nil, errPolicy
	}
	lines := strings.Split(string(file), "\n")
	start, end, found := -1, 0, false
	var positions []int
	var before []string
	for i, line := range lines {
		f := strings.Fields(line)
		if len(f) < 2 || f[0] != "config" {
			continue
		}
		if strings.Trim(f[1], "'\"") != "rule" {
			continue
		}
		j := i + 1
		for ; j < len(lines); j++ {
			cols := strings.Fields(lines[j])
			if len(cols) > 0 && cols[0] == "config" {
				break
			}
			if len(cols) == 3 && cols[0] == "option" && cols[1] == "from" && strings.Trim(cols[2], "'\"") == rule.Source {
				if found {
					return nil, errPolicy
				}
				found = true
				start = i
			}
		}
		if start == i {
			end = j
		}
	}
	if !found {
		return nil, errPolicy
	}
	for i := start + 1; i < end; i++ {
		f := strings.Fields(lines[i])
		if len(f) < 2 || f[1] != "from_mac" {
			continue
		}
		if len(f) != 3 || f[0] != "list" {
			return nil, errPolicy
		}
		positions = append(positions, i)
		before = append(before, strings.Trim(f[2], "'\""))
	}
	got, err := normalizedMACs(before)
	if err != nil || len(got) == 0 || !slices.Equal(got, rule.MACs) {
		return nil, errChanged
	}
	for _, mac := range next {
		if macKey(mac) != mac || mac == "" {
			return nil, errPolicy
		}
	}
	out := make([]string, 0, len(lines)+1)
	for i, line := range lines {
		if i == positions[0] {
			for _, mac := range next {
				out = append(out, "\tlist from_mac '"+mac+"'")
			}
		} else if !slices.Contains(positions, i) {
			out = append(out, line)
		}
	}
	return []byte(strings.Join(out, "\n")), nil
}

func (m *policyManager) apply(ctx context.Context, p *policySnapshot, r deviceRequest) error {
	if r.Revision != p.Revision {
		return errChanged
	}
	k := macKey(r.MAC)
	i := slices.IndexFunc(p.Clients, func(c clientDevice) bool { return c.MAC == k })
	if k == "" || i == -1 || p.Clients[i].Conflict || !p.Clients[i].Online && !p.Clients[i].Selected || r.Selected == nil || *r.Selected == p.Clients[i].Selected {
		return errPolicy
	}
	next := slices.Clone(p.rule.MACs)
	op, undo := "add", "delete"
	if *r.Selected {
		next = append(next, k)
		slices.Sort(next)
	} else {
		op, undo = undo, op
		next = slices.DeleteFunc(next, func(mac string) bool { return mac == k })
	}
	changed, err := editClients(p.file, p.rule, next)
	if err != nil {
		return err
	}
	f, err := os.Open(m.path)
	if err != nil {
		return err
	}
	defer f.Close()
	if unix.Flock(int(f.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return errChanged
	}
	same := func() bool {
		now, err := os.ReadFile(m.path)
		return err == nil && bytes.Equal(p.file, now)
	}
	if !same() {
		return errChanged
	}
	tmp, err := os.CreateTemp(filepath.Dir(m.path), ".caelo-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(changed)
	if err == nil {
		err = tmp.Sync()
	}
	if closeErr := tmp.Close(); err != nil || closeErr != nil {
		return errPolicy
	}
	if err = m.match(ctx, p.rule.Source, p.rule.MACs); err != nil {
		return err
	}
	// После начала транзакции закрытие вкладки не прерывает откат.
	change := func(op string) error {
		c, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_, err := m.run(c, "/usr/sbin/nft", op, "element", "inet", "vpn_table", p.rule.Source, "{", k, "}")
		return err
	}
	if err = change(op); err != nil {
		return err
	}
	if err = m.match(ctx, p.rule.Source, next); err == nil && same() {
		if err = os.Rename(tmp.Name(), m.path); err == nil {
			return nil
		}
	}
	if err := change(undo); err != nil {
		return errPolicy
	}
	return errChanged
}

func (m *policyManager) serve(w http.ResponseWriter, r *http.Request, ip string) {
	var input deviceRequest
	buf, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1024))
	if err != nil || json.Unmarshal(buf, &input) != nil || (input.MAC == "") != (input.Selected == nil) {
		w.WriteHeader(400)
		return
	}
	if !m.mu.TryLock() {
		w.WriteHeader(409)
		return
	}
	defer m.mu.Unlock()
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	p, err := m.read(ctx, ip)
	if err == nil && input.Selected != nil {
		if err = m.apply(ctx, p, input); err == nil {
			p, err = m.read(ctx, ip)
		}
	}
	if err != nil {
		if errors.Is(err, errChanged) {
			w.WriteHeader(409)
		} else {
			w.WriteHeader(422)
		}
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(p.deviceList)
}
