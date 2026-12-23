package split

import (
	"net/netip"

	"go4.org/netipx"
)

const (
	Direct = "direct"
	Only   = "only"
)

// Policy is the sole list data that crosses the app boundary. Revalidate it
// here as the desktop service accepts requests from a less privileged user.
type Policy struct {
	Mode     string   `json:"mode"`
	Prefixes []string `json:"prefixes"`
}

type Network struct {
	Allowed    []string `json:"allowed_ips"`
	Addresses  []string `json:"addresses"`
	DNS        []string `json:"dns"`
	Exclusions bool     `json:"exclusions"`
}

type Plan struct {
	Included []netip.Prefix `json:"included"`
	Excluded []netip.Prefix `json:"excluded"`
}

// Routes only narrows routes the tunnel can actually carry. The peer's
// cryptographic allowed IPs are unchanged. Keep configured resolvers in the
// tunnel, including when a bypass list contains a parent network.
func (policy Policy) Routes(network Network) (Plan, error) {
	if (policy.Mode != Only && policy.Mode != Direct) || len(policy.Prefixes) > MaxPrefixes {
		return Plan{}, ErrRoutes
	}
	var list collection
	if err := list.addAll(policy.Prefixes, false); err != nil {
		return Plan{}, err
	}
	selected, err := list.finish()
	if err != nil {
		return Plan{}, err
	}
	var v4, v6 bool
	for _, s := range network.Addresses {
		addr, err := netip.ParseAddr(s)
		if err != nil {
			p, err := netip.ParsePrefix(s)
			if err != nil {
				return Plan{}, ErrRoutes
			}
			addr = p.Addr()
		}
		if addr.Unmap().Is4() {
			v4 = true
		} else {
			v6 = true
		}
	}
	var base netipx.IPSetBuilder
	for _, s := range network.Allowed {
		p, err := parsePrefix(s)
		if err != nil {
			return Plan{}, ErrRoutes
		}
		if (v4 && p.Addr().Is4()) || (v6 && p.Addr().Is6()) {
			base.AddPrefix(p)
		}
	}
	allowed, err := base.IPSet()
	if err != nil || !allowed.Overlaps(selected) {
		return Plan{}, ErrRoutes
	}
	var matches netipx.IPSetBuilder
	matches.AddSet(selected)
	matches.Intersect(allowed)
	for _, s := range network.DNS {
		ip, err := netip.ParseAddr(s)
		if err != nil {
			return Plan{}, ErrRoutes
		}
		ip = ip.Unmap()
		if !allowed.Contains(ip) {
			continue
		}
		if policy.Mode == Only {
			matches.Add(ip)
		} else {
			matches.Remove(ip)
		}
	}
	picked, err := matches.IPSet()
	if err != nil {
		return Plan{}, ErrRoutes
	}
	var plan Plan
	if policy.Mode == Only {
		plan.Included = picked.Prefixes()
	} else {
		base.RemoveSet(picked)
		rest, err := base.IPSet()
		if err != nil || len(rest.Ranges()) == 0 {
			return Plan{}, ErrRoutes
		}
		if network.Exclusions {
			plan.Included = allowed.Prefixes()
			plan.Excluded = picked.Prefixes()
		} else {
			// Windows, Linux and older Android only need routes on the VPN
			// interface. Its removal also removes all of these routes.
			plan.Included = rest.Prefixes()
		}
	}
	if len(plan.Included) == 0 {
		return Plan{}, ErrRoutes
	}
	if len(plan.Included)+len(plan.Excluded) > 65536 {
		return Plan{}, ErrLimit
	}
	return plan, nil
}
