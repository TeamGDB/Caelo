// Package zapret2 holds local, transport-specific connection profiles.
// It has no dependency on a tunnel protocol, system driver or subscription.
package zapret2

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"sort"
	"strings"
)

const (
	Prefix       = "caelo-mask/1 "
	LegacyPrefix = "caelo-awg-start/1\n"
	LegacyUDP    = "udplen-jumbo-only-delay"
	DefaultUDP   = "udplen-jumbo-late"
	DefaultTCP   = "tcp-split"
)

//go:embed profiles.json
var catalogJSON []byte

// Stream selects either Xray's native fragmenter or the local split adapter.
type Stream struct {
	Size        int      `json:"size"`
	Pieces      int      `json:"pieces"`
	Delay       int      `json:"delay"`
	Method      string   `json:"method"`
	Positions   []string `json:"positions"`
	Writes      int      `json:"writes"`
	IdleSeconds int      `json:"idleSeconds"`
	SharedXHTTP bool     `json:"sharedXHTTP"`
}

type profile struct {
	ID  string    `json:"id"`
	RU  string    `json:"ru"`
	EN  string    `json:"en"`
	UDP *strategy `json:"udp"`
	TCP *Stream   `json:"tcp"`
}

var catalog = func() map[string]profile {
	var all []profile
	dec := json.NewDecoder(bytes.NewReader(catalogJSON))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&all); err != nil {
		panic(err)
	}
	entries := make(map[string]profile, len(all))
	for _, p := range all {
		if p.ID == "" || p.ID == "off" || p.RU == "" || p.EN == "" || entries[p.ID].ID != "" || (p.TCP == nil) == (p.UDP == nil) {
			panic("invalid built-in profile " + p.ID)
		}
		if s := p.TCP; s != nil && !s.valid() {
			panic("invalid built-in TCP profile")
		}
		if p.UDP != nil && !p.UDP.valid() {
			panic("invalid built-in UDP profile " + p.ID)
		}
		entries[p.ID] = p
	}
	return entries
}()

func Names() []string {
	out := make([]string, 0, len(catalog))
	for id := range catalog {
		out = append(out, id)
	}
	sort.Strings(out)
	return out
}

// Selection travels with one runtime copy of a node. Empty fields mean
// off. Only identifiers are accepted across the process boundary.
type Selection struct {
	UDP string
	TCP string
}

func (s Selection) Stream() (Stream, bool) {
	p := catalog[s.TCP].TCP
	if p == nil {
		return Stream{}, false
	}
	out := *p
	out.Positions = append([]string(nil), p.Positions...)
	return out, true
}

func (s Selection) Wrap(text string) string {
	if s == (Selection{}) {
		return text
	}
	udp, tcp := s.UDP, s.TCP
	if udp == "" {
		udp = "off"
	}
	if tcp == "" {
		tcp = "off"
	}
	return Prefix + udp + " " + tcp + "\n" + text
}

var ErrProfile = errors.New("unknown or incompatible masking profile")

func Unwrap(text string) (string, Selection, error) {
	if body, ok := strings.CutPrefix(text, LegacyPrefix); ok {
		return body, Selection{UDP: LegacyUDP}, nil
	}
	if !strings.HasPrefix(text, "caelo-mask/") {
		return text, Selection{}, nil
	}
	line, body, ok := strings.Cut(text, "\n")
	if !ok || len(line) > 128 || body == "" || !strings.HasPrefix(line, Prefix) || strings.HasPrefix(body, "caelo-mask/") || strings.HasPrefix(body, LegacyPrefix) {
		return "", Selection{}, ErrProfile
	}
	u, t, ok := strings.Cut(line[len(Prefix):], " ")
	if !ok || (u != "off" && catalog[u].UDP == nil) || (t != "off" && catalog[t].TCP == nil) {
		return "", Selection{}, ErrProfile
	}
	if u == "off" {
		u = ""
	}
	if t == "off" {
		t = ""
	}
	return body, Selection{UDP: u, TCP: t}, nil
}

// ForTrial resolves one CLI choice and rejects a mismatched transport.
func ForTrial(id string, stream bool) (Selection, error) {
	if id == "baseline" {
		return Selection{}, nil
	}
	if stream {
		if id == "app" {
			id = DefaultTCP
		}
		if catalog[id].TCP != nil {
			return Selection{TCP: id}, nil
		}
	} else {
		if id == "app" {
			id = DefaultUDP
		}
		if catalog[id].UDP != nil {
			return Selection{UDP: id}, nil
		}
	}
	return Selection{}, ErrProfile
}

// DisplayName возвращает подпись встроенного профиля без параметров транспорта.
func DisplayName(id string) (string, string) {
	p := catalog[id]
	return p.RU, p.EN
}
