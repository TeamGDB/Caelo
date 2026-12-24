package main

import (
	"os"
	"slices"
	"testing"
	"time"
)

func TestGameTrigger(t *testing.T) {
	a, ctrl := setup(t)
	a.internet = func() bool { return true }
	a.cfg.Nodes = []node{{choice: choice{ID: "first"}, Config: "one"}}
	a.cfg.Selected = "first"
	send := func(action, id string) string { return a.do(t.Context(), command{Action: action, Value: id}) }
	for _, s := range []string{"", "0", "769", "-1", "1;2", "4294967296"} {
		if send("game-add", s) == "" {
			t.Fatal(s)
		}
	}
	for _, s := range []string{"44", "44", "3700000000"} {
		if send("game-add", s) != "" {
			t.Fatal(s)
		}
	}
	b, err := openAgent(t.TempDir()+"/blank", "OpenWrt", ctrl)
	if err != nil || b.do(t.Context(), command{Action: "game-add", Value: "22"}) == "" {
		t.Fatal("неверная платформа", err)
	}
	if len(a.cfg.Games) != 2 {
		t.Fatal("повтор")
	}
	now := time.Now()
	tick := func(at int, ids ...uint32) { a.handleGames(t.Context(), now.Add(time.Duration(at)*time.Second), ids) }
	tick(1, 11)
	if a.wanted {
		t.Fatal("ненужная игра")
	}
	tick(2, 44)
	if !a.games.owned || !a.wanted || len(ctrl.calls) != 1 {
		t.Fatal("нет запуска")
	}
	tick(4)
	tick(10, 3700000000)
	tick(20)
	tick(31)
	if !a.wanted {
		t.Fatal("рано отключился")
	}
	tick(36)
	if a.wanted || ctrl.status.Up {
		t.Fatal("игра закрыта")
	}
	if send("on", "") != "" {
		t.Fatal("вручную")
	}
	tick(37, 44)
	tick(38)
	tick(56)
	if !a.wanted || a.games.owned {
		t.Fatal("отключил ручное соединение")
	}
	tick(57, 44)
	if send("off", "") != "" {
		t.Fatal("вручную")
	}
	tick(80, 44)
	if a.wanted {
		t.Fatal("отмена не сработала")
	}
	tick(81)
	tick(99)
	tick(120, 44)
	if !a.wanted || !a.games.owned {
		t.Fatal("повторный запуск")
	}
	if send("game-remove", "44") != "" || !slices.Equal(a.cfg.Games, []uint32{3700000000}) {
		t.Fatal("удаление")
	}
	tick(130, 44)
	tick(150, 44)
	if a.wanted {
		t.Fatal("игра удалена")
	}
	if send("forget", "") != "" || len(a.cfg.Games) != 0 {
		t.Fatal("очистка")
	}
}
func TestGamescope(t *testing.T) {
	for _, s := range []string{"", "GAMESCOPE_FOCUSABLE_APPS: not found.", "OTHER = 769", "GAMESCOPE_FOCUSABLE_APPS(CARDINAL) = bad"} {
		if _, ok := focusableApps(s); ok {
			t.Fatal(s)
		}
	}
	ids, ok := focusableApps("GAMESCOPE_FOCUSABLE_APPS(CARDINAL) = 769, 440, 3700000000, 440\n")
	if !ok || !slices.Equal(ids, []uint32{440, 3700000000}) {
		t.Fatal(ids)
	}
	if ids, ok = focusableApps("GAMESCOPE_FOCUSABLE_APPS(CARDINAL) = 769"); !ok || len(ids) != 0 {
		t.Fatal("фон")
	}
}
func TestLiveGamescope(t *testing.T) {
	if os.Getenv("CAELO_TEST_DECK") != "1" {
		t.Skip("требуется игровой режим SteamOS")
	}
	a, f := setup(t)
	ids, ok := launched(t.Context())
	if !ok || len(ids) == 0 {
		t.Fatal("нет запущенной игры")
	}
	a.cfg.Nodes = []node{{choice: choice{ID: "test"}, Config: "dummy"}}
	a.cfg.Games = ids
	a.watchGames(t.Context(), time.Now())
	if !a.games.owned || len(f.calls) != 1 {
		t.Fatal("не сработало")
	}
	t.Log("игра обнаружена, вызов принят тестовой службой")
}
