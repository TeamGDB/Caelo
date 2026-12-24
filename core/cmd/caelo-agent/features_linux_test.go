package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"image/png"
	"strings"
	"testing"

	"github.com/TeamGDB/Caelo/core/internal/awgtest"
	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/qrcode"
)

func TestImportAndRules(t *testing.T) {
	a, _ := setup(t)
	srv := awgtest.Start(t, awgtest.Options{})
	send := func(k, v, c string) view {
		t.Helper()
		out := a.request(t.Context(), command{k, v, c})
		if out.Error != "" {
			t.Fatalf("%s: %s", k, out.Error)
		}
		return out
	}
	v := send("local", srv.ClientConfig, "Local")
	if len(v.Choices) != 1 || !v.Choices[0].Local {
		t.Fatal(v.Error)
	}
	id := v.Choices[0].ID
	send("select", id, "")
	send("rename", id, "Home")
	send("preview", "10.77.0.0/16, 10.3.0.1", "Test")
	send("list-find", "10.3.0.1", "")
	send("list-save", "", "")
	send("only", "", "10.3.0.1:8080")
	if e := a.do(t.Context(), command{"direct", "", "10.3.0.1:8080"}); e == "" {
		t.Fatal("ошибка направления")
	}
	send("direct", "", "")
	p, e := a.cfg.routePolicy()
	if e != nil || p.Mode != "direct" || len(p.Prefixes) != 2 {
		t.Fatal("не применён список")
	}
	send("mask", `{"enabled":true,"auto":true,"udp":"udplen-jumbo-late","tcp":"tcp-split"}`, "")
	if len(a.cfg.candidates(a.cfg.Local[0], false)) != 4 {
		t.Fatal("неверное число профилей")
	}
	send("log", "on", "")
	send("language", "en", "")
	v = send("theme", "light", "")
	b, _ := json.Marshal(v)
	if strings.Contains(string(b), "PrivateKey") || len(v.Events) == 0 || v.Choices[0].Name != "Home" {
		t.Fatal("данные профиля")
	}
	send("delete", id, "")
	if a.cfg.Selected != "" || len(a.cfg.all()) != 0 {
		t.Fatal("профиль не удалён")
	}
}

func TestQR(t *testing.T) {
	const raw = "https://example.org/sub/example"
	m, err := qrcode.NewQRCodeWriter().Encode("caelo://add?url=https%3A%2F%2Fexample.org%2Fsub%2Fexample", gozxing.BarcodeFormat_QR_CODE, 300, 300, nil)
	if err != nil {
		t.Fatal(err)
	}
	var b bytes.Buffer
	if err = png.Encode(&b, m); err != nil {
		t.Fatal(err)
	}
	if got, err := readQR(base64.StdEncoding.EncodeToString(b.Bytes())); err != nil || got != raw {
		t.Fatal(err)
	}
}

func TestLinkList(t *testing.T) {
	link := "vless://00000000-0000-4000-8000-000000000001@cdn.example.com:443?encryption=none&type=xhttp&mode=packet-up&path=%2Fxhttp&security=tls&sni=cdn.example.com&host=cdn.example.com&fp=safari&alpn=h2%2Chttp%2F1.1#Demo"
	for _, input := range []string{link, base64.RawStdEncoding.EncodeToString([]byte(link))} {
		nodes, err := parseDocument([]byte(input), catalog{})
		if err != nil || len(nodes) != 1 || nodes[0].Name != "Demo" {
			t.Fatal(err)
		}
	}
}
