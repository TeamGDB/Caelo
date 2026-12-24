package main

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/awg"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/system"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
)

const nativeDevice = "caelo0"

var nativeKey = regexp.MustCompile(`^(jc|jmin|jmax|s[1-4]|h[1-4]|i[1-5])$`)
var nativeValue = regexp.MustCompile(`^[0-9]+(-[0-9]+)?$`)
var errNative = errors.New("kernel AWG unavailable")

type kernelTunnel struct {
	state   *system.State
	network system.Config
	status  systunnel.Status
	checked time.Time
}

// Нельзя потерять параметры AWG 3.1 или локальную маскировку при переходе
// на старый драйвер. Незнакомые параметры оставляем штатному движку.
func kernelConfig(raw string) (*awg.Config, string, error) {
	c, e := awg.Parse(raw)
	if e != nil || c.MaskProfile != "" || len(c.Obfuscation) == 0 || len(c.Addresses) != 1 || !c.Addresses[0].Is4() || c.Peer.Keepalive <= 0 {
		return nil, "", errNative
	}
	ep, e := netip.ParseAddrPort(c.Peer.Endpoint)
	if e != nil || !ep.Addr().Is4() || ep.Port() == 0 {
		return nil, "", errNative
	}
	key := func(value string) string {
		b, _ := hex.DecodeString(value)
		return base64.StdEncoding.EncodeToString(b)
	}
	var text strings.Builder
	fmt.Fprintf(&text, "[Interface]\nPrivateKey = %s\n", key(c.PrivateKey))
	for k, v := range c.Obfuscation {
		if !nativeKey.MatchString(k) || v == "" || strings.ContainsAny(v, "\n\r\x00#[]=") {
			return nil, "", errNative
		}
		if k[0] != 'i' && !nativeValue.MatchString(v) {
			return nil, "", errNative
		}
		fmt.Fprintf(&text, "%s = %s\n", strings.ToUpper(k[:1])+k[1:], v)
	}
	fmt.Fprintf(&text, "[Peer]\nPublicKey = %s\n", key(c.Peer.PublicKey))
	if c.Peer.PresharedKey != "" {
		fmt.Fprintf(&text, "PresharedKey = %s\n", key(c.Peer.PresharedKey))
	}
	for _, cidr := range c.Peer.AllowedIPs {
		if _, e := netip.ParsePrefix(cidr); e != nil {
			return nil, "", errNative
		}
	}
	fmt.Fprintf(&text, "Endpoint = %s\nAllowedIPs = %s\nPersistentKeepalive = %d\n", ep, strings.Join(c.Peer.AllowedIPs, ", "), c.Peer.Keepalive)
	return c, text.String(), nil
}

// Секреты передаются только через канал stdin. Даже при ошибке проверки
// утилитой awg строка конфига не должна попасть в системный журнал.
func kernelCommand(input, bin string, args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, args...)
	if input != "" {
		cmd.Stdin = strings.NewReader(input)
	}
	out, e := cmd.Output()
	if e != nil {
		return "", errNative
	}
	return string(out), nil
}

func (k *kernelTunnel) read() systunnel.Status {
	if time.Since(k.checked) < 2*time.Second {
		return k.status
	}
	k.checked = time.Now()
	res, e := kernelCommand("", "awg", "show", nativeDevice, "latest-handshakes")
	f := strings.Fields(res)
	if e != nil || len(f) != 2 {
		k.status.Up = false
		return k.status
	}
	k.status.HandshakeUnix, _ = strconv.ParseInt(f[1], 10, 64)
	k.status.Up = k.status.HandshakeUnix > 0
	return k.status
}

func (k *kernelTunnel) stop() error {
	var e error
	if k.state != nil {
		e = system.Restore(k.state, k.network)
	}
	_, drop := kernelCommand("", "ip", "link", "del", nativeDevice)
	return errors.Join(e, drop)
}

func tryNative(raw string, p *split.Policy, mtu int) (*kernelTunnel, error) {
	if _, err := os.Stat("/sys/module/amneziawg"); err != nil {
		return nil, errNative
	}
	c, config, err := kernelConfig(raw)
	if err != nil {
		return nil, err
	}
	state, err := system.Snapshot()
	if err != nil {
		return nil, err
	}
	host, _, _ := net.SplitHostPort(c.Peer.Endpoint)
	if mtu == 0 {
		mtu = c.MTU
	}
	network := system.Config{Interface: nativeDevice, KeepDNS: true, EndpointHost: host, Address: c.Addresses[0].String(), MTU: mtu}
	for _, a := range c.DNS {
		network.DNS = append(network.DNS, a.String())
	}
	if len(network.DNS) == 0 {
		network.DNS = []string{"1.1.1.1"}
	}
	if err = network.SetSplit(p, c.Peer.AllowedIPs); err != nil {
		return nil, err
	}
	if _, err = kernelCommand("", "ip", "link", "add", nativeDevice, "type", "amneziawg"); err != nil {
		return nil, err
	}
	k := &kernelTunnel{network: network}
	ready := false
	defer func() {
		if !ready {
			_ = k.stop()
		}
	}()
	if _, err = kernelCommand("", "ip", "link", "set", "dev", nativeDevice, "alias", "caelo-uplink:"+host); err != nil {
		return nil, err
	}
	if _, err = kernelCommand(config, "awg", "setconf", nativeDevice, "/dev/stdin"); err != nil {
		return nil, err
	}
	k.state = state
	if err = system.Apply(state, network); err != nil {
		return nil, err
	}
	k.status = systunnel.Status{Interface: nativeDevice, Endpoint: c.Peer.Endpoint, Protocol: "AmneziaWG", Obfuscated: true, SinceUnix: time.Now().Unix(), Split: p != nil}
	deadline := time.Now().Add(6 * time.Second)
	for time.Now().Before(deadline) {
		k.checked = time.Time{}
		if k.read().Up {
			ready = true
			return k, nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return nil, errNative
}

// В отличие от TUN, интерфейс ядра переживает аварийный выход процесса.
// Разбираем только свою помеченную запись внутри пространства шлюза.
func recoverNative() error {
	path := "/sys/class/net/" + nativeDevice + "/ifalias"
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	host, ok := strings.CutPrefix(strings.TrimSpace(string(data)), "caelo-uplink:")
	if !ok {
		return nil
	}
	addr, err := netip.ParseAddr(host)
	if err != nil || !addr.Is4() {
		return errNative
	}
	state, err := system.Snapshot()
	if err != nil || state.DefaultInterface != "caelo-wan" {
		return errNative
	}
	if _, err = kernelCommand("", "ip", "link", "del", nativeDevice); err != nil {
		return err
	}
	_, _ = kernelCommand("", "ip", "route", "del", host+"/32", "via", state.DefaultGateway, "dev", state.DefaultInterface)
	return nil
}
