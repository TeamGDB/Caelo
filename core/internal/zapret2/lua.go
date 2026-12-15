// Package zapret2 provides per-connection UDP and stream masking plans.
package zapret2

import (
	"crypto/rand"
	_ "embed"
	"errors"
	"strings"
	"sync"
	"time"

	lua "github.com/yuin/gopher-lua"
	"github.com/yuin/gopher-lua/parse"
)

//go:embed zapret2/fake.lua
var fakeLua string

//go:embed zapret2/udp.lua
var udpLua string

//go:embed zapret2/host.lua
var hostLua string

//go:embed zapret2/stream.lua
var streamLua string

// Only the immutable code is shared. Each invocation has its own globals,
// output callbacks and buffers, including parallel XHTTP connections.
var bundledCode = sync.OnceValues(func() ([]*lua.FunctionProto, error) {
	var programs []*lua.FunctionProto
	for _, file := range []struct{ name, source string }{
		{"fake", fakeLua}, {"udp", udpLua}, {"stream", streamLua}, {"host", hostLua},
	} {
		tree, err := parse.Parse(strings.NewReader(file.source), file.name)
		if err != nil {
			return nil, err
		}
		program, err := lua.Compile(tree, file.name)
		if err != nil {
			return nil, err
		}
		programs = append(programs, program)
	}
	return programs, nil
})

// newVM loads only bundled code. No library for files, modules or network
// access is exposed. The diagnostic command also uses the same helpers.
func newVM() (*lua.LState, error) {
	programs, err := bundledCode()
	if err != nil {
		return nil, err
	}
	l := lua.NewState(lua.Options{SkipOpenLibs: true})
	lua.OpenString(l)
	l.Pop(1)
	lua.OpenTable(l)
	l.Pop(1)
	for name, fn := range map[string]lua.LGFunction{
		"type":     func(l *lua.LState) int { l.Push(lua.LString(l.Get(1).Type().String())); return 1 },
		"tostring": func(l *lua.LState) int { l.Push(lua.LString(l.CheckString(1))); return 1 },
		"tonumber": func(l *lua.LState) int {
			if l.Get(1) == lua.LNil {
				l.Push(lua.LNil)
			} else {
				l.Push(l.CheckNumber(1))
			}
			return 1
		},
		"divint": func(l *lua.LState) int { l.Push(lua.LNumber(l.CheckInt(1) / l.CheckInt(2))); return 1 },
		"assert": func(l *lua.LState) int {
			if !l.ToBool(1) {
				l.RaiseError("invalid UDP plan")
			}
			return 0
		},
	} {
		l.SetGlobal(name, l.NewFunction(fn))
	}
	for _, program := range programs {
		if err := l.CallByParam(lua.P{Fn: l.NewFunctionFromProto(program), Protect: true}); err != nil {
			l.Close()
			return nil, err
		}
	}
	return l, nil
}

type action struct {
	Increment int
	Duplicate bool
	DelayMS   int
	Strip     bool
}

type result struct {
	Packet    []byte
	Duplicate bool
	Delay     time.Duration
	Strip     bool
}

func profileTTL(requested int) (int, error) {
	l, err := newVM()
	if err != nil {
		return 0, err
	}
	defer l.Close()
	if err = l.CallByParam(lua.P{Fn: l.GetGlobal("probe_ttl"), NRet: 1, Protect: true}, lua.LNumber(requested)); err != nil {
		return 0, err
	}
	ttl := l.ToInt(-1)
	if ttl != requested || ttl < 1 || ttl > 255 {
		return 0, ErrProfile
	}
	return ttl, nil
}

// shape sends a length model to the embedded Lua code. The original bytes
// always come from AWG. Only the extra random padding can come back from Lua.
func shape(packet []byte, a action) (result, error) {
	target := len(packet) + a.Increment
	if len(packet) > 4096 || target <= 0 || (a.Increment != 0 && target > 1600) || a.DelayMS < 0 || a.DelayMS > 1000 {
		return result{}, errors.New("invalid UDP plan")
	}
	l, err := newVM()
	if err != nil {
		return result{}, err
	}
	defer l.Close()
	pad := make([]byte, max(1, a.Increment))
	rand.Read(pad)
	err = l.CallByParam(lua.P{Fn: l.GetGlobal("plan"), NRet: 4, Protect: true},
		lua.LNumber(len(packet)), lua.LNumber(a.Increment), lua.LString(pad), lua.LBool(a.Duplicate), lua.LNumber(a.DelayMS), lua.LBool(a.Strip))
	if err != nil {
		return result{}, err
	}
	model := l.ToString(-4)
	out := result{Packet: packet, Duplicate: l.ToBool(-3), Delay: time.Duration(l.ToInt(-2)) * time.Millisecond, Strip: l.ToBool(-1)}
	if len(model) != target || out.Delay < 0 || out.Delay > time.Second {
		return result{}, errors.New("invalid Lua plan")
	}
	if a.Increment != 0 {
		out.Packet = make([]byte, target)
		n := copy(out.Packet, packet)
		copy(out.Packet[n:], model[n:])
	}
	return out, nil
}
