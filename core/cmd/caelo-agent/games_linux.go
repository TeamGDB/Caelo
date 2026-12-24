package main

import (
	"context"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Настройки содержат только явно выбранные AppID. Названия берём из Steam
// при открытии экрана, список запущенных игр не пишем на диск и в журнал.
type gameMonitor struct {
	running           []uint32
	next, idleSince   time.Time
	owned, suppressed bool
}

func appID(value string) uint32 {
	n, err := strconv.ParseUint(strings.TrimSpace(value), 10, 32)
	if err != nil || n == 0 || n == 769 || n == 0xffffffff {
		return 0
	}
	return uint32(n)
}

func focusableApps(raw string) ([]uint32, bool) {
	prop, list, ok := strings.Cut(strings.TrimSpace(raw), " = ")
	if !ok || prop != "GAMESCOPE_FOCUSABLE_APPS(CARDINAL)" {
		return nil, false
	}
	out := []uint32{}
	for _, v := range strings.Split(list, ",") {
		v = strings.TrimSpace(v)
		if v == "769" || v == "0" {
			continue
		}
		id := appID(v)
		if id == 0 {
			return nil, false
		}
		if !slices.Contains(out, id) {
			out = append(out, id)
		}
	}
	return out, true
}

func launched(ctx context.Context) ([]uint32, bool) {
	ctx, cancel := context.WithTimeout(ctx, 750*time.Millisecond)
	defer cancel()
	cmd := exec.CommandContext(ctx, "/usr/bin/xprop", "-root", "GAMESCOPE_FOCUSABLE_APPS")
	cmd.Env = append(os.Environ(), "DISPLAY=:0", "LC_ALL=C")
	b, err := cmd.Output()
	if err != nil {
		return nil, false
	}
	return focusableApps(string(b))
}

func (a *agent) changeGames(ctx context.Context, r command) string {
	if a.src.platform != "Steam Deck" {
		return "Доступно на Steam Deck"
	}
	if r.Action == "games-scan" {
		ids, ok := launched(ctx)
		if !ok {
			return "Откройте игровой режим Steam"
		}
		a.games.running = ids
		return ""
	}
	id := appID(r.Value)
	if id == 0 {
		return "Проверьте AppID игры"
	}
	c := a.cfg
	c.Games = slices.Clone(c.Games)
	if r.Action == "game-add" {
		if len(c.all()) == 0 {
			return "Добавьте подписку"
		}
		if slices.Contains(c.Games, id) {
			return ""
		}
		if len(c.Games) >= 128 {
			return "Можно выбрать до 128 игр"
		}
		c.Games = append(c.Games, id)
	} else {
		c.Games = slices.DeleteFunc(c.Games, func(n uint32) bool { return n == id })
	}
	if err := a.commit(c); err != nil {
		return "Не удалось сохранить выбор игр"
	}
	if len(c.Games) == 0 {
		a.games.suppressed = false
	}
	a.games.next = time.Time{}
	return ""
}

func (a *agent) watchGames(ctx context.Context, now time.Time) {
	g := &a.games
	if a.src.platform != "Steam Deck" || now.Before(g.next) || len(a.cfg.Games) == 0 && !g.owned {
		return
	}
	g.next = now.Add(4 * time.Second)
	ids, ok := launched(ctx)
	if !ok {
		// Потеря связи с Gamescope при пробуждении не означает закрытие игры.
		g.idleSince = time.Time{}
		return
	}
	a.handleGames(ctx, now, ids)
}

func (a *agent) handleGames(ctx context.Context, now time.Time, ids []uint32) {
	g := &a.games
	g.running = ids
	for _, id := range ids {
		if !slices.Contains(a.cfg.Games, id) {
			continue
		}
		g.idleSince = time.Time{}
		if !g.suppressed && !a.wanted && a.cancel == nil {
			if problem := a.do(ctx, command{Action: "on"}); problem == "" && a.wanted {
				g.owned = true
				a.event("Автоподключение для игры")
			} else if problem != "" {
				a.message = problem
			}
		}
		return
	}
	if g.idleSince.IsZero() {
		g.idleSince = now
	}
	// Лаунчер и игра могут по очереди убирать свои окна из Gamescope.
	if now.Sub(g.idleSince) < 15*time.Second || a.cancel != nil {
		return
	}
	if g.owned && a.wanted {
		if a.do(ctx, command{Action: "off"}) != "" {
			return
		}
	}
	g.owned, g.suppressed = false, false
}
