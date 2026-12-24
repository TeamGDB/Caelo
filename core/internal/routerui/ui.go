// Package routerui содержит общую панель шлюза для SSH и домашней сети.
package routerui

import (
	"crypto/sha256"
	_ "embed"
	"encoding/base64"
	"net/http"
	"strings"
)

//go:embed panel.html
var template string

//go:embed sky.svg
var sky []byte

//go:embed icon.png
var logo []byte

//go:embed panel.css
var css string

//go:embed panel.js
var javascript string

var body = []byte(strings.NewReplacer(
	"SKY_ART", "data:image/svg+xml;base64,"+base64.StdEncoding.EncodeToString(sky),
	"LOGO_ART", "data:image/png;base64,"+base64.StdEncoding.EncodeToString(logo),
).Replace(strings.NewReplacer("/*PANEL_CSS*/", css, "/*PANEL_JS*/", javascript).Replace(template)))

func Serve(w http.ResponseWriter) {
	sum := sha256.Sum256([]byte(javascript))
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; img-src data:; script-src 'sha256-"+base64.StdEncoding.EncodeToString(sum[:])+"'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
	w.Write(body)
}
