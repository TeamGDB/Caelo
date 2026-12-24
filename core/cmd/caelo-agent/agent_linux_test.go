package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
)

type fake struct {
	status systunnel.Status
	calls  []string
}

func (f *fake) Status() systunnel.Status { return f.status }

func (f *fake) StartWithPolicy(c string, p *split.Policy) (*systunnel.Status, error) {
	f.calls = append(f.calls, c)
	f.status = systunnel.Status{Up: true, Split: p != nil, Protocol: "AmneziaWG", HandshakeUnix: time.Now().Unix()}
	return &f.status, nil
}

func (f *fake) Stop() error { f.status = systunnel.Status{}; return nil }

func setup(t *testing.T) (*agent, *fake) {
	t.Helper()
	f := &fake{}
	a, err := openAgent(t.TempDir()+"/data", "Steam Deck", f)
	if err != nil {
		t.Fatal(err)
	}
	return a, f
}

func TestSubscription(t *testing.T) {
	a, _ := setup(t)
	secret, pub := awgtest.KeyPair(t)
	makeNode := func(id string) string {
		return fmt.Sprintf(`{"id":%q,"endpoint":{"tag":"Test","type":"amneziawg","address":["10.1.1.3/32"],"private_key":%q,"peers":[{"address":"192.0.2.3","port":4400,"public_key":%q}]}}`, id, secret, pub)
	}
	granted := false
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Caelo-Device") != a.cfg.Device || !strings.Contains(r.Header.Get("X-Caelo-Capabilities"), "vless-reality-vision") {
			t.Error("headers")
		}
		switch r.URL.Path {
		case "/sub/test":
			if granted {
				fmt.Fprintf(w, `{"version":2,"nodes":[%s,%s]}`, makeNode("primary"), makeNode("second"))
				return
			}
			fmt.Fprintf(w, `{"version":2,"nodes":[%s,{"maintenance":true},{"uri":"invalid"}]}`, makeNode("primary"))
		case "/sub/test/state":
			fmt.Fprintf(w, `{"version":"rev","servers":[{"id":"other","name":"Beta","ready":%t}]}`, granted)
		case "/sub/test/servers/other":
			if r.Method != "POST" {
				t.Error("method")
			}
			granted = true
			fmt.Fprint(w, `{"id":"second","version":"2","server":"Beta"}`)
		case "/redirect":
			http.Redirect(w, r, "/sub/test", 302)
		default:
			fmt.Fprint(w, `{}`)
		}
	}))
	defer srv.Close()
	a.src.client = srv.Client()
	ctx := context.Background()
	v := a.request(ctx, command{Action: "subscribe", Value: srv.URL + "/sub/test"})
	if v.Error != "" || len(v.Choices) != 2 || a.cfg.Revision != "rev" {
		t.Fatal(v)
	}
	v = a.request(ctx, command{Action: "select", Value: v.Choices[1].ID})
	if v.Error != "" || a.cfg.Selected != key("node", "second") {
		t.Fatal(v)
	}
	b, _ := json.Marshal(v)
	for _, s := range []string{a.cfg.URL, secret, pub, a.cfg.Device} {
		if strings.Contains(string(b), s) {
			t.Fatal("secret in response")
		}
	}
	info, err := os.Stat(a.file)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatal("permissions")
	}
	for _, s := range []string{"http://example.org", "https://user@example.org", srv.URL + "/redirect", srv.URL + "/empty"} {
		if a.do(ctx, command{Action: "subscribe", Value: s}) == "" || len(a.cfg.Nodes) != 2 {
			t.Fatal("cache")
		}
	}
	if err := a.do(ctx, command{"add", srv.URL + "/sub/test?second=1", ""}); err != "" || len(a.cfg.all()) != 4 {
		t.Fatal("добавление источника", err)
	}
	second := a.cfg.all()[2]
	if e := a.do(ctx, command{"select", second.ID, ""}); e != "" {
		t.Fatal(e)
	}
	if e := a.do(ctx, command{"remove-source", "0", ""}); e != "" || a.cfg.Selected != key("node", "primary") {
		t.Fatal("потерян выбранный сервер", e)
	}
	id := a.cfg.Device
	if a.do(ctx, command{Action: "forget"}) != "" || a.cfg.Device != id || a.cfg.URL != "" {
		t.Fatal("forget")
	}
}

func TestPolicy(t *testing.T) {
	a, _ := setup(t)
	for _, s := range []string{"0.0.0.0/0", "::1", "10.1.2.3/24", "10.0.0.1;ls", ",", "0.0.0.0/1,128.0.0.0/1"} {
		if _, err := policy(s); err == nil {
			t.Fatal(s)
		}
	}
	if a.do(t.Context(), command{"routes", "10.0.0.1", "10.0.0.2:80"}) == "" {
		t.Fatal("outside")
	}
	if err := a.do(t.Context(), command{"routes", "10.0.0.1, 10.1.0.0/16", "10.0.0.1:80"}); err != "" {
		t.Fatal(err)
	}
}

func TestReconnect(t *testing.T) {
	for _, pin := range []string{"", "first"} {
		a, f := setup(t)
		a.cfg.Nodes = []node{{choice: choice{ID: "first"}, Config: "one"}, {choice: choice{ID: "second"}, Config: "two"}}
		a.cfg.Selected = pin
		a.cfg.Routes = "10.0.0.1"
		a.cfg.Check = "10.0.0.1:80"
		a.test = func(string) bool { return false }
		a.do(t.Context(), command{Action: "on"})
		now := time.Now()
		for i := range 2 {
			a.step(now.Add(time.Duration(i) * time.Minute))
		}
		if len(f.calls) != 1 || !f.status.Split {
			t.Fatal("unstable")
		}
		a.step(now.Add(2 * time.Minute))
		if len(f.calls) != 2 || (f.calls[1] == "one") != (pin != "") {
			t.Fatal(f.calls)
		}
		a.do(t.Context(), command{Action: "off"})
		a.step(now.Add(3 * time.Minute))
		if f.status.Up {
			t.Fatal("unexpected restart")
		}
	}
}

func TestWeb(t *testing.T) {
	a, _ := setup(t)
	for _, auth := range []string{"", "Bearer code"} {
		r := httptest.NewRequest("POST", "http://127.0.0.1:8792/api", strings.NewReader(`{"action":"status"}`))
		r.Header.Set("Authorization", auth)
		r.Header.Set("Origin", "http://127.0.0.1:8792")
		r.RemoteAddr = "169.254.217.1:12000"
		w := httptest.NewRecorder()
		a.web("code")(w, r)
		if (auth == "") != (w.Code == 403) {
			t.Fatal(w.Code)
		}
		r.RemoteAddr = "192.0.2.10:12000"
		w = httptest.NewRecorder()
		a.web("code")(w, r)
		if w.Code != 403 {
			t.Fatal(w.Code)
		}
	}
}
