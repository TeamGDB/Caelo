package main

import (
	"encoding/json"
	"errors"
	"net"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/ipc"
	"github.com/TeamGDB/Caelo/core/internal/split"
	"github.com/TeamGDB/Caelo/core/internal/systunnel"
)

// У Decky нет прав на изменение сети. Привилегированная служба принимает
// только команды уже существующего протокола Caelo.
type deckService struct{ socket string }

func (d deckService) call(action, config string, p *split.Policy) (systunnel.Status, error) {
	var status systunnel.Status
	conn, err := net.DialTimeout("unix", d.socket, 2*time.Second)
	if err != nil {
		return status, err
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(45 * time.Second))
	if err = json.NewEncoder(conn).Encode(ipc.Request{Command: action, ProtocolVersion: ipc.ProtocolVersion, Config: config, Split: p}); err != nil {
		return status, err
	}
	var v ipc.Response
	if err = json.NewDecoder(conn).Decode(&v); err != nil || !v.OK {
		return status, errors.New("service")
	}
	return systunnel.Status{Up: v.Up, Endpoint: v.Endpoint, Interface: v.Interface, Protocol: v.Protocol, Split: v.Split, SinceUnix: v.SinceUnix, HandshakeUnix: v.HandshakeUnix, LatencyMs: v.LatencyMs}, nil
}

func (d deckService) StartWithPolicy(raw string, p *split.Policy) (*systunnel.Status, error) {
	cmd := ipc.CommandConnect
	if p != nil {
		cmd = ipc.CommandConnectSplit
	}
	status, err := d.call(cmd, raw, p)
	return &status, err
}

func (d deckService) Stop() error { _, err := d.call(ipc.CommandDisconnect, "", nil); return err }

func (d deckService) Status() systunnel.Status { v, _ := d.call(ipc.CommandStatus, "", nil); return v }
