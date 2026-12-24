//go:build linux

package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
	"github.com/TeamGDB/Caelo/core/internal/updateclient"
)

type settings struct {
	Games []uint32 `json:",omitempty"`
	features
	Device, URL, Revision   string
	Due                     int64
	Nodes                   []node
	Selected, Routes, Check string
	AutoStart               bool
}

type command struct {
	Action string `json:"action"`
	Value  string `json:"value"`
	Check  string `json:"check"`
}

type view struct {
	Games         []uint32 `json:"games,omitempty"`
	RunningGames  []uint32 `json:"runningGames,omitempty"`
	GameConnected bool     `json:"gameConnected,omitempty"`
	details
	Updates   updateclient.Status `json:"updates"`
	Choices   []choice            `json:"choices"`
	Selected  string              `json:"selected"`
	Active    string              `json:"active"`
	Up        bool                `json:"up"`
	Wanted    bool                `json:"wanted"`
	AutoStart bool                `json:"autoStart"`
	Routes    string              `json:"routes"`
	Check     string              `json:"check"`
	Ping      int64               `json:"ping"`
	Message   string              `json:"message"`
	Error     string              `json:"error,omitempty"`
}

type tunnel interface {
	StartWithPolicy(string, *split.Policy) (*systunnel.Status, error)
	Status() systunnel.Status
	Stop() error
}

type agent struct {
	games                            gameMonitor
	speeds                           map[string]speedResult
	measuring                        bool
	speedTest                        func(context.Context, string, bool) (float64, error)
	tested                           string
	validUntil                       time.Time
	activeProfile                    string
	link                             linkState
	meter                            meter
	internet                         func() bool
	events                           []string
	preview                          *routeList
	probes                           map[string]int64
	trial                            string
	cancel                           context.CancelFunc
	profile                          int
	nextDaily                        time.Time
	mu                               sync.Mutex
	cfg                              settings
	file                             string
	src                              source
	ctrl                             tunnel
	wanted                           bool
	current                          node
	cursor, missed                   int
	message                          string
	nextTry, nextRefresh, nextHealth time.Time
	test                             func(string) bool
}

func openAgent(dir, platform string, ctrl tunnel) (*agent, error) {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return nil, errors.New("private directory required")
	}
	a := &agent{file: filepath.Join(dir, "agent.json"), ctrl: ctrl, test: checkTCP, internet: online, speedTest: measureSpeed}
	data, err := os.ReadFile(a.file)
	if os.IsNotExist(err) {
		var id [20]byte
		if _, err = rand.Read(id[:]); err != nil {
			return nil, err
		}
		err = a.commit(settings{Device: hex.EncodeToString(id[:])})
	} else if err == nil {
		err = json.Unmarshal(data, &a.cfg)
	}
	if err != nil || a.cfg.Device == "" {
		return nil, errors.New("settings")
	}
	a.src = source{client: &http.Client{Timeout: 25 * time.Second}, device: a.cfg.Device, platform: platform}
	a.wanted = a.cfg.AutoStart
	a.changed(time.Now(), suspended(), uplink())
	return a, nil
}

func (a *agent) commit(c settings) error {
	data, err := json.Marshal(c)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(a.file), ".agent-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Rename(f.Name(), a.file)
	}
	if err == nil {
		a.cfg = c
	}
	return err
}

func policy(text string) (*split.Policy, error) {
	if strings.TrimSpace(text) == "" {
		return nil, nil
	}
	parts := strings.FieldsFunc(text, func(r rune) bool { return r == ',' || r == ' ' || r == '\t' || r == '\n' })
	if len(parts) == 0 || len(parts) > 128 {
		return nil, split.ErrList
	}
	p := &split.Policy{Mode: split.Only}
	for _, part := range parts {
		if ip, err := netip.ParseAddr(part); err == nil {
			part = ip.String() + "/32"
		}
		prefix, err := netip.ParsePrefix(part)
		if err != nil || !prefix.Addr().Is4() || prefix.Bits() == 0 || prefix != prefix.Masked() {
			return nil, split.ErrList
		}
		p.Prefixes = append(p.Prefixes, prefix.String())
	}
	_, err := p.Routes(split.Network{Allowed: []string{"0.0.0.0/0"}, Addresses: []string{"192.0.2.1"}})
	return p, err
}

func find(nodes []node, id string) node {
	for _, n := range nodes {
		if n.ID == id {
			return n
		}
	}
	return node{}
}

func (a *agent) refresh(ctx context.Context, raw string) error {
	nodes, revision, due, err := a.src.fetch(ctx, raw)
	if err != nil {
		return err
	}
	c := a.cfg
	if raw != c.URL {
		c.Selected = ""
	}
	c.URL, c.Nodes, c.Revision, c.Due = raw, nodes, revision, due
	return a.commit(c)
}

