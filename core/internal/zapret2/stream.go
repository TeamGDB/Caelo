package zapret2

import (
	"bytes"
	"errors"
	"slices"
	"strconv"
	"strings"

	lua "github.com/yuin/gopher-lua"
	"golang.org/x/crypto/cryptobyte"
)

func (s Stream) UsesLua() bool     { return s.Method == "multisplit" || s.Method == "tcpseg" }
func (s Stream) RecordSplit() bool { return s.Method == "tlsrecord" }

func (s Stream) valid() bool {
	if s.Delay < 0 || s.Delay > 250 || s.Writes < 0 || s.Writes > 8 {
		return false
	}
	if s.UsesLua() {
		if len(s.Positions) < 1 || len(s.Positions) > 15 || s.Delay*len(s.Positions) > 250 || s.Size != 0 || s.Pieces != 0 {
			return false
		}
		if s.IdleSeconds != 0 && (s.IdleSeconds < 5 || s.IdleSeconds > 3600) {
			return false
		}
		for _, pos := range s.Positions {
			if _, _, ok := parsePosition(pos); !ok {
				return false
			}
		}
		return true
	}
	return (s.Method == "" || (s.RecordSplit() && s.Writes == 0)) && len(s.Positions) == 0 &&
		s.IdleSeconds == 0 && s.Size >= 1 && s.Size <= 2048 && s.Pieces >= 2 && s.Pieces <= 16 && s.Delay*s.Pieces <= 250
}

// Packets is the range of writes processed by the native Xray fragmenter.
func (s Stream) Packets() string {
	if s.RecordSplit() {
		return "tlshello"
	}
	return "1-" + strconv.Itoa(max(s.Writes, 1))
}

// Resolve a bounded set of zero-based byte offsets. No extension payloads
// or host names are passed to the Lua evaluator.
func parsePosition(pos string) (string, int, bool) {
	if n, err := strconv.Atoi(pos); err == nil {
		return "", n, n != 0 && n >= -65535 && n <= 65535
	}
	var delta int
	if i := strings.IndexAny(pos, "+-"); i >= 0 {
		n, err := strconv.Atoi(pos[i:])
		if err != nil || n < -65535 || n > 65535 {
			return "", 0, false
		}
		delta = n
		pos = pos[:i]
	}
	switch pos {
	case "mid", "host", "endhost", "sniext", "sld", "midsld", "endsld":
		return pos, delta, true
	}
	return "", 0, false
}

type serverName struct {
	extension, start, end int
}

// Read only a complete ClientHello in the first TLS record. Truncated,
// encrypted or unusual records simply have no SNI-relative markers.
func clientHelloName(data []byte) (serverName, bool) {
	var record, hello, exts, ext, names, name, unused cryptobyte.String
	r := cryptobyte.String(data)
	if len(r) < 5 || r[0] != 22 || r[1] != 3 || !r.Skip(3) || !r.ReadUint16LengthPrefixed(&record) ||
		len(record) < 4 || record[0] != 1 || !record.Skip(1) || !record.ReadUint24LengthPrefixed(&hello) ||
		!hello.Skip(34) || !hello.ReadUint8LengthPrefixed(&unused) || !hello.ReadUint16LengthPrefixed(&unused) ||
		!hello.ReadUint8LengthPrefixed(&unused) || !hello.ReadUint16LengthPrefixed(&exts) {
		return serverName{}, false
	}
	base := len(data) - len(r) - len(record) - len(hello)
	for len(exts) > 0 {
		offset := base - len(exts)
		var typ uint16
		if !exts.ReadUint16(&typ) || !exts.ReadUint16LengthPrefixed(&ext) {
			break
		}
		if typ != 0 {
			continue
		}
		if !ext.ReadUint16LengthPrefixed(&names) {
			break
		}
		for len(names) > 0 {
			var kind uint8
			if !names.ReadUint8(&kind) || !names.ReadUint16LengthPrefixed(&name) {
				break
			}
			if kind != 0 || len(name) == 0 {
				continue
			}
			end := base - len(exts) - len(ext) - len(names)
			return serverName{offset, end - len(name), end}, true
		}
		break
	}
	return serverName{}, false
}

func (s Stream) cuts(data []byte) []int {
	var markers map[string]int
	var cuts []int
	for _, pos := range s.Positions {
		key, delta, ok := parsePosition(pos)
		if !ok {
			continue
		}
		n := delta
		switch key {
		case "":
			if n < 0 {
				n += len(data)
			}
		case "mid":
			n += len(data) / 2
		default:
			if markers == nil {
				markers = make(map[string]int)
				if h, found := clientHelloName(data); found {
					markers["host"], markers["endhost"], markers["sniext"] = h.start, h.end, h.extension
					host := data[h.start:h.end]
					if i := bytes.LastIndexByte(host, '.'); i > 0 {
						left := bytes.LastIndexByte(host[:i], '.') + 1
						markers["sld"] = h.start + left
						markers["endsld"] = h.start + i
						markers["midsld"] = h.start + left + (i-left)/2
					}
				}
			}
			at, found := markers[key]
			if !found {
				continue
			}
			n += at
		}
		if n > 0 && n < len(data) {
			cuts = append(cuts, n)
		}
	}
	slices.Sort(cuts)
	return slices.Compact(cuts)
}

// Segments yields strictly ordered ends in data. Go retains ownership of
// the bytes. A plan that drops, overlaps or adds even one byte is rejected.
func (s Stream) Segments(data []byte) ([]int, error) {
	if !s.UsesLua() || !s.valid() {
		return nil, ErrProfile
	}
	if len(data) < 2 || len(data) > 65535 {
		return []int{len(data)}, nil
	}
	cuts := s.cuts(data)
	if len(cuts) == 0 {
		return []int{len(data)}, nil
	}
	l, err := newVM()
	if err != nil {
		return nil, err
	}
	defer l.Close()
	positions := l.CreateTable(len(cuts), 0)
	for _, n := range cuts {
		positions.Append(lua.LNumber(n + 1))
	}
	ends := make([]int, 0, len(cuts)+1)
	offset := 0
	l.SetGlobal("rawsend_payload_segmented", l.NewFunction(func(l *lua.LState) int {
		start := l.CheckInt(3)
		end := start + len(l.CheckString(2))
		if start != offset || end <= start || end > len(data) || len(ends) > len(cuts) {
			l.RaiseError("invalid stream range")
		}
		ends = append(ends, end)
		offset = end
		l.Push(lua.LTrue)
		return 1
	}))
	if err = l.CallByParam(lua.P{Fn: l.GetGlobal("split_plan"), Protect: true}, lua.LString(s.Method), lua.LNumber(len(data)), positions); err != nil {
		return nil, err
	}
	if offset != len(data) || len(ends) != len(cuts)+1 || !slices.Equal(ends[:len(cuts)], cuts) {
		return nil, errors.New("incomplete stream plan")
	}
	return ends, nil
}
