package main

import (
	"context"
	"errors"
	"testing"
	"testing/synctest"
)

func TestSpeedIsBoundToOneProfile(t *testing.T) {
	a, ctrl := setup(t)
	n := node{choice: choice{ID: "first", Kind: "AmneziaWG"}, Config: "one"}
	a.cfg.Nodes = []node{n, {choice: choice{ID: "second"}, Config: "two"}, {choice: choice{ID: "pending"}}}
	synctest.Test(t, func(t *testing.T) {
		send := func(action, id string) string {
			a.mu.Lock()
			defer a.mu.Unlock()
			return a.do(t.Context(), command{Action: action, Value: id})
		}
		reject := func(id string) {
			t.Helper()
			if send("speed", id) == "" {
				t.Fatal("неожиданный замер", id)
			}
		}
		speed := func() {
			t.Helper()
			if msg := send("speed", "first"); msg != "" {
				t.Fatal(msg)
			}
			synctest.Wait()
		}
		var live bool
		a.speedTest = func(_ context.Context, raw string, active bool) (float64, error) {
			if raw == "" {
				t.Error("нужен конфиг")
			}
			live = active
			return 120.5, nil
		}
		reject("")
		reject("pending")
		reject("missing")
		speed()
		s := a.snapshot("")
		if live || s.Running || s.Choices[0].Mbps != 120.5 || s.Choices[0].SpeedAt == 0 || s.Choices[1].Mbps != 0 || !s.Choices[2].Pending {
			t.Fatal("неверный результат")
		}
		a.cfg.Nodes[0].Config = "changed"
		if a.snapshot("").Choices[0].Mbps != 0 {
			t.Fatal("старый результат после смены профиля")
		}
		a.cfg.Nodes[0] = n
		a.current = n
		a.wanted = true
		ctrl.status.Up = true
		reject("second")
		reject("first")
		a.link.verified = 1
		a.cfg.Mode = "only"
		reject("first")
		a.cfg.Mode = "off"
		a.missed = 1
		reject("first")
		a.missed = 0
		speed()
		if !live || !a.wanted || len(ctrl.calls) != 0 {
			t.Fatal("тест переключил туннель")
		}
		a.speedTest = func(_ context.Context, _ string, _ bool) (float64, error) { return 0, errors.New("fail") }
		speed()
		if a.speeds["first"].mbps != 0 || a.measuring || a.cancel != nil {
			t.Fatal("ошибочный замер")
		}
		a.speedTest = func(ctx context.Context, _ string, _ bool) (float64, error) { <-ctx.Done(); return 5, nil }
		for _, action := range []string{"cancel", "off"} {
			speed()
			reject("first")
			if !a.measuring || send(action, "") != "" {
				t.Fatal(action)
			}
			synctest.Wait()
			if a.measuring || a.speeds["first"].mbps != 0 || a.trial != "Проверка отменена" {
				t.Fatal("отмена", action)
			}
		}
		if ctrl.status.Up || a.wanted {
			t.Fatal("VPN должен отключиться")
		}
	})
}