func (a *agent) snapshot(problem string) view {
	var t systunnel.Status
	if a.wanted {
		t = a.ctrl.Status()
	}
	v := view{
		Choices: []choice{}, Selected: a.cfg.Selected, Active: a.current.Name,
		Up: t.Up, Wanted: a.wanted, Routes: a.cfg.Routes, Check: a.cfg.Check,
		Ping: t.LatencyMs, Message: a.message, AutoStart: a.cfg.AutoStart, Error: problem,
	}
	a.info(&v)
	v.Games, v.RunningGames, v.GameConnected = a.cfg.Games, a.games.running, a.games.owned
	v.Since, v.Verified, v.ActiveID, v.Protocol, v.Handshake = t.SinceUnix, a.link.verified, a.current.ID, t.Protocol, t.HandshakeUnix
	if t.Up {
		rx, tx := counters()
		a.meter.sample(time.Now(), rx, tx)
		v.Traffic = a.meter
		if a.missed > 0 || a.link.recovering || a.link.verified == 0 {
			v.Up = false
			if v.Message == "" {
				v.Message = "Проверяем трафик"
			}
		}
	}
	all := a.cfg.all()
	if a.cfg.Selected != "" && find(all, a.cfg.Selected).ID == "" {
		v.Choices = append(v.Choices, choice{ID: a.cfg.Selected, Name: "Недоступен", Kind: "Выберите другой сервер", Pending: true})
	}
	for _, n := range all {
		n.Probe = a.probes[n.ID]
		n.Pending = n.Config == ""
		if measurement, ok := a.speeds[n.ID]; ok && measurement.config == key("speed", n.Config) {
			n.Mbps, n.SpeedAt = measurement.mbps, measurement.at
		}
		n.Profile = a.cfg.Picks[n.ID]
		v.Choices = append(v.Choices, n.choice)
	}
	return v
}

func (a *agent) request(ctx context.Context, r command) view {
	a.mu.Lock()
	defer a.mu.Unlock()
	var result view
	switch r.Action {
	case "update-check", "update-enable", "update-disable", "update-install", "update-ready":
		result = a.snapshot("")
		action := strings.TrimPrefix(r.Action, "update-")
		if action == "ready" {
			action += "-" + updateclient.Build
		}
		result.Updates = updateclient.Query(action)
	default:
		result = a.snapshot(a.do(ctx, r))
		result.Updates = updateclient.Query("status")
	}
	return result
}

