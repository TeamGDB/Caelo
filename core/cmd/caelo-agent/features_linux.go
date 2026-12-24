package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os/exec"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/version"
	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/qrcode"
)

type routeList struct {
	Name     string
	URL      string
	Prefixes []string
	Enabled  bool
	Updated  int64
}

type listInfo struct {
	Name    string `json:"name"`
	Count   int    `json:"count"`
	Enabled bool   `json:"enabled"`
	Remote  bool   `json:"remote"`
}

type saved struct {
	URL, Revision string
	Due           int64
	Nodes         []node
}

type features struct {
	Engine          string
	GatewayMTU      int
	Mode            string
	Lists           []routeList
	Daily           bool
	Local           []node
	Extra           []saved
	Logging         bool
	Language, Theme string
	Mask            masking
	Picks           map[string]string
	Last            string
}

type details struct {
	Engine       string       `json:"engine"`
	ActiveEngine string       `json:"activeEngine"`
	GatewayMTU   int          `json:"gatewayMTU"`
	ActiveMTU    int          `json:"activeMTU"`
	Since        int64        `json:"since"`
	Verified     int64        `json:"verified"`
	ActiveID     string       `json:"activeId"`
	Protocol     string       `json:"protocol"`
	Handshake    int64        `json:"handshake"`
	Traffic      meter        `json:"traffic"`
	WG           int64        `json:"wg"`
	Mode         string       `json:"mode"`
	Lists        []listInfo   `json:"lists"`
	Sources      []string     `json:"sources"`
	Daily        bool         `json:"daily"`
	Logging      bool         `json:"logging"`
	Events       []string     `json:"events"`
	Language     string       `json:"language"`
	Theme        string       `json:"theme"`
	Mask         masking      `json:"mask"`
	Profiles     []maskOption `json:"profiles"`
	Trial        string       `json:"trial"`
	Running      bool         `json:"running"`
	Core         string       `json:"core"`
	Preview      []string     `json:"preview"`
	PreviewCount int          `json:"previewCount"`
}

func (a *agent) event(msg string) {
	if !a.cfg.Logging {
		return
	}
	a.events = append([]string{time.Now().Format("15:04:05") + "  " + msg}, a.events...)
	if len(a.events) > 60 {
		a.events = a.events[:60]
	}
}

func (c settings) all() []node {
	out := slices.Clone(c.Nodes)
	for j, sub := range c.Extra {
		for _, n := range sub.Nodes {
			n.ID = key(sub.URL, n.ID)
			n.Source = j + 1
			out = append(out, n)
		}
	}
	return append(out, c.Local...)
}

func (a *agent) info(v *view) {
	c := a.cfg
	v.Mode = c.mode()
	for _, l := range c.Lists {
		v.Lists = append(v.Lists, listInfo{l.Name, len(l.Prefixes), l.Enabled, l.URL != ""})
	}
	for i, sub := range append([]saved{{URL: c.URL, Nodes: c.Nodes}}, c.Extra...) {
		if u, err := url.Parse(sub.URL); err == nil && u.Hostname() != "" {
			title := "Подписка"
			if c.Language == "en" {
				title = "Subscription"
			}
			v.Sources = append(v.Sources, fmt.Sprintf("%s %d · %d", title, i+1, len(sub.Nodes)))
		}
	}
	if a.preview != nil {
		v.PreviewCount = len(a.preview.Prefixes)
		v.Preview = a.preview.Prefixes[:min(5, v.PreviewCount)]
	}
	v.Language, v.Theme, v.Logging, v.Events, v.Daily = c.Language, c.Theme, c.Logging, slices.Clone(a.events), c.Daily
	v.Mask, v.Profiles, v.Trial, v.Running = c.Mask, profiles, a.trial, a.cancel != nil
	v.Core = version.Version
	if v.Mask.UDP == "" {
		v.Mask.UDP = "udplen-jumbo-late"
	}
	if v.Mask.TCP == "" {
		v.Mask.TCP = "tcp-split"
	}
	if a.src.platform == "OpenWrt" {
		v.GatewayMTU = c.GatewayMTU
		v.Engine = c.Engine
		if v.Engine == "" {
			v.Engine = "go"
		}
		if g, ok := a.ctrl.(*gateway); ok {
			v.ActiveEngine = g.engine
		}
		if iface, err := net.InterfaceByName("caelo0"); err == nil {
			v.ActiveMTU = iface.MTU
		}
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		if raw, err := exec.CommandContext(ctx, "wg", "show", "caelo-in", "latest-handshakes").Output(); err == nil {
			v.WG = -1
			if f := strings.Fields(string(raw)); len(f) > 1 {
				if ts, _ := strconv.ParseInt(f[1], 10, 64); ts > 0 {
					v.WG = ts
				}
			}
		}
	}
}

