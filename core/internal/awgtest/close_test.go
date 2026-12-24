package awgtest

import (
	"testing"
	"testing/synctest"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

type recorder struct {
	tun.Device
	order chan string
}

func (r recorder) Write(bufs [][]byte, _ int) (int, error) {
	r.order <- "write"
	return len(bufs), nil
}
func (r recorder) Close() error {
	r.order <- "close"
	return nil
}

func TestLastPacketBeforeClose(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		r := recorder{order: make(chan string, 2)}
		f := farTun{Device: r, delay: time.Second}
		packet := make([]byte, 20)
		packet[0] = 0x45
		copy(packet[16:], FarAddress.AsSlice())
		if _, err := f.Write([][]byte{packet}, 0); err != nil {
			t.Fatal(err)
		}
		if err := f.Close(); err != nil {
			t.Fatal(err)
		}
		if <-r.order != "write" || <-r.order != "close" {
			t.Fatal("закрытие TUN раньше последней доставки")
		}
	})
}
