package split

import (
	"fmt"
	"net/netip"
	"slices"
	"strings"
	"testing"
)

func TestImport(t *testing.T) {
	for name, src := range map[string]string{
		"OpenCCK":  `{"one":{"cidr4":["192.0.2.0/24","198.51.100.0/24"],"replace":{"cidr4":{"192.0.2.0/24":["192.0.2.0/26"],"198.51.100.0/24":[]}},"ip4":["198.51.100.1"],"domains":["example.org"],"dns":["203.0.113.1"],"external":{"url":"https://example.invalid/"}},"two":{"cidr4":["192.0.2.64/26"],"cidr6":[],"ip6":["2001:db8::1"]}}`,
		"scoped":   `{"one":{"cidr4":["192.0.2.0/25"],"replace":{"cidr4":{"192.0.2.0/25":[]}}},"two":{"cidr4":["192.0.2.0/25"],"cidr6":["2001:db8::1/128"]}}`,
		"filtered": `{"one":["192.0.2.0/25","2001:db8::1"],"two":["192.0.2.1"]}`,
		"sing-box": `{"version":1,"rules":[{"ip_cidr":["192.0.2.0/25"]},{"ip_cidr":["2001:db8::1"]}]}`,
		"array":    `["192.0.2.0/25","2001:db8::1"]`,
		"text":     "\ufeff   # comment\r\n192.0.2.0/26,192.0.2.64/26 \n2001:db8::1 # test\n",
	} {
		t.Run(name, func(t *testing.T) {
			got, err := Import(strings.NewReader(src))
			if err != nil || fmt.Sprint(got) != "[192.0.2.0/25 2001:db8::1/128]" {
				t.Fatalf("%v %v", got, err)
			}
		})
	}
}

func TestRejectInvalidLists(t *testing.T) {
	for _, input := range []string{"", " ", "[]", "{}", "0.0.0.0/0", "::/0", "0.0.0.0/1 128.0.0.0/1", "192.0.2.1/24", "192.0.2.1\nnot-an-ip", "fe80::1%en0", "<html>error</html>",
		`[null]`, `["192.0.2.1"]true`, `{"a":["192.0.2.1"]`, `{"one":{"cidr4":["192.0.2.0/24"],"ip4":["192.0.2.3"],"replace":{"cidr4":{"192.0.2.0/24":[]}}}}`,
		`{"rules":[{"domain_suffix":["example.org"]}]}`, `{"rules":[{"ip_cidr":["192.0.2.0/24"],"invert":true}]}`, `{"one":{"ip4":["127.0.0.1"]}}`} {
		if _, err := Import(strings.NewReader(input)); err == nil {
			t.Errorf("accepted %q", input)
		}
	}
}

func TestTooManyRoutes(t *testing.T) {
	var b strings.Builder
	for i := 0; i <= MaxPrefixes; i++ {
		fmt.Fprintf(&b, "2001:db8::%x\n", i*2)
	}
	if _, err := Import(strings.NewReader(b.String())); err != ErrLimit {
		t.Fatal(err)
	}
}

func matches(routes []netip.Prefix, addr netip.Addr) bool {
	return slices.ContainsFunc(routes, func(p netip.Prefix) bool { return p.Contains(addr) })
}

func TestPlan(t *testing.T) {
	net := Network{Addresses: []string{"192.0.2.2/32", "2001:db8::1"}, Allowed: []string{"192.0.2.0/24", "2001:db8::/32"}, DNS: []string{"192.0.2.3", "2001:db8::3", "203.0.113.12"}}
	for _, exclusions := range []bool{false, true} {
		net.Exclusions = exclusions
		for _, mode := range []string{Only, Direct} {
			policy := Policy{Mode: mode, Prefixes: []string{"192.0.2.0/25", "2001:db8::/64", "203.0.113.0/24"}}
			plan, err := policy.Routes(net)
			if err != nil {
				t.Fatal(err)
			}
			if !exclusions && len(plan.Excluded) > 0 {
				t.Fatal("unexpected exclusions")
			}
			for s, want := range map[string]bool{
				"192.0.2.1": mode == Only, "192.0.2.3": true, "192.0.2.254": mode == Direct, "203.0.113.1": false,
				"2001:db8::2": mode == Only, "2001:db8::3": true, "2001:db8:1::1": mode == Direct, "203.0.113.12": false,
			} {
				ip := netip.MustParseAddr(s)
				if got := matches(plan.Included, ip) && !matches(plan.Excluded, ip); got != want {
					t.Errorf("%s exclusions=%v %s got %v", mode, exclusions, s, got)
				}
			}
		}
	}
}

func TestSingleStack(t *testing.T) {
	net := Network{Addresses: []string{"192.0.2.2"}, Allowed: []string{"0.0.0.0/0", "::/0"}, DNS: []string{"192.0.2.3"}}
	for _, policy := range []Policy{{Mode: Only}, {Mode: Only, Prefixes: []string{"2001:db8::/32"}}, {Mode: Direct, Prefixes: []string{"0.0.0.0/0"}}, {Mode: "?", Prefixes: []string{"192.0.2.1"}}} {
		if _, err := policy.Routes(net); err == nil {
			t.Errorf("accepted %+v", policy)
		}
	}
	plan, err := (Policy{Mode: Only, Prefixes: []string{"203.0.113.0/24", "2001:db8::/32"}}).Routes(net)
	if err != nil || fmt.Sprint(plan.Included) != "[192.0.2.3/32 203.0.113.0/24]" {
		t.Fatal(plan, err)
	}
}
