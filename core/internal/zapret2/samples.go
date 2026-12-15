package zapret2

import (
	"crypto/rand"
	_ "embed"
	"errors"
	lua "github.com/yuin/gopher-lua"
)

//go:embed zapret2/dht_find_node.bin
var dht string

//go:embed zapret2/dtls_clienthello_w3_org.bin
var dtls string

//go:embed zapret2/quic2_example_com.bin
var quic string

//go:embed zapret2/ntp4.bin
var ntp string

// Only fixed, versioned data from the binary reaches the Lua strategy.
func coverPackets(profile string) ([][]byte, error) {
	return samplePackets(profile, 3)
}

func samplePackets(profile string, digits int) ([][]byte, error) {
	var patterns [][]byte
	switch profile {
	case "default":
		// nfqws2 ApplyDefaultBlobs: fake_default_quic.
		packet := make([]byte, 620)
		packet[0] = 0x40
		patterns = [][]byte{packet}
	case "dht":
		patterns = [][]byte{[]byte(dht)}
	case "dtls":
		hello := []byte(dtls)
		rand.Read(hello[27:59])
		patterns = [][]byte{hello}
	case "quic":
		short := make([]byte, 620)
		short[0] = 0x40
		rand.Read(short[1:])
		patterns = [][]byte{[]byte(quic), short}
	case "stun":
		for range 2 {
			request := make([]byte, 20)
			copy(request, []byte{0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42})
			rand.Read(request[8:])
			patterns = append(patterns, request)
		}
	case "ntp":
		request := []byte(ntp)
		rand.Read(request[40:])
		patterns = [][]byte{request}
	default:
		return nil, errors.New("unsupported UDP profile")
	}
	l, err := newVM()
	if err != nil {
		return nil, err
	}
	defer l.Close()
	var packets [][]byte
	// The socket sends these datagrams to the configured peer. Lua cannot
	// open a socket, change the destination, or access the host filesystem.
	l.SetGlobal("rawsend_payload_segmented", l.NewFunction(func(l *lua.LState) int {
		payload := l.CheckString(2)
		if len(payload) == 0 || len(payload) > 1232 || len(packets) >= len(patterns) {
			l.RaiseError("invalid datagram")
		}
		packets = append(packets, []byte(payload))
		return 0
	}))
	emit := "emit"
	if profile == "dht" {
		emit = "emit_dht"
	}
	for _, data := range patterns {
		if err := l.CallByParam(lua.P{Fn: l.GetGlobal(emit), Protect: true}, lua.LString(data), lua.LNumber(digits)); err != nil {
			return nil, err
		}
	}
	if len(packets) != len(patterns) {
		return nil, errors.New("missing datagram")
	}
	return packets, nil
}
