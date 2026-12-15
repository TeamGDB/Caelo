// Package split compiles local destination lists into routes. Imports run in
// the app, never in the privileged service or in the packet extension.
package split

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"strings"

	"go4.org/netipx"
)

const (
	MaxBytes    = 64 << 20
	MaxPrefixes = 8192
	maxEntries  = 250000
)

// Keep errors independent of file contents, addresses and download URLs.
var (
	ErrList   = errors.New("invalid_split_list")
	ErrLimit  = errors.New("split_limit")
	ErrRoutes = errors.New("invalid_split_routes")
)

type collection struct {
	set   netipx.IPSetBuilder
	count int
}

func parsePrefix(value string) (netip.Prefix, error) {
	if a, err := netip.ParseAddr(value); err == nil && a.Zone() == "" {
		a = a.Unmap()
		return netip.PrefixFrom(a, a.BitLen()), nil
	}
	p, err := netip.ParsePrefix(value)
	if err != nil || p.Addr().Is4In6() || p != p.Masked() {
		return netip.Prefix{}, ErrList
	}
	return p, nil
}

func (c *collection) add(item string, public bool) error {
	c.count++
	if c.count > maxEntries {
		return ErrLimit
	}
	p, err := parsePrefix(strings.TrimSpace(item))
	if err != nil || p.Bits() == 0 {
		return ErrList
	}
	// OpenCCK also records local answers from DNS. Never import those as
	// Internet services. Explicit private networks in custom lists are useful.
	if public && (!p.Addr().IsGlobalUnicast() || p.Addr().IsPrivate()) {
		return nil
	}
	c.set.AddPrefix(p)
	return nil
}

func (c *collection) finish() (*netipx.IPSet, error) {
	set, err := c.set.IPSet()
	if err != nil || len(set.Ranges()) == 0 {
		return nil, ErrList
	}
	if len(set.Ranges()) > MaxPrefixes {
		return nil, ErrLimit
	}
	prefixes := set.Prefixes()
	if len(prefixes) > MaxPrefixes {
		return nil, ErrLimit
	}
	// Check after folding adjacent ranges too (two halves make a default).
	for _, p := range prefixes {
		if p.Bits() == 0 {
			return nil, ErrList
		}
	}
	return set, nil
}

func (c *collection) addAll(items []string, public bool) error {
	for _, v := range items {
		if err := c.add(v, public); err != nil {
			return err
		}
	}
	return nil
}

// Import accepts OpenCCK service exports, filtered arrays, simple sing-box
// IP rules and line-oriented IP/CIDR lists. Reject a mixed or truncated list
// as a unit so that a failed refresh cannot silently change the policy.
func Import(r io.Reader) ([]netip.Prefix, error) {
	limited := &io.LimitedReader{R: r, N: MaxBytes + 1}
	input := bufio.NewReader(limited)
	if b, _ := input.Peek(3); bytes.Equal(b, []byte{0xef, 0xbb, 0xbf}) {
		input.Discard(3)
	}
	for {
		b, err := input.ReadByte()
		if err != nil {
			return nil, ErrList
		}
		if !strings.ContainsRune(" \r\n\t", rune(b)) {
			input.UnreadByte()
			break
		}
	}
	var c collection
	first, _ := input.Peek(1)
	if first[0] == '{' || first[0] == '[' {
		if err := c.readJSON(input); err != nil {
			return nil, err
		}
	} else {
		s := bufio.NewScanner(input)
		for s.Scan() {
			line, _, _ := strings.Cut(s.Text(), "#")
			for _, value := range strings.FieldsFunc(line, func(r rune) bool { return r == ',' || r == ' ' || r == '\t' || r == '\r' }) {
				if err := c.add(value, false); err != nil {
					return nil, err
				}
			}
		}
		if s.Err() != nil {
			return nil, ErrList
		}
	}
	if limited.N == 0 {
		return nil, ErrLimit
	}
	set, err := c.finish()
	if err != nil {
		return nil, err
	}
	return set.Prefixes(), nil
}

// Keep just one service in memory. Its domains, DNS suggestions, external
// source URLs and potentially millions of host records are never followed.
func (c *collection) readJSON(r io.Reader) error {
	d := json.NewDecoder(r)
	start, err := d.Token()
	if err != nil {
		return ErrList
	}
	for d.More() {
		if start == json.Delim('[') {
			var v string
			if d.Decode(&v) != nil {
				return ErrList
			}
			if err := c.add(v, false); err != nil {
				return err
			}
			continue
		}
		key, err := d.Token()
		if err != nil {
			return ErrList
		}
		switch key {
		case "version":
			var version int
			if d.Decode(&version) != nil || version < 1 {
				return ErrList
			}
		case "rules":
			if token, err := d.Token(); err != nil || token != json.Delim('[') {
				return ErrList
			}
			for d.More() {
				var rule map[string]json.RawMessage
				if d.Decode(&rule) != nil || len(rule) != 1 {
					return ErrList
				}
				if err := c.array(rule["ip_cidr"], false); err != nil {
					return err
				}
			}
			if _, err := d.Token(); err != nil {
				return ErrList
			}
		default:
			var raw json.RawMessage
			if d.Decode(&raw) != nil {
				return ErrList
			}
			if raw[0] == '[' {
				if err := c.array(raw, false); err != nil {
					return err
				}
			} else if err := c.service(raw); err != nil {
				return err
			}
		}
	}
	if _, err := d.Token(); err != nil {
		return ErrList
	}
	if _, err := d.Token(); err != io.EOF {
		return ErrList
	}
	return nil
}

func (c *collection) array(raw json.RawMessage, public bool) error {
	var entries []string
	if json.Unmarshal(raw, &entries) != nil || entries == nil {
		return ErrList
	}
	return c.addAll(entries, public)
}

func (c *collection) service(raw json.RawMessage) error {
	var service struct {
		V4      []string                       `json:"cidr4"`
		V6      []string                       `json:"cidr6"`
		IP4     json.RawMessage                `json:"ip4"`
		IP6     json.RawMessage                `json:"ip6"`
		Replace map[string]map[string][]string `json:"replace"`
	}
	if json.Unmarshal(raw, &service) != nil || (service.V4 == nil && service.V6 == nil && service.IP4 == nil && service.IP6 == nil) {
		return ErrList
	}
	family := func(cidrs []string, hosts json.RawMessage, replacements map[string][]string) error {
		if len(cidrs) == 0 && hosts != nil {
			return c.array(hosts, true)
		}
		for _, cidr := range cidrs {
			// replace is scoped to the service. An empty replacement removes
			// the entire prefix and must not be undone by merging its ip4/ip6.
			if narrower, ok := replacements[cidr]; ok {
				if narrower == nil {
					return ErrList
				}
				if err := c.addAll(narrower, true); err != nil {
					return err
				}
			} else if err := c.add(cidr, true); err != nil {
				return err
			}
		}
		return nil
	}
	if err := family(service.V4, service.IP4, service.Replace["cidr4"]); err != nil {
		return err
	}
	return family(service.V6, service.IP6, service.Replace["cidr6"])
}
