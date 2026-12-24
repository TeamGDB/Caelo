package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type roundTrip func(*http.Request) (*http.Response, error)

func (fn roundTrip) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

const site = "https://192.168.10.1:8792"
const pw = `{"password":" sample password ","remember":true}`
const adminSID = "example-session-id-for-tests"

func newTest(t *testing.T) *bridge {
	t.Helper()
	a, e := loadAuth(filepath.Join(t.TempDir(), "sessions"))
	if e != nil {
		t.Fatal(e)
	}
	a.revision = func() string { return "before" }
	a.verify = func(_ context.Context, kind, v string) error {
		if (kind == "gl" && v == adminSID) || (kind == "password" && v == " sample password ") {
			return nil
		}
		return errDenied
	}
	b := &bridge{host: "192.168.10.1:8792", subnet: netip.MustParsePrefix("192.168.10.0/24"), auth: a}
	b.token = func() (string, error) { return strings.Repeat("a", 36), nil }
	b.transport = roundTrip(func(r *http.Request) (*http.Response, error) {
		if r.Host != upstream || r.URL.String() != target+"/api" || r.Header.Get("Authorization") != "Bearer "+strings.Repeat("a", 36) || r.Header.Get("Origin") != "http://"+upstream || len(r.Cookies()) != 0 {
			t.Fatal("неверный запрос шлюзу")
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"up":true}`))}, nil
	})
	return b
}
func post(path, data string, cookies ...*http.Cookie) *http.Request {
	r := httptest.NewRequest("POST", site+path, strings.NewReader(data))
	r.RemoteAddr = "192.168.10.2:50000"
	r.Header.Set("Origin", site)
	r.Header.Set("Content-Type", "application/json")
	for _, c := range cookies {
		r.AddCookie(c)
	}
	return r
}
func check(t *testing.T, b *bridge, r *http.Request, status int) *http.Response {
	t.Helper()
	w := httptest.NewRecorder()
	b.ServeHTTP(w, r)
	if w.Code != status {
		t.Fatalf("%s: %d вместо %d", r.URL.Path, w.Code, status)
	}
	return w.Result()
}
func TestGuard(t *testing.T) {
	b := newTest(t)
	for _, bad := range []string{"origin", "host", "address", "tls", "type", "query"} {
		r := post("/auth/password", pw)
		switch bad {
		case "origin":
			r.Header.Set("Origin", "https://example.org")
		case "host":
			r.Host = "example.org"
		case "address":
			r.RemoteAddr = "192.0.2.1:50000"
		case "tls":
			r.TLS = nil
		case "type":
			r.Header.Set("Content-Type", "text/plain")
		case "query":
			r.URL.RawQuery = "q=x"
		}
		check(t, b, r, 403)
	}
	r := post("/api", "{}")
	r.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 36))
	check(t, b, r, 401)
	check(t, b, post("/auth/password", `{"password":""}`), 401)
	check(t, b, post("/auth/password", `{"password":"a\u0000b"}`), 401)
	check(t, b, post("/auth/password", strings.Repeat("x", 5000)), 400)
	if len(b.auth.sessions) != 0 {
		t.Fatal("доступ без проверки")
	}
}
func TestRemember(t *testing.T) {
	b := newTest(t)
	now := time.Now()
	b.auth.now = func() time.Time { return now }
	c := check(t, b, post("/auth/password", pw), 204).Cookies()[0]
	if c.Name != sessionName || !c.Secure || !c.HttpOnly || c.Path != "/" || c.Domain != "" || c.SameSite != http.SameSiteStrictMode || c.MaxAge != 2592000 {
		t.Fatal("параметры cookie")
	}
	for _, p := range []string{"/auth/session", "/api"} {
		status := 204
		if p == "/api" {
			status = 200
		}
		check(t, b, post(p, "{}", c, &http.Cookie{Name: "Admin-Token", Value: adminSID}), status)
	}
	info, e := os.Stat(b.auth.path)
	if e != nil || info.Mode().Perm() != 0600 {
		t.Fatal("права")
	}
	raw, e := os.ReadFile(b.auth.path)
	if e != nil || strings.Contains(string(raw), c.Value) || strings.Contains(string(raw), "sample password") || strings.Contains(string(raw), adminSID) {
		t.Fatal("секрет на диске")
	}
	restored, e := loadAuth(b.auth.path)
	if e != nil {
		t.Fatal(e)
	}
	restored.now = b.auth.now
	restored.revision = b.auth.revision
	b.auth = restored
	now = now.Add(29 * 24 * time.Hour)
	check(t, b, post("/api", "{}", c), 200)
	now = now.Add(24 * time.Hour)
	check(t, b, post("/api", "{}", c), 401)
}
func TestRenewDestroy(t *testing.T) {
	b := newTest(t)
	a := check(t, b, post("/auth/password", pw), 204).Cookies()[0]
	c := check(t, b, post("/auth/password", pw, a), 204).Cookies()[0]
	if a.Value == c.Value {
		t.Fatal("нет ротации")
	}
	check(t, b, post("/api", "{}", a), 401)
	check(t, b, post("/auth/logout", "{}", c), 204)
	check(t, b, post("/api", "{}", c), 401)
	c = check(t, b, post("/auth/password", pw), 204).Cookies()[0]
	second := check(t, b, post("/auth/password", `{"password":" sample password "}`), 204).Cookies()[0]
	if second.MaxAge != 0 {
		t.Fatal("временная сессия")
	}
	check(t, b, post("/auth/logout-all", "{}"), 401)
	check(t, b, post("/auth/logout-all", "{}", c), 204)
	check(t, b, post("/api", "{}", second), 401)
	check(t, b, post("/api", "{}", c), 401)
	c = check(t, b, post("/auth/password", pw), 204).Cookies()[0]
	b.auth.revision = func() string { return "changed" }
	check(t, b, post("/api", "{}", c), 401)
}
func TestSSO(t *testing.T) {
	b := newTest(t)
	now := time.Now()
	b.auth.now = func() time.Time { return now }
	gl := &http.Cookie{Name: "Admin-Token", Value: adminSID}
	check(t, b, post("/auth/sso", "{}"), 401)
	check(t, b, post("/auth/sso", `{"automatic":true}`, gl, &http.Cookie{Name: signedOut, Value: "1"}), 401)
	c := check(t, b, post("/auth/sso", `{"remember":true}`, gl), 204).Cookies()[0]
	if c.MaxAge != 0 {
		t.Fatal("сессия GL не должна становиться постоянной")
	}
	check(t, b, post("/api", "{}", c, gl), 200)
	check(t, b, post("/api", "{}", c), 401)
	now = now.Add(11 * time.Second)
	b.auth.verify = func(context.Context, string, string) error { return errDenied }
	check(t, b, post("/api", "{}", c, gl), 401)
}
func TestLimits(t *testing.T) {
	b := newTest(t)
	now := time.Now()
	b.auth.now = func() time.Time { return now }
	for range 5 {
		check(t, b, post("/auth/password", `{"password":"wrong"}`), 401)
	}
	r := check(t, b, post("/auth/password", pw), 429)
	if r.Header.Get("Retry-After") != "300" {
		t.Fatal("интервал")
	}
	now = now.Add(window)
	check(t, b, post("/auth/password", pw), 204)
	b.auth.verify = func(context.Context, string, string) error { return errBackend }
	check(t, b, post("/auth/password", pw), 503)
}
