package main

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/probe"
	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

type masking struct {
	Enabled bool   `json:"enabled"`
	Auto    bool   `json:"auto"`
	Stable  bool   `json:"stable"`
	UDP     string `json:"udp"`
	TCP     string `json:"tcp"`
}

type maskOption struct {
	ID  string `json:"id"`
	RU  string `json:"ru"`
	EN  string `json:"en"`
	TCP bool   `json:"tcp"`
}

var profiles = func() []maskOption {
	var out []maskOption
	for _, id := range zapret2.Names() {
		ru, en := zapret2.DisplayName(id)
		_, err := zapret2.ForTrial(id, true)
		out = append(out, maskOption{id, ru, en, err == nil})
	}
	return out
}()

func (m masking) valid() bool {
	_, u := zapret2.ForTrial(m.UDP, false)
	_, t := zapret2.ForTrial(m.TCP, true)
	return u == nil && t == nil
}

func (n node) tcp() bool { return strings.HasPrefix(n.Kind, "VLESS") }

func (c settings) candidates(n node, all bool) []string {
	if !c.Mask.Enabled && !all {
		return []string{"baseline"}
	}
	id := c.Mask.UDP
	if n.tcp() {
		id = c.Mask.TCP
	}
	if id == "" {
		id = "app"
	}
	if !all && !c.Mask.Auto {
		return []string{id}
	}
	var out []string
	add := func(next string) {
		if next != "" && !slices.Contains(out, next) {
			out = append(out, next)
		}
	}
	add(c.Picks[n.ID])
	add(id)
	add("baseline")
	for _, p := range profiles {
		if p.TCP == n.tcp() {
			add(p.ID)
		}
	}
	if !all {
		out = out[:min(4, len(out))]
	}
	return out
}

func wrapped(n node, id string) (string, error) {
	sel, err := zapret2.ForTrial(id, n.tcp())
	if err != nil {
		return "", err
	}
	return sel.Wrap(n.Config), nil
}

func measure(ctx context.Context, raw string, stable bool) (int64, bool) {
	opts := probe.Options{Timeout: 7 * time.Second, NoRedirect: true, MeasureLatency: true}
	var result *probe.Result
	var err error
	if stable {
		result, err = probe.RunStable(ctx, raw, opts, nil)
	} else {
		result, err = probe.RunContext(ctx, raw, opts)
	}
	if err != nil || result == nil || !strings.HasPrefix(result.Status, "2") {
		return -1, false
	}
	if result.LatencyMs != nil {
		return max(*result.LatencyMs, 1), true
	}
	return max(result.ElapsedMs, 1), true
}

func (a *agent) begin(action, id string) string {
	c := a.cfg
	var queue []node
	for _, n := range c.all() {
		if n.Config != "" && (action == "probe-all" || n.ID == id || id == "") {
			queue = append(queue, n)
		}
	}
	if len(queue) == 0 {
		return "Сначала добавьте или получите профиль"
	}
	if action == "discover" && id == "" {
		return "Выберите сервер вручную"
	}
	ctx, cancel := context.WithCancel(context.Background())
	a.cancel = cancel
	a.trial = "Проверяем соединение…"
	go func() {
		count := 0
		defer func() {
			a.mu.Lock()
			defer a.mu.Unlock()
			if action == "connect" {
				if ctx.Err() != nil {
					a.wanted = false
					a.message = ""
				} else if count == 0 {
					a.message = "Нет ответа. Повторяем подключение"
					a.nextTry = time.Now().Add(5 * time.Second)
					if c.Selected == "" {
						a.cursor++
					}
				}
			}
			if ctx.Err() != nil {
				a.trial = "Проверка отменена"
			} else if len(queue) > 1 {
				a.trial = fmt.Sprintf("Доступно %d из %d", count, len(queue))
			}
			a.event(a.trial)
			cancel()
			a.cancel = nil
		}()
		for i, n := range queue {
			ids := c.candidates(n, action == "discover")
			if action == "probe" && c.Mask.Enabled {
				ids = []string{c.Mask.UDP}
				if n.tcp() {
					ids = []string{c.Mask.TCP}
				}
			}
			for j, profile := range ids {
				if ctx.Err() != nil {
					return
				}
				a.mu.Lock()
				a.trial = fmt.Sprintf("Сервер %d/%d · профиль %d/%d", i+1, len(queue), j+1, len(ids))
				a.mu.Unlock()
				raw, err := wrapped(n, profile)
				var ok bool
				ms := int64(-1)
				if err == nil {
					ms, ok = measure(ctx, raw, c.Mask.Stable)
				}
				if ctx.Err() != nil {
					return
				}
				a.mu.Lock()
				if a.probes == nil {
					a.probes = map[string]int64{}
				}
				a.probes[n.ID] = ms
				if ok {
					count++
					a.tested = key(a.link.route, raw)
					a.validUntil = time.Now().Add(time.Minute)
					a.trial = fmt.Sprintf("Соединение работает · %d мс", ms)
					if c.Mask.Enabled || action == "discover" {
						next := a.cfg
						next.Picks = copyPicks(next.Picks)
						next.Picks[n.ID] = profile
						if action == "discover" {
							next.Mask.Auto = true
							next.Mask.Enabled = true
						}
						if a.commit(next) != nil {
							a.trial = "Не удалось сохранить профиль"
						}
					}
				} else {
					a.trial = "Сервер не ответил"
				}
				a.mu.Unlock()
				if ok {
					break
				}
			}
		}
	}()
	return ""
}

func copyPicks(m map[string]string) map[string]string {
	dst := map[string]string{}
	for k, v := range m {
		dst[k] = v
	}
	return dst
}
