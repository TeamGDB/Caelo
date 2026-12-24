// Package updateclient связывает настройки Caelo с отдельной службой обновлений.
// Клиент не может указать адрес загрузки, путь к файлу или команду установки.
package updateclient

import (
	"encoding/json"
	"net"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/version"
)

const Socket = "/var/run/caelo-update.sock"

var Build = "0"

type Status struct {
	Version   string `json:"version"`
	Enabled   bool   `json:"enabled"`
	Online    bool   `json:"online"`
	Busy      bool   `json:"busy"`
	Available string `json:"available"`
	Note      string `json:"note"`
}

func Query(action string) Status {
	offline := Status{Version: version.Version, Note: "Служба обновлений недоступна"}
	c, err := net.DialTimeout("unix", Socket, time.Second)
	if err != nil {
		return offline
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(2 * time.Second))
	var s Status
	if json.NewEncoder(c).Encode(action) != nil || json.NewDecoder(c).Decode(&s) != nil {
		return offline
	}
	return s
}
