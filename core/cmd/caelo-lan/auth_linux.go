package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"
)

const (
	sessionName = "__Host-caelo"
	signedOut   = "__Host-caelo-logout"
	shortTTL    = 8 * time.Hour
	rememberTTL = 30 * 24 * time.Hour
	window      = 5 * time.Minute
	maxSessions = 32
)

var (
	errBackend = errors.New("authentication unavailable")
	errDenied  = errors.New("denied")
	errLimited = errors.New("rate limited")
	validSID   = regexp.MustCompile(`^[a-zA-Z0-9._-]{16,128}$`)
)

//go:embed auth.uc
var verifier string

func openwrt(ctx context.Context, kind, credential string) error {
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	raw, err := json.Marshal(map[string]string{"kind": kind, "credential": credential})
	if err != nil {
		return errBackend
	}
	defer clear(raw)
	cmd := exec.CommandContext(ctx, "/usr/bin/ucode", "-e", verifier)
	cmd.Stdin = bytes.NewReader(raw)
	reply, err := cmd.Output()
	if err != nil {
		return errBackend
	}
	switch string(reply) {
	case "ok":
		return nil
	case "denied":
		return errDenied
	}
	return errBackend
}

// Учитываем замену системного файла паролей, не читая его содержимое.
func passwordRevision() string {
	var st unix.Stat_t
	if unix.Stat("/etc/shadow", &st) != nil {
		return ""
	}
	return fmt.Sprintf("%d-%d-%d", st.Ino, st.Mtim.Sec, st.Mtim.Nsec)
}
func digest(raw string) string {
	sum := sha256.Sum256([]byte(raw))
	return hex.EncodeToString(sum[:])
}

type grant struct {
	Until     int64
	Revision  string
	Remember  bool
	GL        string
	LastCheck int64
}
type auth struct {
	sync.Mutex
	sessions map[string]grant
	failures map[string][]time.Time
	now      func() time.Time
	verify   func(context.Context, string, string) error
	revision func() string
	path     string
}

func loadAuth(path string) (*auth, error) {
	a := &auth{sessions: map[string]grant{}, failures: map[string][]time.Time{}, now: time.Now, verify: openwrt, revision: passwordRevision, path: path}
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return a, nil
	}
	if err != nil {
		return nil, err
	}
	var old map[string]grant
	if json.Unmarshal(data, &old) != nil {
		return nil, errBackend
	}
	for k, g := range old {
		if len(k) == 64 && g.Remember && g.GL == "" && g.Until > a.now().Unix() && g.Until <= a.now().Add(rememberTTL).Unix() && len(a.sessions) < maxSessions {
			a.sessions[k] = g
		}
	}
	return a, nil
}
func (a *auth) save() error {
	disk := make(map[string]grant)
	for k, g := range a.sessions {
		if g.Remember && g.GL == "" {
			disk[k] = g
		}
	}
	tmp, err := os.CreateTemp(filepath.Dir(a.path), ".sessions-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	err = json.NewEncoder(tmp).Encode(disk)
	if err == nil {
		err = tmp.Sync()
	}
	if e := tmp.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), a.path)
}
func (a *auth) prune() {
	now := a.now()
	for ip, entries := range a.failures {
		for len(entries) > 0 && !entries[0].After(now.Add(-window)) {
			entries = entries[1:]
		}
		if len(entries) == 0 {
			delete(a.failures, ip)
		} else {
			a.failures[ip] = entries
		}
	}
	for k, g := range a.sessions {
		if g.Until <= now.Unix() {
			delete(a.sessions, k)
		}
	}
}

func cookie(r *http.Request, name string) string {
	c, err := r.Cookie(name)
	if err != nil {
		return ""
	}
	return c.Value
}

func setCookie(w http.ResponseWriter, name, value string, age int) {
	http.SetCookie(w, &http.Cookie{Name: name, Value: value, Path: "/", HttpOnly: true, Secure: true, SameSite: http.SameSiteStrictMode, MaxAge: age})
}

func (a *auth) login(ctx context.Context, ip, kind, value string, remember bool, prev string) (string, int, error) {
	if value == "" || len(value) > 1024 || strings.IndexByte(value, 0) >= 0 {
		return "", 0, errDenied
	}
	if kind == "gl" {
		if !validSID.MatchString(value) {
			return "", 0, errDenied
		}
		remember = false
	} else if kind != "password" {
		return "", 0, errDenied
	}
	a.Lock()
	defer a.Unlock()
	a.prune()
	now := a.now()
	total := 0
	for _, f := range a.failures {
		total += len(f)
	}
	if len(a.failures[ip]) >= 5 || total >= 30 {
		return "", 0, errLimited
	}
	rev := a.revision()
	if rev == "" {
		return "", 0, errBackend
	}
	if err := a.verify(ctx, kind, value); err != nil {
		if err == errDenied {
			a.failures[ip] = append(a.failures[ip], now)
		}
		return "", 0, err
	}
	if a.revision() != rev {
		return "", 0, errBackend
	}
	delete(a.failures, ip)
	oldKey := digest(prev)
	old := a.sessions[oldKey]
	delete(a.sessions, oldKey)
	if len(a.sessions) >= maxSessions {
		return "", 0, errLimited
	}
	raw := rand.Text()
	key := digest(raw)
	ttl, age := shortTTL, 0
	if remember {
		ttl = rememberTTL
		age = int(ttl.Seconds())
	}
	g := grant{Until: now.Add(ttl).Unix(), Remember: remember, Revision: rev}
	if kind == "gl" {
		g.GL = digest(value)
		g.LastCheck = now.Unix()
	}
	a.sessions[key] = g
	if remember || old.Remember {
		if a.save() != nil {
			delete(a.sessions, key)
			if old.Until != 0 {
				a.sessions[oldKey] = old
			}
			return "", 0, errBackend
		}
	}
	return raw, age, nil
}

func (a *auth) valid(r *http.Request) bool {
	raw := cookie(r, sessionName)
	if raw == "" {
		return false
	}
	a.Lock()
	defer a.Unlock()
	key := digest(raw)
	g, ok := a.sessions[key]
	if !ok {
		return false
	}
	now := a.now().Unix()
	if g.Until <= now || g.Revision == "" || g.Revision != a.revision() {
		delete(a.sessions, key)
		return false
	}
	if g.GL != "" {
		sid := cookie(r, "Admin-Token")
		if digest(sid) != g.GL {
			return false
		}
		if now-g.LastCheck >= 10 {
			if a.verify(r.Context(), "gl", sid) != nil {
				delete(a.sessions, key)
				return false
			}
			g.LastCheck = now
			a.sessions[key] = g
		}
	}
	return true
}

func (a *auth) logout(raw string, all bool) error {
	a.Lock()
	defer a.Unlock()
	key := digest(raw)
	remembered := a.sessions[key].Remember
	if all {
		clear(a.sessions)
	} else {
		delete(a.sessions, key)
	}
	if (all || remembered) && a.save() != nil {
		return errBackend
	}
	return nil
}
