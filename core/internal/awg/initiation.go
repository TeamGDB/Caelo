package awg

import (
	"encoding/binary"
	"strings"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"golang.org/x/crypto/chacha20"

	"github.com/TeamGDB/Caelo/core/internal/zapret2"
)

// A size test alone can mistake ordinary data for a rekey. Check the
// outgoing initiation's MAC1 using the same peer key as the AWG device.
// This is a local type discriminator, not proof of a remote handshake.
type initiationMatcher struct {
	prefix     int
	padding    int
	variable   bool
	header     device.UintRange
	protection device.HeaderCipherKey
	checker    device.CookieChecker
}

func newInitiationMatcher(c *Config, padding, noise int) (*initiationMatcher, error) {
	m := &initiationMatcher{prefix: noise, padding: padding,
		variable: uapiValue("randomtrailers", c.Obfuscation["randomtrailers"]) == "true"}
	for _, key := range []string{"i1", "i2", "i3", "i4", "i5"} {
		if strings.TrimSpace(c.Obfuscation[key]) != "" {
			m.prefix++
		}
	}
	var peer device.NoisePublicKey
	if peer.FromHex(c.Peer.PublicKey) != nil {
		return nil, zapret2.ErrProfile
	}
	m.checker.Init(peer)
	m.header.FromUint32(device.MessageInitiationType, device.MessageInitiationType)
	if h := c.Obfuscation["h1"]; h != "" && m.header.FromString(h) != nil {
		return nil, zapret2.ErrProfile
	}
	if key := c.Obfuscation["headerprotectionkey"]; key != "" {
		if m.protection.FromHex(key) != nil || (!m.protection.IsZero() && padding < device.HeaderCipherNonceSize) {
			return nil, zapret2.ErrProfile
		}
	}
	return m, nil
}

func (m *initiationMatcher) matches(batch [][]byte) bool {
	if len(batch) == 0 || len(batch) != m.prefix+1 {
		return false
	}
	raw := batch[len(batch)-1]
	end := m.padding + device.MessageInitiationSize
	if len(raw) < end || (!m.variable && len(raw) != end) {
		return false
	}
	msg := raw[m.padding:end]
	if !m.protection.IsZero() {
		// Header protection covers the MAC. Inspect only a private copy.
		cipher, err := chacha20.NewUnauthenticatedCipher(m.protection[:], raw[:device.HeaderCipherNonceSize])
		if err != nil {
			return false
		}
		var scratch [device.MessageInitiationSize]byte
		cipher.XORKeyStream(scratch[:], msg)
		msg = scratch[:]
	}
	return m.header.Contains(binary.LittleEndian.Uint32(msg)) && m.checker.CheckMAC1(msg)
}
