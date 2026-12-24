package main

import (
	"context"
	"net"
	"net/http"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/systunnel"
	"golang.org/x/sys/unix"
)

// Таймеры Go приостанавливаются в S3. Разница двух системных часов
// показывает время сна независимо от перевода часов или NTP.
func suspended() time.Duration {
	var boot, mono unix.Timespec
	if unix.ClockGettime(unix.CLOCK_BOOTTIME, &boot) != nil || unix.ClockGettime(unix.CLOCK_MONOTONIC, &mono) != nil {
		return 0
	}
	return time.Duration(boot.Nano() - mono.Nano())
}

func uplink() string {
	data, _ := os.ReadFile("/proc/net/route")
	for _, line := range strings.Split(string(data), "\n") {
		f := strings.Fields(line)
		if len(f) >= 8 && f[1] == "00000000" && f[7] == "00000000" && f[0] != "caelo0" {
			return f[0] + "/" + f[2]
		}
	}
	return ""
}

type meter struct {
	at   time.Time
	Rx   uint64 `json:"rx"`
	Tx   uint64 `json:"tx"`
	Down int64  `json:"down"`
	Up   int64  `json:"up"`
}

func counters() (uint64, uint64) {
	// В OpenWrt /sys может показывать интерфейсы внешнего пространства.
	data, _ := os.ReadFile("/proc/net/dev")
	for _, line := range strings.Split(string(data), "\n") {
		f := strings.Fields(line)
		if len(f) > 9 && f[0] == "caelo0:" {
			rx, _ := strconv.ParseUint(f[1], 10, 64)
			tx, _ := strconv.ParseUint(f[9], 10, 64)
			return rx, tx
		}
	}
	return 0, 0
}

func (m *meter) sample(now time.Time, rx, tx uint64) {
	elapsed := now.Sub(m.at).Seconds()
	if elapsed < 0.7 {
		return
	}
	m.Down, m.Up = 0, 0
	if elapsed < 12 && rx >= m.Rx && tx >= m.Tx {
		m.Down = int64(float64(rx-m.Rx) / elapsed)
		m.Up = int64(float64(tx-m.Tx) / elapsed)
	}
	m.at, m.Rx, m.Tx = now, rx, tx
}

// Исходящий HTTPS обязан пройти по caelo0. Два независимых адреса позволяют
// отличить блокировку одного сайта от исчезновения трафика.
func online() bool {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	done := make(chan bool, 2)
	for _, target := range []string{"https://1.1.1.1/cdn-cgi/trace", "https://www.gstatic.com/generate_204"} {
		go func() {
			d := net.Dialer{Control: bindTunnel}
			tr := &http.Transport{DialContext: func(ctx context.Context, _, addr string) (net.Conn, error) { return d.DialContext(ctx, "tcp4", addr) }, DisableKeepAlives: true}
			req, _ := http.NewRequestWithContext(ctx, "GET", target, nil)
			resp, err := tr.RoundTrip(req)
			if err != nil {
				done <- false
				return
			}
			resp.Body.Close()
			done <- resp.StatusCode >= 200 && resp.StatusCode < 300
		}()
	}
	for range 2 {
		select {
		case ok := <-done:
			if ok {
				return true
			}
		case <-ctx.Done():
			return false
		}
	}
	return false
}

type linkState struct {
	sleep      time.Duration
	route      string
	first      bool
	recovering bool
	previousRx uint64
	verified   int64
}

func (a *agent) changed(now time.Time, sleep time.Duration, route string) {
	l := &a.link
	wake := l.first && sleep-l.sleep > time.Second
	switched := l.first && route != l.route
	l.first, l.sleep, l.route = true, sleep, route
	if !a.wanted || (!wake && !switched) {
		return
	}
	l.verified = 0
	l.recovering = true
	a.missed = 0
	a.nextTry = time.Time{}
	a.nextHealth = now.Add(3 * time.Second)
	a.message = "Проверяем сеть после сна или смены подключения"
	a.event("Проверка после смены сети или сна")
}

func (a *agent) healthy(now time.Time, s systunnel.Status) bool {
	if a.cfg.Check != "" {
		return a.test(a.cfg.Check)
	}
	if s.Split && a.cfg.Mode != "direct" {
		// У частной сети может вообще не быть выхода в интернет.
		if a.link.recovering && s.HandshakeUnix < now.Unix()-10 {
			return false
		}
		return s.HandshakeUnix > 0 && now.Unix()-s.HandshakeUnix < 210
	}
	rx, _ := counters()
	previous := a.link.previousRx
	a.link.previousRx = rx
	if !a.link.recovering && a.link.verified > 0 && rx > previous && now.Unix()-a.link.verified < 120 {
		return true
	}
	return a.internet()
}

// Если маршрут к самому серверу потерян, трафик зацикливается на caelo0.
// После возвращения обычного шлюза можно сразу восстановить туннель.
func lostPin(endpoint string) bool {
	host, _, err := net.SplitHostPort(endpoint)
	if err != nil || net.ParseIP(host).To4() == nil {
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	routes, err := exec.CommandContext(ctx, "ip", "-4", "route", "show", "exact", host+"/32").Output()
	return err == nil && strings.TrimSpace(string(routes)) == ""
}
