//go:build linux && !android

package awg

import (
	"errors"
	"fmt"
	"net"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

func TestRouterBindRoundtrip(t *testing.T) {
	b := NewRouterBind()
	fns, port, err := b.Open(0)
	if err != nil || len(fns) != 1 || port == 0 {
		t.Fatal(err)
	}
	defer b.Close()
	if _, _, e := b.Open(0); !errors.Is(e, conn.ErrBindAlreadyOpen) {
		t.Fatal(e)
	}
	if _, e := b.ParseEndpoint("[::1]:9"); e == nil {
		t.Fatal("IPv6")
	}
	dst, e := b.ParseEndpoint(fmt.Sprintf("127.0.0.1:%d", port))
	if e != nil {
		t.Fatal(e)
	}
	packets := make([][]byte, b.BatchSize())
	for i := range packets {
		packets[i] = []byte{byte(i), 1, 2, 3}
	}
	if e = b.Send(packets, dst); e != nil {
		t.Fatal(e)
	}
	sizes := make([]int, len(packets))
	eps := make([]conn.Endpoint, len(packets))
	stop := time.AfterFunc(5*time.Second, func() { b.Close() })
	defer stop.Stop()
	for got := 0; got < len(packets); {
		for i := range packets {
			packets[i] = make([]byte, 64)
		}
		n, e := fns[0](packets, sizes, eps)
		if e != nil {
			t.Fatal(e)
		}
		for i := range n {
			if sizes[i] != 4 || eps[i].DstToString() != dst.DstToString() || int(packets[i][0]) != got+i {
				t.Fatal("ошибка пакета", got+i)
			}
		}
		got += n
	}
	if e = b.Close(); e != nil {
		t.Fatal(e)
	}
	if _, e := fns[0](packets, sizes, eps); !errors.Is(e, net.ErrClosed) {
		t.Fatal(e)
	}
	if e = b.Send(packets, dst); !errors.Is(e, net.ErrClosed) {
		t.Fatal(e)
	}
	if _, _, e = b.Open(0); e != nil {
		t.Fatal(e)
	}
}