func (c settings) mode() string {
	if c.Mode != "" {
		return c.Mode
	}
	if c.Routes != "" {
		return split.Only
	}
	return "off"
}

func (c settings) routePolicy() (*split.Policy, error) {
	if c.mode() == "off" {
		return nil, nil
	}
	parts := []string{c.Routes}
	for _, list := range c.Lists {
		if list.Enabled {
			parts = append(parts, strings.Join(list.Prefixes, ","))
		}
	}
	prefixes, err := split.Import(strings.NewReader(strings.Join(parts, "\n")))
	if err != nil {
		return nil, err
	}
	p := &split.Policy{Mode: c.mode()}
	for _, prefix := range prefixes {
		if !prefix.Addr().Is4() {
			return nil, split.ErrList
		}
		p.Prefixes = append(p.Prefixes, prefix.String())
	}
	return p, nil
}

func (c settings) validRoutes() string {
	p, err := c.routePolicy()
	if err != nil {
		return "Укажите адреса IPv4 или включите список"
	}
	if c.Check != "" {
		t, err := netip.ParseAddrPort(c.Check)
		if err != nil || !t.Addr().Is4() || !t.Addr().IsGlobalUnicast() || t.Port() == 0 {
			return "Проверка сервиса требует IPv4 и порт"
		}
		if p != nil {
			found := false
			for _, s := range p.Prefixes {
				if netip.MustParsePrefix(s).Contains(t.Addr()) {
					found = true
				}
			}
			if found != (p.Mode == split.Only) {
				return "Адрес проверки должен идти через VPN"
			}
		}
	}
	return ""
}

func readList(ctx context.Context, raw, name string) (routeList, error) {
	list := routeList{Name: name, Updated: time.Now().Unix(), Enabled: true}
	var r io.Reader = strings.NewReader(raw)
	if strings.HasPrefix(raw, "https://") {
		req, err := http.NewRequestWithContext(ctx, "GET", raw, nil)
		if err != nil || req.URL.User != nil || req.URL.Hostname() == "" {
			return list, split.ErrList
		}
		client := http.Client{Timeout: 20 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		resp, err := client.Do(req)
		if err != nil {
			return list, split.ErrList
		}
		defer resp.Body.Close()
		if resp.StatusCode != 200 {
			return list, split.ErrList
		}
		r = resp.Body
		list.URL = raw
		if name == "" {
			list.Name = req.URL.Hostname()
		}
	}
	if list.Name == "" {
		list.Name = "IPv4"
	}
	prefixes, err := split.Import(r)
	if err != nil {
		return list, err
	}
	for _, p := range prefixes {
		if p.Addr().Is4() {
			list.Prefixes = append(list.Prefixes, p.String())
		}
	}
	if len(list.Prefixes) == 0 {
		return list, split.ErrList
	}
	return list, nil
}

func invitation(text string) string {
	text = strings.TrimSpace(text)
	if u, err := url.Parse(text); err == nil && u.Scheme == "caelo" && u.Host == "add" {
		return u.Query().Get("url")
	}
	return text
}

func readQR(s string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return "", err
	}
	size, _, err := image.DecodeConfig(bytes.NewReader(b))
	if err != nil || int64(size.Width)*int64(size.Height) > 12000000 {
		return "", errors.New("image")
	}
	im, _, err := image.Decode(bytes.NewReader(b))
	if err != nil {
		return "", err
	}
	bitmap, err := gozxing.NewBinaryBitmapFromImage(im)
	if err != nil {
		return "", err
	}
	result, err := qrcode.NewQRCodeReader().Decode(bitmap, nil)
	if err != nil {
		return "", err
	}
	return invitation(result.GetText()), nil
}

