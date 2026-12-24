package main

import (
	"bufio"
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/routerui"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
	"github.com/TeamGDB/Caelo/core/internal/updateclient"
	"golang.org/x/sys/unix"
)

func bindTunnel(_, _ string, c syscall.RawConn) error {
	var e error
	if err := c.Control(func(fd uintptr) { e = unix.BindToDevice(int(fd), "caelo0") }); err != nil {
		return err
	}
	return e
}

func (a *agent) web(token string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		if host != "169.254.217.1" || r.Host != "127.0.0.1:8792" {
			w.WriteHeader(403)
			return
		}
		if r.Method == "GET" && r.URL.Path == "/" {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			routerui.Serve(w)
			return
		}
		if r.Method != "POST" || r.URL.Path != "/api" || r.Header.Get("Origin") != "http://127.0.0.1:8792" || subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+token)) != 1 {
			w.WriteHeader(403)
			return
		}
		var cmd command
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 7<<20)).Decode(&cmd) != nil {
			w.WriteHeader(400)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(a.request(r.Context(), cmd))
	}
}

func run() error {
	router := flag.Bool("router", false, "Панель шлюза в отдельной сети")
	dir := flag.String("data", "", "Закрытый каталог состояния")
	flag.Parse()
	if *dir == "" {
		return fmt.Errorf("data")
	}
	name := "Steam Deck"
	var ctrl tunnel = deckService{socket: "/run/caelo-deck/service.sock"}
	var token string
	if *router {
		if _, err := net.InterfaceByName("caelo-in"); err != nil {
			return err
		}
		b, err := os.ReadFile(*dir + "/panel.token")
		if err != nil {
			return err
		}
		token = strings.TrimSpace(string(b))
		if len(token) < 32 {
			return fmt.Errorf("token")
		}
		g := &gateway{Controller: systunnel.NewGateway()}
		net.DefaultResolver = g.resolver()
		ctrl = g
		name = "OpenWrt"
	}
	if err := os.MkdirAll(*dir, 0700); err != nil {
		return err
	}
	lock, err := os.Open(*dir)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err = unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB); err != nil {
		return err
	}
	if *router {
		if err := bypass(nil); err != nil {
			return err
		}
		if err := recoverNative(); err != nil {
			return err
		}
	}
	a, err := openAgent(*dir, name, ctrl)
	if err != nil {
		return err
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer cancel()
	defer func() {
		cancel()
		a.mu.Lock()
		defer a.mu.Unlock()
		if a.wanted || *router {
			ctrl.Stop()
		}
		a.wanted = false
	}()
	go func() {
		ticker := time.NewTicker(2 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				a.tick(ctx)
			}
		}
	}()
	done := make(chan error, 1)
	if *router {
		s := &http.Server{Addr: "169.254.217.2:8792", Handler: a.web(token), ReadTimeout: 10 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
		defer s.Close()
		go func() {
			listener, err := listenPanel(ctx, func() (net.Listener, error) { return net.Listen("tcp4", s.Addr) })
			if err != nil {
				done <- err
				return
			}
			defer listener.Close()
			go updateclient.Query("ready-" + updateclient.Build)
			done <- s.Serve(listener)
		}()
	} else {
		go func() {
			scan := bufio.NewScanner(os.Stdin)
			scan.Buffer(make([]byte, 65536), 7<<20)
			out := json.NewEncoder(os.Stdout)
			for scan.Scan() {
				var r command
				if json.Unmarshal(scan.Bytes(), &r) != nil {
					r = command{}
				}
				if err := out.Encode(a.request(ctx, r)); err != nil {
					done <- err
					return
				}
			}
			done <- scan.Err()
		}()
	}
	select {
	case <-ctx.Done():
		return nil
	case err := <-done:
		return err
	}
}

func main() {
	if err := run(); err != nil {
		var errno syscall.Errno
		if errors.As(err, &errno) {
			fmt.Fprintf(os.Stderr, "Ошибка запуска Caelo: %T, errno=%d\n", err, errno)
		} else {
			fmt.Fprintf(os.Stderr, "Ошибка запуска Caelo: %T\n", err)
		}
		os.Exit(1)
	}
}
