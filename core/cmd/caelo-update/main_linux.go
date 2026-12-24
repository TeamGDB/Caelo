package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/user"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/release"
	"github.com/TeamGDB/Caelo/core/internal/updateclient"
	"github.com/TeamGDB/Caelo/core/internal/version"
	"golang.org/x/sys/unix"
)

var errBusy = errors.New("устройство занято")

func run(args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	b, err := exec.CommandContext(ctx, args[0], args[1:]...).Output()
	return strings.TrimSpace(string(b)), err
}

func idleDeck(focus string) bool {
	_, ids, ok := strings.Cut(focus, " = ")
	return ok && strings.TrimSpace(ids) == "769"
}

func (id identity) idle() bool {
	if id.Platform == deck {
		if _, err := os.Stat("/sys/class/net/caelo0"); !os.IsNotExist(err) {
			return false
		}
		out, err := run("runuser", "-u", "deck", "--", "env", "DISPLAY=:0", "xprop", "-root", "GAMESCOPE_FOCUSABLE_APPS")
		return err == nil && idleDeck(out)
	}
	links, err := run("ip", "-n", "caelo-router", "-o", "link", "show")
	return err == nil && strings.Contains(links, "caelo-in:") && !strings.Contains(links, "caelo0:")
}

func (id identity) restart() error {
	if id.Platform == router {
		if _, err := run("/etc/init.d/caelo-router", "restart"); err != nil {
			return err
		}
		if _, err := run("/etc/init.d/caelo-lan", "running"); err == nil {
			_, err = run("/etc/init.d/caelo-lan", "restart")
			return err
		}
		return nil
	}
	if _, err := run("systemctl", "stop", "caelo-deck.service"); err != nil {
		return err
	}
	_, err := run("systemctl", "restart", "plugin_loader")
	return err
}

func (id identity) responding() bool {
	if id.Platform == router {
		req, _ := http.NewRequest("GET", "http://169.254.217.2:8792/", nil)
		req.Host = "127.0.0.1:8792"
		client := http.Client{Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		r, err := client.Do(req)
		if err != nil {
			return false
		}
		r.Body.Close()
		return r.StatusCode == 200
	}
	c, err := net.DialTimeout("unix", "/run/caelo-deck/service.sock", time.Second)
	if err != nil {
		return false
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err = fmt.Fprintln(c, `{"command":"version"}`); err != nil {
		return false
	}
	var v struct {
		OK   bool
		Core string
	}
	return json.NewDecoder(c).Decode(&v) == nil && v.OK && v.Core == id.Version
}

type service struct {
	sync.Mutex
	current      identity
	inst         installation
	status       updateclient.Status
	acknowledged string
	next         time.Time
	done         chan struct{}
}

func (s *service) healthy(id identity) bool {
	for j := 0; j < 45; j++ {
		time.Sleep(time.Second)
		s.Lock()
		ok := s.acknowledged == strconv.Itoa(id.Build)
		s.Unlock()
		if ok && id.responding() {
			return true
		}
	}
	return false
}

func (s *service) handle(action string) updateclient.Status {
	s.Lock()
	defer s.Unlock()
	if value, ok := strings.CutPrefix(action, "ready-"); ok {
		s.acknowledged = value
		return s.status
	}
	if s.status.Busy {
		return s.status
	}
	switch action {
	case "enable", "disable":
		enabled := action == "enable"
		if err := write(s.inst.private, "automatic", []byte(strconv.FormatBool(enabled)), 0600); err != nil {
			s.status.Note = "Не удалось сохранить настройку"
			break
		}
		s.status.Enabled = enabled
		s.status.Note = ""
		if enabled {
			s.next = time.Time{}
		}
	case "install", "check", "timer":
		if action == "timer" && (!s.status.Enabled || time.Now().Before(s.next)) {
			break
		}
		s.status.Busy = true
		s.status.Note = "Проверяем обновления…"
		go s.check(action)
	}
	return s.status
}

func (s *service) check(action string) {
	available, note := "", "Не удалось проверить обновления"
	delay := 6 * time.Hour
	defer func() {
		s.Lock()
		s.status.Note = note
		s.status.Busy = false
		s.status.Available = available
		s.next = time.Now().Add(delay)
		s.Unlock()
	}()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	data, err := fetch(ctx, feed, 256<<10)
	if err != nil {
		return
	}
	o, err := latest(data, s.current)
	if err != nil {
		note = "Не удалось проверить данные выпуска"
		return
	}
	if o.Build == 0 {
		note = "Новых сборок нет"
		return
	}
	available = o.Version + " (" + strconv.Itoa(o.Build) + ")"
	note = "Доступна версия " + available
	var failed identity
	if prev, err := s.inst.private.ReadFile("rejected.json"); err == nil && json.Unmarshal(prev, &failed) == nil && failed == o.identity {
		note = "После сбоя восстановлена предыдущая версия"
		if action != "install" {
			return
		}
	}
	if action == "check" {
		delay = 5 * time.Minute
		return
	}
	note = "Установка отложена до выключения VPN и выхода из игры"
	if !s.current.idle() {
		delay = 5 * time.Minute
		return
	}
	s.Lock()
	s.status.Note = "Загружаем обновление…"
	s.Unlock()
	b, err := fetch(ctx, o.URL, o.Size)
	if err != nil {
		note = "Загрузка не удалась"
		return
	}
	keys, err := release.ParseTrusted(publicKeys)
	if err != nil {
		return
	}
	files, err := o.unpack(b, keys)
	if err != nil {
		note = "Пакет не прошёл проверку подписи или версии"
		return
	}
	s.Lock()
	s.acknowledged = ""
	s.status.Note = "Устанавливаем обновление…"
	s.Unlock()
	err = s.inst.apply(o.identity, files, s.current.idle)
	if errors.Is(err, errBusy) {
		delay = 5 * time.Minute
		return
	}
	if err != nil {
		note = "Установка не удалась. Проверьте состояние службы"
		return
	}
	// Службу перезапустит systemd или procd уже из обновлённого файла.
	close(s.done)
}

func (s *service) serve(c net.Conn) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(2 * time.Second))
	var action string
	if json.NewDecoder(io.LimitReader(c, 128)).Decode(&action) == nil {
		json.NewEncoder(c).Encode(s.handle(action))
	}
}

