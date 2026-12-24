//go:build linux

package main

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/protocol"
	"github.com/TeamGDB/Caelo/core/internal/version"
)

const limit = 4 << 20

// Публичная часть ответа никогда не содержит ссылку, конфиг или ключ устройства.
type choice struct {
	Pending     bool    `json:"pending,omitempty"`
	Mbps        float64 `json:"mbps,omitempty"`
	SpeedAt     int64   `json:"speedAt,omitempty"`
	Country     string  `json:"country,omitempty"`
	Description string  `json:"description,omitempty"`
	Local       bool    `json:"local,omitempty"`
	Probe       int64   `json:"probe,omitempty"`
	Profile     string  `json:"profile,omitempty"`
	ID          string  `json:"id"`
	Name        string  `json:"name"`
	Kind        string  `json:"kind"`
}

type node struct {
	choice
	Config string
	Grant  string
	Source int
}

type record struct {
	ID, Tag, Protocol, URI, Country, Description string
	Endpoint                                     json.RawMessage
	Maintenance                                  bool
}

type catalog struct {
	Version string
	Servers []struct {
		ID, Name string
		Ready    bool
	}
}

type source struct {
	client           *http.Client
	device, platform string
}

func key(kind, id string) string {
	return fmt.Sprintf("%x", sha256.Sum256([]byte(kind+"|"+id)))[:24]
}

func label(name string) string {
	name = strings.Join(strings.Fields(name), " ")
	if name == "" || strings.Contains(name, "://") {
		return "Сервер"
	}
	if r := []rune(name); len(r) > 80 {
		return string(r[:80])
	}
	return name
}

func parseRecord(r record) (node, bool) {
	if r.Maintenance {
		return node{}, false
	}
	var n node
	if len(r.Country) == 2 {
		n.Country = strings.ToUpper(r.Country)
	}
	if r.Description != "" {
		n.Description = label(r.Description)
	}
	switch {
	case len(r.Endpoint) > 0 && string(r.Endpoint) != "null" && r.URI == "":
		var e awg.Endpoint
		if json.Unmarshal(r.Endpoint, &e) != nil || e.Type != awg.EndpointType {
			return n, false
		}
		n.Config = string(r.Endpoint)
		if cfg, err := awg.Parse(n.Config); err != nil || cfg.MTU < 576 || cfg.MTU > 9000 || !cfg.Addresses[0].Is4() {
			return n, false
		}
		n.Name, n.Kind = label(e.Tag), "AmneziaWG"
	case r.Protocol == "vless" && strings.HasPrefix(r.URI, "vless://"):
		cfg, err := protocol.Parse(r.URI)
		if err != nil {
			return n, false
		}
		if r.Tag == "" {
			if u, err := url.Parse(r.URI); err == nil {
				r.Tag = u.Fragment
			}
		}
		n.Config, n.Name, n.Kind = r.URI, label(r.Tag), strings.ToUpper(strings.ReplaceAll(cfg.Describe().Variant, "-", " "))
	default:
		return n, false
	}
	if r.ID == "" {
		r.ID = n.Config
	}
	n.ID = key("node", r.ID)
	return n, true
}

func parseDocument(data []byte, state catalog) ([]node, error) {
	var doc struct {
		Nodes     []record
		Endpoints []json.RawMessage
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		text := strings.TrimSpace(string(data))
		if !strings.Contains(text, "vless://") {
			for _, codec := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
				if b, e := codec.DecodeString(strings.Join(strings.Fields(text), "")); e == nil {
					text = string(b)
					break
				}
			}
		}
		for _, line := range strings.Split(text, "\n") {
			if link := strings.TrimSpace(line); strings.HasPrefix(link, "vless://") {
				doc.Nodes = append(doc.Nodes, record{Protocol: "vless", URI: link})
			}
		}
		if len(doc.Nodes) == 0 {
			return nil, errors.New("document")
		}
	}
	for _, e := range doc.Endpoints {
		doc.Nodes = append(doc.Nodes, record{Endpoint: e})
	}
	var out []node
	seen := map[string]bool{}
	for _, r := range doc.Nodes {
		if n, ok := parseRecord(r); ok && !seen[n.ID] {
			out = append(out, n)
			seen[n.ID] = true
		}
	}
	for _, s := range state.Servers {
		if !s.Ready && s.ID != "" && s.ID != "." && s.ID != ".." && !strings.ContainsAny(s.ID, "/?#%\\") {
			out = append(out, node{choice: choice{ID: key("grant", s.ID), Name: label(s.Name), Kind: "AmneziaWG · добавить"}, Grant: s.ID})
		}
	}
	if len(out) == 0 || len(out) > 1024 {
		return nil, errors.New("empty")
	}
	return out, nil
}

func (s source) request(ctx context.Context, raw, suffix string) ([]byte, http.Header, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.Fragment != "" {
		return nil, nil, errors.New("url")
	}
	method := http.MethodGet
	if suffix != "" {
		if strings.HasPrefix(suffix, "servers/") {
			method = http.MethodPost
		}
		u.Path = strings.TrimRight(u.Path, "/") + "/" + suffix
		u.RawPath = ""
	}
	req, err := http.NewRequestWithContext(ctx, method, u.String(), nil)
	if err != nil {
		return nil, nil, errors.New("request")
	}
	req.Header.Set("Accept", "application/vnd.caelo.subscription+json;version=2, application/vnd.caelo.subscription+json;q=0.9, application/json;q=0.8, text/plain;q=0.7")
	req.Header.Set("User-Agent", "Caelo/"+version.Version)
	req.Header.Set("X-Caelo-Device", s.device)
	req.Header.Set("X-Caelo-Device-Name", url.PathEscape(s.platform))
	req.Header.Set("X-Caelo-Platform", "linux "+s.platform)
	req.Header.Set("X-Caelo-Capabilities", strings.Join(append([]string{"subscription-v2"}, protocol.Capabilities()...), ", "))
	client := *s.client
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	resp, err := client.Do(req)
	if err != nil {
		return nil, nil, errors.New("network")
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, resp.Header, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil || len(b) > limit {
		return nil, nil, errors.New("size")
	}
	return b, resp.Header, nil
}

func (s source) state(ctx context.Context, raw string) catalog {
	var c catalog
	if b, _, err := s.request(ctx, raw, "state"); err == nil && json.Unmarshal(b, &c) == nil {
		return c
	}
	return catalog{}
}

func (s source) fetch(ctx context.Context, raw string) ([]node, string, int64, error) {
	b, h, err := s.request(ctx, raw, "")
	if err != nil {
		return nil, "", 0, err
	}
	state := s.state(ctx, raw)
	nodes, err := parseDocument(b, state)
	hours, _ := strconv.Atoi(h.Get("profile-update-interval"))
	if hours < 1 || hours > 24*30 {
		hours = 12
	}
	return nodes, state.Version, time.Now().Add(time.Duration(hours) * time.Hour).Unix(), err
}