func localConfig(raw, name string) (node, bool) {
	raw = strings.TrimSpace(raw)
	n := node{Config: raw}
	n.ID = key("local", raw)
	n.Local = true
	if strings.HasPrefix(raw, "vless://") {
		v, ok := parseRecord(record{Protocol: "vless", URI: raw, Tag: name})
		if !ok {
			return n, false
		}
		n.Kind, n.Name = v.Kind, v.Name
	} else {
		c, err := awg.Parse(raw)
		if err != nil || len(c.Addresses) == 0 || !c.Addresses[0].Is4() || c.MTU < 576 || c.MTU > 9000 {
			return n, false
		}
		if _, _, err := net.SplitHostPort(c.Peer.Endpoint); err != nil {
			return n, false
		}
		n.Name, n.Kind = label(name), "AmneziaWG"
		if len(c.Obfuscation) == 0 {
			n.Kind = "WireGuard"
		}
	}
	return n, true
}

func (a *agent) feature(ctx context.Context, r command) string {
	c := a.cfg
	v := strings.TrimSpace(r.Value)
	idx, err := strconv.Atoi(v)
	switch r.Action {
	case "engine":
		if a.src.platform != "OpenWrt" || (v != "go" && v != "standard" && v != "kernel") {
			return "Недоступный движок"
		}
		c.Engine = v
	case "gateway-mtu":
		if a.src.platform != "OpenWrt" || err != nil || !validMTU(idx) {
			return "Недоступное значение MTU"
		}
		c.GatewayMTU = idx
	case "language":
		if v != "en" && v != "ru" && v != "system" {
			return "Язык недоступен"
		}
		c.Language = v
	case "theme":
		if v != "dark" && v != "light" && v != "system" {
			return "Тема недоступна"
		}
		c.Theme = v
	case "log":
		c.Logging = v == "on"
		if !c.Logging {
			a.events = nil
		}
	case "clear":
		a.events = nil
		return ""
	case "daily":
		c.Daily = v == "on"
	case "preview", "resolve":
		if r.Action == "resolve" {
			dc, cancel := context.WithTimeout(ctx, 6*time.Second)
			defer cancel()
			ips, e := net.DefaultResolver.LookupHost(dc, v)
			if e != nil {
				return "Не удалось получить IP"
			}
			v = strings.Join(ips, ",")
		}
		a.preview = nil
		l, e := readList(ctx, v, r.Check)
		if e != nil {
			return "Не удалось прочитать список IPv4"
		}
		a.preview = &l
		return ""
	case "discard":
		a.preview = nil
		return ""
	case "list-find":
		addr, e := netip.ParseAddr(v)
		if e != nil || a.preview == nil {
			return "Укажите IP для поиска"
		}
		for _, s := range a.preview.Prefixes {
			if netip.MustParsePrefix(s).Contains(addr) {
				a.trial = "IP входит в " + s
				return ""
			}
		}
		a.trial = "IP вне списка"
		return ""
	case "list-save", "list-toggle", "list-delete", "list-refresh", "list-open":
		c.Lists = slices.Clone(c.Lists)
		if r.Action == "list-save" && v == "" {
			if a.preview == nil || len(c.Lists) >= 32 {
				return "Проверьте список"
			}
			c.Lists = append(c.Lists, *a.preview)
		} else {
			if err != nil || idx < 0 || idx >= len(c.Lists) {
				return "Нет такого списка"
			}
			l := &c.Lists[idx]
			switch r.Action {
			case "list-open":
				a.preview = l
				return ""
			case "list-save":
				if a.preview == nil {
					return "Нет списка"
				}
				*l = *a.preview
			case "list-toggle":
				l.Enabled = !l.Enabled
			case "list-delete":
				c.Lists = slices.Delete(c.Lists, idx, idx+1)
			case "list-refresh":
				if l.URL == "" {
					return "Нет ссылки"
				}
				refreshed, e := readList(ctx, l.URL, l.Name)
				if e != nil {
					return "Сохранён прежний список"
				}
				refreshed.Enabled = l.Enabled
				*l = refreshed
			}
		}
		if r.Action != "list-open" {
			if problem := c.validRoutes(); problem != "" {
				return problem
			}
		}
	case "local":
		n, ok := localConfig(v, r.Check)
		if !ok || len(c.Local) >= 64 {
			return "Проверьте конфигурацию"
		}
		if find(c.Local, n.ID).ID != "" {
			return "Уже добавлено"
		}
		c.Local = append(slices.Clone(c.Local), n)
	case "rename", "delete":
		i := slices.IndexFunc(c.Local, func(n node) bool { return n.ID == v })
		if i < 0 {
			return "Конфигурация не найдена"
		}
		c.Local = slices.Clone(c.Local)
		if r.Action == "rename" {
			c.Local[i].Name = label(r.Check)
		} else {
			c.Local = slices.Delete(c.Local, i, i+1)
			if c.Selected == v {
				c.Selected = ""
			}
		}
	case "remove-source":
		if err != nil || idx < 0 || idx > len(c.Extra) {
			return "Нет подписки"
		}
		if idx == 0 {
			if len(c.Extra) > 0 {
				for _, n := range c.Extra[0].Nodes {
					if c.Selected == key(c.Extra[0].URL, n.ID) {
						c.Selected = n.ID
						break
					}
				}
			}
			c.URL, c.Nodes, c.Revision, c.Due = "", nil, "", 0
			if len(c.Extra) > 0 {
				sub := c.Extra[0]
				c.URL, c.Nodes, c.Revision, c.Due = sub.URL, sub.Nodes, sub.Revision, sub.Due
				c.Extra = slices.Clone(c.Extra[1:])
			}
		} else {
			c.Extra = slices.Delete(slices.Clone(c.Extra), idx-1, idx)
		}
		if find(c.all(), c.Selected).ID == "" {
			c.Selected = ""
		}
	case "qr", "add":
		if r.Action == "qr" {
			v, err = readQR(v)
			if err != nil {
				return "QR-код не распознан"
			}
		}
		v = invitation(v)
		if c.URL == "" {
			return a.do(ctx, command{Action: "subscribe", Value: v})
		}
		if len(c.Extra) >= 7 || v == c.URL || slices.ContainsFunc(c.Extra, func(s saved) bool { return s.URL == v }) {
			return "Подписка уже добавлена или достигнут лимит"
		}
		nodes, rev, due, e := a.src.fetch(ctx, v)
		if e != nil {
			return "Не удалось получить подписку"
		}
		c.Extra = append(slices.Clone(c.Extra), saved{v, rev, due, nodes})
	case "mask":
		var m masking
		if json.Unmarshal([]byte(v), &m) != nil || !m.valid() {
			return "Неизвестный профиль"
		}
		if c.Mask != m {
			a.tested = ""
		}
		c.Mask = m
	case "probe", "probe-all", "discover":
		return a.begin(r.Action, v)
	default:
		return "Неизвестная команда"
	}
	if len(c.all()) == 0 {
		c.AutoStart = false
	}
	if a.commit(c) != nil {
		return "Не удалось сохранить настройки"
	}
	if r.Action == "list-save" {
		a.preview = nil
	}
	a.event(fmt.Sprintf("Настройки сохранены · %s", r.Action))
	return ""
}

func (a *agent) refreshExtra(ctx context.Context, force bool) bool {
	c := a.cfg
	c.Extra = slices.Clone(c.Extra)
	changed, ok := false, true
	for i, s := range c.Extra {
		if !force && time.Now().Unix() < s.Due {
			continue
		}
		nodes, rev, due, err := a.src.fetch(ctx, s.URL)
		if err != nil {
			ok = false
			continue
		}
		c.Extra[i] = saved{s.URL, rev, due, nodes}
		changed = true
	}
	if changed && a.commit(c) != nil {
		return false
	}
	return ok
}
