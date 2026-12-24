package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/TeamGDB/Caelo/core/internal/release"
)

func signed(t *testing.T, b []byte, id identity) (offer, release.Trusted) {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	sig := base64.StdEncoding.EncodeToString(ed25519.Sign(priv, b))
	return offer{id, artifact{SHA256: fmt.Sprintf("%x", sha256.Sum256(b)), Size: int64(len(b)), Ed25519: sig}}, release.Trusted{pub}
}

func TestSignedPlatform(t *testing.T) {
	id := identity{router, "1.2.3", 45}
	meta, _ := json.Marshal(id)
	var b bytes.Buffer
	gzipOut := gzip.NewWriter(&b)
	w := tar.NewWriter(gzipOut)
	w.WriteHeader(&tar.Header{Name: "caelo-router/release.json", Mode: 0644, Size: int64(len(meta))})
	w.Write(meta)
	w.Close()
	gzipOut.Close()
	o, keys := signed(t, b.Bytes(), id)
	if _, err := o.unpack(b.Bytes(), keys); err != nil {
		t.Fatal(err)
	}
	o.Build++
	if _, err := o.unpack(b.Bytes(), keys); err == nil {
		t.Fatal("подмена номера")
	}
	o.identity = id
	o.Platform = deck
	if _, err := o.unpack(b.Bytes(), keys); err == nil {
		t.Fatal("подмена платформы")
	}
	o.identity = id
	b.Bytes()[0] ^= 1
	o.SHA256 = fmt.Sprintf("%x", sha256.Sum256(b.Bytes()))
	if _, err := o.unpack(b.Bytes(), keys); err == nil {
		t.Fatal("подмена содержимого и хеша")
	}
}

func TestStable(t *testing.T) {
	cur := identity{deck, "1.0.0", 9}
	feed := manifest{Version: "1.0.1", Build: 10, Artifacts: map[string]artifact{deck: {URL: "https://github.com/TeamGDB/Caelo/releases/download/v1.0.1/Caelo-SteamOS.tar.gz", SHA256: strings.Repeat("a", 64), Size: 12, Ed25519: "signed"}}}
	check := func(want int) {
		b, _ := json.Marshal(feed)
		o, _ := latest(b, cur)
		if o.Build != want {
			t.Fatal(o)
		}
	}
	check(10)
	feed.Build = 9
	check(0)
	feed.Build = 10
	feed.Version = "1.0.1-rc.1"
	check(0)
	feed.Version = "1.0.1"
	v := feed.Artifacts[deck]
	v.URL = "https://example.org/fake"
	feed.Artifacts[deck] = v
	check(0)
	if !idleDeck("GAMESCOPE_FOCUSABLE_APPS(CARDINAL) = 769") || idleDeck("") || idleDeck("GAMESCOPE_FOCUSABLE_APPS(CARDINAL) = 769, 123") {
		t.Fatal("определение игры")
	}
}

func TestApplyRestore(t *testing.T) {
	for _, platform := range []string{deck, router} {
		t.Run(platform, func(t *testing.T) {
			dir := t.TempDir()
			root, err := os.OpenRoot(dir)
			if err != nil {
				t.Fatal(err)
			}
			defer root.Close()
			id := identity{platform, "1.2.3", 45}
			good := false
			i := installation{root, layout(id, root, root), func() error { return nil }, func(identity) bool { return good }}
			files := map[string][]byte{}
			for _, f := range i.targets {
				os.MkdirAll(filepath.Join(dir, filepath.Dir(f.name)), 0700)
				if err := write(root, f.name, []byte("old"), f.mode); err != nil {
					t.Fatal(err)
				}
				files[f.src] = []byte("new")
			}
			if err := write(root, "agent.json", []byte("settings"), 0600); err != nil {
				t.Fatal(err)
			}
			verify := func(want string) {
				t.Helper()
				for _, f := range i.targets {
					v, err := root.ReadFile(f.name)
					if err != nil || string(v) != want {
						t.Fatal(f.name, err)
					}
				}
				if b, _ := root.ReadFile("agent.json"); string(b) != "settings" {
					t.Fatal("настройки потеряны")
				}
			}
			if !errors.Is(i.apply(id, files, func() bool { return false }), errBusy) {
				t.Fatal("занято")
			}
			verify("old")
			if i.apply(id, files, func() bool { return true }) == nil {
				t.Fatal("сбой проверки запуска")
			}
			verify("old")
			first := i.targets[0]
			if root.Rename(first.name, first.name+".prev") != nil || write(root, first.name, []byte("new"), 0755) != nil || write(root, "pending.json", []byte("{}"), 0600) != nil {
				t.Fatal("подготовка")
			}
			if err = i.recover(); err != nil {
				t.Fatal(err)
			}
			verify("old")
			good = true
			if err = i.apply(id, files, func() bool { return true }); err != nil {
				t.Fatal(err)
			}
			verify("new")
		})
	}
}

// Полная проверка архивов после сборки и генерации манифеста с временным ключом.
func TestBuiltPackages(t *testing.T) {
	dir := os.Getenv("CAELO_TEST_RELEASE")
	if dir == "" {
		t.Skip("нет сборок")
	}
	keys, err := release.ParseTrusted([]string{os.Getenv("CAELO_TEST_PUBLIC")})
	if err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(dir + "/latest.json")
	if err != nil {
		t.Fatal(err)
	}
	for _, platform := range []string{deck, router} {
		o, err := latest(b, identity{platform, "0.0.1", 1})
		if err != nil || o.Build == 0 {
			t.Fatal(platform, err)
		}
		pkg, err := os.ReadFile(dir + "/" + filepath.Base(o.URL))
		if err != nil {
			t.Fatal(err)
		}
		files, err := o.unpack(pkg, keys)
		if err != nil {
			t.Fatal(platform, err)
		}
		for _, f := range layout(o.identity, nil, nil) {
			if len(files[f.src]) == 0 {
				t.Fatal(f.src)
			}
		}
	}
}
