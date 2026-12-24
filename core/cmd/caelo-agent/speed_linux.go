package main

import (
	"context"
	"fmt"
	"net"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/probe"
)

type speedResult struct {
	mbps   float64
	at     int64
	config string
}

func measureSpeed(ctx context.Context, raw string, active bool) (float64, error) {
	if !active {
		return probe.Download(ctx, raw)
	}
	d := net.Dialer{Control: bindTunnel}
	return probe.DownloadVia(ctx, func(ctx context.Context, _, addr string) (net.Conn, error) { return d.DialContext(ctx, "tcp4", addr) })
}

func (a *agent) beginSpeed(id string) string {
	n := find(a.cfg.all(), id)
	if n.Config == "" {
		return "Выберите сервер с готовой конфигурацией"
	}
	active := a.wanted
	if active {
		if a.current.ID != id || a.link.verified == 0 || a.missed > 0 || a.link.recovering || !a.ctrl.Status().Up {
			return "При подключённом VPN можно проверить только активный сервер"
		}
		if a.cfg.mode() != "off" {
			return "Для теста активного туннеля нужен режим «Весь трафик»"
		}
		n = a.current
	}
	raw, err := wrapped(n, a.cfg.candidates(n, false)[0])
	if !active && err != nil {
		return "Проверьте выбранный профиль"
	}
	ctx, cancel := context.WithCancel(context.Background())
	a.cancel = cancel
	a.measuring = true
	a.trial = "Измеряем скорость загрузки…"
	delete(a.speeds, n.ID)
	go func() {
		speed, err := a.speedTest(ctx, raw, active)
		a.mu.Lock()
		defer a.mu.Unlock()
		defer cancel()
		a.cancel = nil
		a.measuring = false
		switch {
		case ctx.Err() != nil:
			a.trial = "Проверка отменена"
		case err != nil || speed <= 0:
			a.trial = "Тестовый файл недоступен. Скорость не измерена"
		default:
			if a.speeds == nil {
				a.speeds = map[string]speedResult{}
			}
			a.speeds[n.ID] = speedResult{speed, time.Now().Unix(), key("speed", n.Config)}
			a.trial = fmt.Sprintf("Загрузка · %.1f Мбит/с", speed)
		}
		a.event(a.trial)
	}()
	return ""
}