func (a *agent) do(ctx context.Context, r command) string {
	c := a.cfg
	const writeFailed = "Не удалось сохранить настройки"
	if a.cancel != nil && r.Action == "off" && a.measuring {
		a.cancel()
	}
	if a.cancel != nil && r.Action != "status" && r.Action != "cancel" && !(a.measuring && r.Action == "off") {
		return "Сначала завершите проверку"
	}
	if len(r.Value) > 6<<20 || len(r.Check) > 128 {
		return "Слишком длинное значение"
	}
	switch r.Action {
	case "status":
		return ""
	case "cancel":
		if a.cancel != nil {
			a.cancel()
		}
		return ""
	case "games-scan", "game-add", "game-remove":
		return a.changeGames(ctx, r)
	case "speed":
		return a.beginSpeed(r.Value)
	case "health":
		if !a.wanted {
			return "VPN выключен"
		}
		a.link.recovering = true
		a.nextHealth = time.Time{}
		a.step(time.Now())
		return ""
	case "language", "theme", "log", "clear", "daily":
		return a.feature(ctx, r)
	case "off":
		if slices.ContainsFunc(a.games.running, func(id uint32) bool { return slices.Contains(c.Games, id) }) {
			a.games.suppressed = true
			a.games.idleSince = time.Time{}
		}
		a.games.owned = false
		a.wanted = false
		a.meter = meter{}
		a.link.verified = 0
		a.link.recovering = false
		a.missed = 0
		a.profile = 0
		a.event("VPN выключен")
		a.message = ""
		a.current = node{}
		if err := a.ctrl.Stop(); err != nil {
			if a.ctrl.Status().Up {
				a.wanted = true
			}
			return "Проверьте восстановление сети"
		}
		return ""
	case "on":
		a.games.owned = false
		if len(c.all()) == 0 {
			return "Добавьте подписку"
		}
		if c.Selected != "" && find(c.all(), c.Selected).Config == "" {
			return "Выберите доступный сервер"
		}
		if !a.wanted {
			if g, ok := a.ctrl.(*gateway); ok {
				g.useGo = false
			}
			a.cursor, a.profile = 0, 0
			if c.Selected == "" {
				best := int64(0)
				for i, n := range c.all() {
					if n.ID == c.Last && best == 0 {
						a.cursor = i
					}
					if ms := a.probes[n.ID]; ms > 0 && (best == 0 || ms < best) {
						best = ms
						a.cursor = i
					}
				}
			}
		}
		a.wanted = true
		a.nextTry = time.Time{}
		a.step(time.Now())
		return ""
	case "refresh":
		if c.URL == "" || a.refresh(ctx, c.URL) != nil || !a.refreshExtra(ctx, true) {
			return "Не удалось обновить подписку. Сохранён прежний список"
		}
		return ""
	case "startup":
		c.AutoStart = r.Value == "on"
		if c.AutoStart && len(c.all()) == 0 {
			return "Добавьте подписку"
		}
	default:
		if a.wanted {
			return "Сначала отключите VPN"
		}
		switch r.Action {
		case "subscribe":
			if a.refresh(ctx, invitation(r.Value)) != nil {
				return "Проверьте HTTPS-ссылку и доступность подписки"
			}
			a.cursor = 0
			return ""
		case "forget":
			c = settings{Device: c.Device}
			a.events = nil
			a.preview = nil
			a.probes = nil
			a.speeds = nil
			a.games = gameMonitor{}
			a.trial = ""
		case "select":
			n := find(c.all(), r.Value)
			if r.Value != "" && n.ID == "" {
				return "Нет такого сервера"
			}
			if n.Grant != "" {
				raw := c.URL
				if n.Source > 0 {
					raw = c.Extra[n.Source-1].URL
				}
				b, _, e := a.src.request(ctx, raw, "servers/"+n.Grant)
				var rec record
				if e != nil || json.Unmarshal(b, &rec) != nil || rec.ID == "" {
					return "Сервер пока недоступен"
				}
				nodes, rev, due, err := a.src.fetch(ctx, raw)
				id := key("node", rec.ID)
				if err != nil || find(nodes, id).Config == "" {
					return "Обновите список серверов"
				}
				if n.Source == 0 {
					c.Nodes, c.Revision, c.Due = nodes, rev, due
				} else {
					c.Extra = slices.Clone(c.Extra)
					c.Extra[n.Source-1] = saved{raw, rev, due, nodes}
					id = key(raw, id)
				}
				n.ID = id
			}
			c.Selected = n.ID
			a.cursor = 0
			a.profile = 0
		case "routes", "only", "direct", "off-routes":
			c.Mode = r.Action
			if r.Action == "routes" {
				c.Mode = ""
			}
			if r.Action == "off-routes" {
				c.Mode = "off"
			}
			c.Routes, c.Check = strings.TrimSpace(r.Value), strings.TrimSpace(r.Check)
			if c.Routes != "" {
				if _, e := policy(c.Routes); e != nil {
					return "Укажите адреса IPv4 или сети CIDR через запятую"
				}
			}
			if problem := c.validRoutes(); problem != "" {
				return problem
			}
		default:
			return a.feature(ctx, r)
		}
	}
	if a.commit(c) != nil {
		return writeFailed
	}
	return ""
}

// Проверка привязана к интерфейсу. Прямой выход в интернет не доказывает
// доступность игрового сервера внутри VPN.
func checkTCP(target string) bool {
	d := net.Dialer{Timeout: 4 * time.Second, Control: bindTunnel}
	conn, err := d.Dial("tcp4", target)
	if err != nil {
		return false
	}
	conn.Close()
	return true
}

