package awg

import "github.com/amnezia-vpn/amneziawg-go/v3/device"

// CloseNetstack останавливает приём от пиров до закрытия каналов netstack.
// Обычный Close сначала закрывает TUN, пока последний пакет TCP ещё может
// приводить к WriteNotify в обработчике входящих пакетов.
func CloseNetstack(dev *device.Device) {
	_ = dev.Down()
	dev.Close()
}
