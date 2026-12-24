//go:build linux

package main

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/release"
)

const (
	feed    = "https://teamgdb.github.io/Caelo/latest.json"
	deck    = "steamos-x64"
	router  = "openwrt-arm64"
	maxFile = 64 << 20
)

var stable = regexp.MustCompile(`^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$`)
var invalid = errors.New("недопустимый пакет")
var publicKeys = []string{
	"FC7JiwkRA+FUJO36lY3VHWQGuQ7Mqm3e0xKbO2S98/E=",
	"YO9ZAcc1L0Ugzn84y5DS+md61cOU7wT3lf9PQ6xkZYk=",
}

type identity struct {
	Platform string `json:"platform"`
	Version  string `json:"version"`
	Build    int    `json:"build"`
}

type artifact struct {
	URL, SHA256, Ed25519 string
	Size                 int64
}
type manifest struct {
	Version   string
	Build     int
	Artifacts map[string]artifact
}
type offer struct {
	identity
	artifact
}

func allowed(u *url.URL) bool {
	if u.Scheme != "https" || u.User != nil || u.Port() != "" {
		return false
	}
	switch u.Host {
	case "teamgdb.github.io", "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com":
		return true
	}
	return false
}

func fetch(ctx context.Context, address string, limit int64) ([]byte, error) {
	client := http.Client{Timeout: 120 * time.Second, CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) > 4 || !allowed(req.URL) {
			return invalid
		}
		return nil
	}}
	r, err := http.NewRequestWithContext(ctx, "GET", address, nil)
	if err != nil || !allowed(r.URL) {
		return nil, invalid
	}
	r.Header.Set("User-Agent", "Caelo")
	resp, err := client.Do(r)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 || resp.ContentLength > limit {
		return nil, invalid
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if int64(len(b)) > limit {
		return nil, invalid
	}
	return b, err
}

func latest(b []byte, current identity) (offer, error) {
	var m manifest
	if json.Unmarshal(b, &m) != nil || !stable.MatchString(m.Version) || m.Build <= 0 {
		return offer{}, invalid
	}
	f, ok := m.Artifacts[current.Platform]
	if !ok || m.Build <= current.Build {
		return offer{}, nil
	}
	name := map[string]string{deck: "Caelo-SteamOS.tar.gz", router: "Caelo-OpenWrt-arm64.tar.gz"}[current.Platform]
	if name == "" || f.URL != "https://github.com/TeamGDB/Caelo/releases/download/v"+m.Version+"/"+name || f.Size < 1 || f.Size > maxFile || len(f.SHA256) != 64 || f.Ed25519 == "" {
		return offer{}, invalid
	}
	return offer{identity{current.Platform, m.Version, m.Build}, f}, nil
}

// И версия, и платформа должны входить в подписанные байты. Одного имени
// архива из манифеста недостаточно для защиты от подмены старой сборкой.
func (o offer) unpack(b []byte, keys release.Trusted) (map[string][]byte, error) {
	if int64(len(b)) != o.Size || fmt.Sprintf("%x", sha256.Sum256(b)) != o.SHA256 || release.Verify(b, o.Ed25519, keys) != nil {
		return nil, invalid
	}
	gz, err := gzip.NewReader(bytes.NewReader(b))
	if err != nil {
		return nil, invalid
	}
	defer gz.Close()
	t := tar.NewReader(io.LimitReader(gz, 128<<20))
	files := map[string][]byte{}
	prefix := ""
	if o.Platform == router {
		prefix = "caelo-router/"
	}
	for {
		h, err := t.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, invalid
		}
		if h.Typeflag == tar.TypeDir {
			continue
		}
		name, ok := strings.CutPrefix(h.Name, prefix)
		if !ok || h.Typeflag != tar.TypeReg || strings.Contains(name, "/") || files[name] != nil || h.Size > maxFile {
			return nil, invalid
		}
		file, err := io.ReadAll(t)
		if err != nil {
			return nil, invalid
		}
		files[name] = file
	}
	var id identity
	if json.Unmarshal(files["release.json"], &id) != nil || id != o.identity {
		return nil, invalid
	}
	if o.Platform == deck {
		z, err := zip.NewReader(bytes.NewReader(files["Caelo-Deck.zip"]), int64(len(files["Caelo-Deck.zip"])))
		if err != nil {
			return nil, invalid
		}
		var size uint64
		for _, f := range z.File {
			if f.UncompressedSize64 > maxFile || !f.Mode().IsRegular() || !strings.HasPrefix(f.Name, "Caelo/") || files[f.Name] != nil {
				return nil, invalid
			}
			size += f.UncompressedSize64
			if size > 96<<20 {
				return nil, invalid
			}
			r, err := f.Open()
			if err != nil {
				return nil, invalid
			}
			data, err := io.ReadAll(r)
			r.Close()
			if err != nil {
				return nil, invalid
			}
			files[f.Name] = data
		}
	}
	return files, nil
}
