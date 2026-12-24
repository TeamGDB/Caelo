package main

import (
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
	"testing"
	"time"
)

func TestWakeRequiresTraffic(t *testing.T) {
	a, f := setup(t)
	now := time.Now()
	a.cfg.Nodes = []node{{choice: choice{ID: "first"}, Config: "one"}, {choice: choice{ID: "second"}, Config: "two"}}
	a.cfg.Selected = "first"
	a.wanted = true
	a.current = a.cfg.Nodes[0]
	f.status = systunnel.Status{Up: true, Protocol: "AmneziaWG", HandshakeUnix: now.Unix()}
	a.link = linkState{first: true, route: "wifi", verified: now.Add(-time.Minute).Unix()}
	a.internet = func() bool { return false }
	a.nextHealth = now.Add(time.Hour)
	a.changed(now, 20*time.Second, "wifi")
	if a.snapshot("").Up {
		t.Fatal("нет подтверждения трафика после сна")
	}
	a.step(now.Add(4 * time.Second))
	if len(f.calls) != 0 || a.snapshot("").Up {
		t.Fatal("слишком рано")
	}
	a.step(now.Add(10 * time.Second))
	if len(f.calls) != 1 || f.calls[0] != "one" || a.snapshot("").Up {
		t.Fatal("нужно восстановить и проверить закреплённый узел")
	}
	a.internet = func() bool { return true }
	a.step(now.Add(12 * time.Second))
	if !a.snapshot("").Up {
		t.Fatal("не подтверждено")
	}
	a.changed(now, 20*time.Second, "other")
	if a.snapshot("").Up {
		t.Fatal("смена шлюза")
	}
}

func TestMeterReset(t *testing.T) {
	var m meter
	now := time.Now()
	m.sample(now, 100, 200)
	m.sample(now.Add(2*time.Second), 300, 400)
	if m.Down != 100 || m.Up != 100 {
		t.Fatal(m)
	}
	m.sample(now.Add(time.Minute), 20, 60)
	if m.Down != 0 || m.Up != 0 {
		t.Fatal(m)
	}
}