func (a *agent) step(now time.Time) {
	if !a.wanted || now.Before(a.nextTry) {
		return
	}
	status := a.ctrl.Status()
	if status.Up {
		if now.Before(a.nextHealth) {
			return
		}
		if a.link.recovering && a.link.route == "" {
			a.message = "Ожидаем сеть"
			return
		}
		missing := a.link.recovering && lostPin(status.Endpoint)
		if !missing && a.healthy(now, status) {
			if g, ok := a.ctrl.(*gateway); ok && g.native != nil && a.cfg.mode() == "off" && a.cfg.Check == "" {
				ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
				dial := net.Dialer{Control: bindTunnel}
				at := time.Now()
				c, e := dial.DialContext(ctx, "tcp4", "1.1.1.1:443")
				cancel()
				if e == nil {
					g.native.status.LatencyMs = max(1, time.Since(at).Milliseconds())
					c.Close()
				}
			}
			if a.link.verified == 0 {
				a.event("Трафик подтверждён")
				a.remember()
			}
			a.missed = 0
			a.message = ""
			a.link.recovering = false
			a.link.verified = now.Unix()
			a.nextHealth = now.Add(30 * time.Second)
			return
		}
		a.missed++
		a.message = "Нет ответа через VPN"
		a.nextHealth = now.Add(5 * time.Second)
		threshold := 3
		if a.link.recovering {
			threshold = 2
		}
		if !missing && a.missed < threshold {
			return
		}
		if g, ok := a.ctrl.(*gateway); ok && g.native != nil && !missing {
			g.useGo = true
		}
		a.event("Нет трафика · переподключение")
		a.message = "Восстанавливаем соединение"
		if err := a.ctrl.Stop(); err != nil {
			a.wanted = false
			a.message = "Проверьте восстановление сети"
			return
		}
		a.current = node{}
	}
	p, err := a.cfg.routePolicy()
	if err != nil {
		a.wanted = false
		a.message = "Проверьте маршруты"
		return
	}
	all := a.cfg.all()
	n := find(all, a.cfg.Selected)
	if a.cfg.Selected == "" {
		for range all {
			n = all[a.cursor%len(all)]
			a.cursor++
			if n.Config != "" {
				break
			}
		}
	}
	if n.Config == "" {
		a.message = "Выбранный сервер недоступен"
		a.nextTry = now.Add(time.Minute)
		return
	}
	candidates := a.cfg.candidates(n, false)
	id := candidates[a.profile%len(candidates)]
	raw, e := wrapped(n, id)
	// Длительная проба выполняется в фоне. Для восстановления после сна
	// сразу повторяем последний рабочий профиль, не задерживая возврат в игру.
	if e == nil && a.profile == 0 && !a.link.recovering && a.cfg.Mask.Enabled && a.cfg.Mask.Auto && a.cfg.mode() != "only" && a.cfg.Check == "" {
		if a.tested != key(a.link.route, raw) || now.After(a.validUntil) {
			if a.cfg.Selected == "" {
				a.cursor--
			}
			a.message = "Проверяем профиль"
			_ = a.begin("connect", n.ID)
			return
		}
		a.tested = ""
	}
	if e == nil {
		if gw, ok := a.ctrl.(*gateway); ok {
			e = gw.start(raw, p, a.cfg.GatewayMTU, a.cfg.Engine)
		} else {
			_, e = a.ctrl.StartWithPolicy(raw, p)
		}
	}
	if e != nil {
		a.message = "Нет ответа. Повторяем подключение"
		a.event(a.message)
		if a.profile+1 < len(candidates) {
			a.profile++
			if a.cfg.Selected == "" {
				a.cursor--
			}
		} else {
			a.profile = 0
		}
		a.nextTry = time.Now().Add(5 * time.Second)
		return
	}
	a.profile = 0
	a.message = ""
	a.missed = 0
	a.link.verified = 0
	a.link.recovering = false
	a.meter = meter{}
	a.current = n
	a.nextHealth = now
	a.activeProfile = id
	a.event("Туннель запущен · " + n.Kind)
}

func (a *agent) remember() {
	n, id := a.current, a.activeProfile
	if n.ID == "" {
		return
	}
	c := a.cfg
	if c.Last != n.ID || (c.Mask.Enabled && c.Mask.Auto && c.Picks[n.ID] != id) {
		c.Last = n.ID
		if c.Mask.Enabled && c.Mask.Auto {
			c.Picks = copyPicks(c.Picks)
			c.Picks[n.ID] = id
		}
		_ = a.commit(c)
	}
}

func (a *agent) tick(ctx context.Context) {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := time.Now()
	a.changed(now, suspended(), uplink())
	if a.measuring && a.link.recovering && a.cancel != nil {
		a.cancel()
	}
	if a.cancel != nil {
		return
	}
	a.watchGames(ctx, now)
	if a.cancel != nil {
		return
	}
	a.step(now)
	if a.link.recovering || a.cancel != nil {
		return
	}
	if now.After(a.nextDaily) {
		a.nextDaily = now.Add(time.Hour)
		if a.cfg.Daily {
			for i, l := range a.cfg.Lists {
				if l.URL != "" && l.Enabled && now.Unix()-l.Updated >= 86400 {
					_ = a.feature(ctx, command{Action: "list-refresh", Value: strconv.Itoa(i)})
					break
				}
			}
		}
	}
	if a.cfg.URL == "" || now.Before(a.nextRefresh) {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	a.nextRefresh = now.Add(5 * time.Minute)
	a.refreshExtra(ctx, false)
	if now.Unix() >= a.cfg.Due {
		_ = a.refresh(ctx, a.cfg.URL)
		return
	}
	state := a.src.state(ctx, a.cfg.URL)
	if state.Version == "" {
		return
	}
	// Каталог доступных для выдачи серверов может измениться без смены версии ключей.
	pending := map[string]bool{}
	for _, n := range a.cfg.Nodes {
		if n.Grant != "" {
			pending[n.Grant] = true
		}
	}
	changed := state.Version != a.cfg.Revision
	for _, s := range state.Servers {
		if !s.Ready {
			if !pending[s.ID] {
				changed = true
			}
			delete(pending, s.ID)
		}
	}
	if changed || len(pending) > 0 {
		_ = a.refresh(ctx, a.cfg.URL)
	}
}
