// Панель домашней сети принимает только локальные запросы HTTPS.
// Сеанс браузера и секрет внутреннего API не пересекают границу прокси.
package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/routerui"
	"golang.org/x/sys/unix"
)

const upstream = "127.0.0.1:8792"
const target = "http://169.254.217.2:8792"

type bridge struct {
	devices      policyManager
	starting     sync.Mutex
	checkService bool
	host         string
	subnet       netip.Prefix
	auth         *auth
	transport    http.RoundTripper
	token        func() (string, error)
}

func (b *bridge) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("X-Frame-Options", "DENY")
	ip, _, _ := net.SplitHostPort(r.RemoteAddr)
	a, err := netip.ParseAddr(ip)
	if err != nil || !b.subnet.Contains(a) || r.Host != b.host || r.TLS == nil || r.URL.RawQuery != "" {
		w.WriteHeader(403)
		return
	}
	if r.Method == "GET" && r.URL.Path == "/" {
		routerui.Serve(w)
		return
	}
	ct, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if r.Method != "POST" || r.Header.Get("Origin") != "https://"+b.host || ct != "application/json" {
		w.WriteHeader(403)
		return
	}
	switch r.URL.Path {
	case "/auth/password", "/auth/sso":
		var in struct {
			Password            string
			Remember, Automatic bool
		}
		raw, e := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
		defer clear(raw)
		if e != nil || json.Unmarshal(raw, &in) != nil {
			w.WriteHeader(400)
			return
		}
		kind, value := "password", in.Password
		if r.URL.Path == "/auth/sso" {
			if in.Automatic && cookie(r, signedOut) != "" {
				w.WriteHeader(401)
				return
			}
			kind, value = "gl", cookie(r, "Admin-Token")
		}
		session, age, e := b.auth.login(r.Context(), ip, kind, value, in.Remember, cookie(r, sessionName))
		switch e {
		case nil:
			setCookie(w, sessionName, session, age)
			setCookie(w, signedOut, "", -1)
			w.WriteHeader(204)
		case errDenied:
			w.WriteHeader(401)
		case errLimited:
			w.Header().Set("Retry-After", "300")
			w.WriteHeader(429)
		default:
			w.WriteHeader(503)
		}
	case "/auth/logout", "/auth/logout-all":
		all := r.URL.Path == "/auth/logout-all"
		if all && !b.auth.valid(r) {
			w.WriteHeader(401)
			return
		}
		if b.auth.logout(cookie(r, sessionName), all) != nil {
			w.WriteHeader(503)
			return
		}
		setCookie(w, sessionName, "", -1)
		setCookie(w, signedOut, "1", 0)
		w.WriteHeader(204)
	case "/auth/session":
		if !b.auth.valid(r) {
			w.WriteHeader(401)
			return
		}
		w.WriteHeader(204)
	case "/auth/start":
		if !b.auth.valid(r) {
			w.WriteHeader(401)
			return
		}
		if !b.starting.TryLock() {
			w.WriteHeader(409)
			return
		}
		defer b.starting.Unlock()
		// После перезагрузки роутера шлюз может быть выключен. Запускать его
		// можно только по отдельной команде, без перезапуска уже работающей сети.
		if _, err := os.Stat("/var/run/netns/caelo-router"); !os.IsNotExist(err) {
			w.WriteHeader(409)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		if exec.CommandContext(ctx, "/etc/init.d/caelo-router", "start").Run() != nil {
			w.WriteHeader(503)
			return
		}
		w.WriteHeader(204)
	case "/devices":
		if !b.auth.valid(r) {
			w.WriteHeader(401)
			return
		}
		b.devices.serve(w, r, ip)
	case "/api":
		if !b.auth.valid(r) {
			w.WriteHeader(401)
			return
		}
		if _, e := os.Stat("/var/run/netns/caelo-router"); os.IsNotExist(e) && b.checkService {
			w.WriteHeader(503)
			return
		}
		token, e := b.token()
		if e != nil || len(token) < 32 {
			w.WriteHeader(503)
			return
		}
		req, _ := http.NewRequestWithContext(r.Context(), "POST", target+"/api", http.MaxBytesReader(w, r.Body, 7<<20))
		req.Host = upstream
		req.Header.Set("Origin", "http://"+upstream)
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("Content-Type", "application/json")
		res, e := b.transport.RoundTrip(req)
		if e != nil {
			w.WriteHeader(503)
			return
		}
		defer res.Body.Close()
		if res.StatusCode != 200 {
			w.WriteHeader(502)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		io.Copy(w, io.LimitReader(res.Body, 4<<20))
	default:
		w.WriteHeader(404)
	}
}

func serve() error {
	addr := flag.String("lan", "", "Адрес и префикс домашней сети")
	iface := flag.String("iface", "br-lan", "Интерфейс LAN")
	cert := flag.String("cert", "", "Сертификат HTTPS роутера")
	key := flag.String("key", "", "Ключ HTTPS роутера")
	flag.Parse()
	p, e := netip.ParsePrefix(*addr)
	if e != nil || !p.Addr().Is4() || !p.Addr().IsPrivate() || p.Bits() < 8 || *iface == "" {
		return fmt.Errorf("LAN")
	}
	auth, e := loadAuth("/etc/caelo-router/lan-sessions.json")
	if e != nil {
		return e
	}
	b := &bridge{checkService: true, devices: policyManager{path: "/etc/config/route_policy", run: runPolicy},
		host: net.JoinHostPort(p.Addr().String(), "8792"), subnet: p.Masked(), auth: auth,
		token: func() (string, error) {
			raw, err := os.ReadFile("/etc/caelo-router/panel.token")
			return strings.TrimSpace(string(raw)), err
		},
		transport: &http.Transport{ResponseHeaderTimeout: 100 * time.Second, IdleConnTimeout: 15 * time.Second, MaxIdleConnsPerHost: 2},
	}
	pair, e := tls.LoadX509KeyPair(*cert, *key)
	if e != nil {
		return e
	}
	lc := net.ListenConfig{Control: func(_, _ string, c syscall.RawConn) error {
		var inner error
		if e := c.Control(func(fd uintptr) { inner = unix.BindToDevice(int(fd), *iface) }); e != nil {
			return e
		}
		return inner
	}}
	l, e := lc.Listen(context.Background(), "tcp4", b.host)
	if e != nil {
		return e
	}
	defer l.Close()
	s := http.Server{Handler: b, ReadTimeout: 15 * time.Second, WriteTimeout: 120 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192, TLSConfig: &tls.Config{Certificates: []tls.Certificate{pair}, MinVersion: tls.VersionTLS12}}
	return s.ServeTLS(l, "", "")
}
func main() {
	if err := serve(); err != nil && err != http.ErrServerClosed {
		fmt.Fprintln(os.Stderr, "Панель LAN недоступна")
		os.Exit(1)
	}
}
