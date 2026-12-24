//go:build linux && routertest

package main

import (
	"os"
	"testing"
)

// На реальном роутере разрешено прочитать состояние и построить пробную
// конфигурацию в памяти. Список nft и файл прошивки остаются неизменными.
func TestRouterInventory(t *testing.T) {
	m := policyManager{path: "/etc/config/route_policy", run: runPolicy}
	p, err := m.read(t.Context(), "")
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("видимых устройств %d, выбрано %d", len(p.Clients), len(p.rule.MACs))
	for _, c := range p.Clients {
		if c.Selected || c.Conflict {
			continue
		}
		next, err := editClients(p.file, p.rule, append(p.rule.MACs, c.MAC))
		if err != nil {
			t.Fatal(err)
		}
		dir := t.TempDir()
		if err = os.WriteFile(dir+"/route_policy", next, 0600); err != nil {
			t.Fatal(err)
		}
		if _, err = runPolicy(t.Context(), "/sbin/uci", "-c", dir, "-t", dir, "show", "route_policy"); err != nil {
			t.Fatal(err)
		}
		t.Log("прошивка прочитала копию изменённого правила")
		return
	}
}