func start() error {
	if len(os.Args) != 2 || (os.Args[1] != deck && os.Args[1] != router) {
		return invalid
	}
	build, err := strconv.Atoi(updateclient.Build)
	if err != nil || build < 1 {
		return invalid
	}
	id := identity{os.Args[1], version.Version, build}
	var plugin *os.Root
	uid := 0
	path := "/usr/lib/caelo-router"
	if id.Platform == deck {
		path = "/var/lib/caelo-deck"
		account, err := user.Lookup("deck")
		if err != nil {
			return err
		}
		uid, err = strconv.Atoi(account.Uid)
		if err != nil {
			return err
		}
		home, err := os.OpenRoot("/home/deck")
		if err != nil {
			return err
		}
		defer home.Close()
		plugin, err = home.OpenRoot("homebrew/plugins/Caelo")
		if err != nil {
			return err
		}
		defer plugin.Close()
	}
	root, err := os.OpenRoot(path)
	if err != nil {
		return err
	}
	defer root.Close()
	lock, err := root.Open(".")
	if err != nil {
		return err
	}
	defer lock.Close()
	if err = unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB); err != nil {
		return err
	}
	s := &service{current: id, done: make(chan struct{}), next: time.Now().Add(time.Minute)}
	s.inst = installation{root, layout(id, root, plugin), id.restart, s.healthy}
	if _, err = root.Stat("pending.json"); err == nil {
		if err = s.inst.recover(); err != nil {
			return err
		}
		return nil
	}
	pref, err := root.ReadFile("automatic")
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	s.status = updateclient.Status{Online: true, Enabled: os.IsNotExist(err) || string(pref) == "true", Version: fmt.Sprintf("%s (%d)", id.Version, id.Build)}
	if _, err = root.Stat("rejected.json"); err == nil {
		s.status.Note = "После сбоя восстановлена предыдущая версия"
	}
	os.Remove(updateclient.Socket)
	l, err := net.Listen("unix", updateclient.Socket)
	if err != nil {
		return err
	}
	defer l.Close()
	if err = os.Chmod(updateclient.Socket, 0600); err != nil {
		return err
	}
	if err = os.Chown(updateclient.Socket, uid, -1); err != nil {
		return err
	}
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go s.serve(c)
		}
	}()
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-s.done:
			return nil
		case <-ticker.C:
			s.handle("timer")
		}
	}
}

func main() {
	if start() != nil {
		fmt.Fprintln(os.Stderr, "Не удалось запустить обновления Caelo")
		os.Exit(1)
	}
}
