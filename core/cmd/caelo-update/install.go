//go:build linux

package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// Записываем только заранее известные файлы программы. Конфигурация VPN,
// ключи, настройки пользователя и правила маршрутизации в список не входят.
type target struct {
	root      *os.Root
	name, src string
	mode      os.FileMode
}
type installation struct {
	private *os.Root
	targets []target
	restart func() error
	healthy func(identity) bool
}

func layout(id identity, private, plugins *os.Root) []target {
	files := []target{{private, "caelo-update", "caelo-update", 0755}}
	// Ранние установки не содержат локального скрипта удаления.
	if private != nil {
		if info, err := private.Lstat("uninstall.sh"); err == nil && info.Mode().IsRegular() {
			files = append(files, target{private, "uninstall.sh", "uninstall.sh", 0755})
		}
	}
	if id.Platform == router {
		// Старые установки могут работать только через SSH.
		if private == nil {
			files = append(files, target{private, "caelo-lan", "caelo-lan", 0755})
		} else if info, err := private.Lstat("caelo-lan"); err == nil && info.Mode().IsRegular() {
			files = append(files, target{private, "caelo-lan", "caelo-lan", 0755})
		}
		return append(files, target{private, "caelo-agent", "caelo-agent", 0755}, target{private, "gateway", "gateway", 0755})
	}
	files = append(files, target{private, "caelo-service", "caelo-service", 0755})
	for _, p := range []string{"bin/caelo-agent", "plugin.json", "main.py", "package.json", "dist/index.js", "LICENSE", "ATTRIBUTION.md"} {
		mode := os.FileMode(0644)
		if strings.HasPrefix(p, "bin/") {
			mode = 0755
		}
		files = append(files, target{plugins, p, "Caelo/" + p, mode})
	}
	return files
}

func write(root *os.Root, name string, b []byte, mode os.FileMode) error {
	tmp := name + ".partial"
	_ = root.Remove(tmp)
	f, err := root.OpenFile(tmp, os.O_CREATE|os.O_EXCL|os.O_WRONLY, mode)
	if err != nil {
		return err
	}
	defer root.Remove(tmp)
	_, err = f.Write(b)
	if err == nil {
		err = f.Chmod(mode)
	}
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return root.Rename(tmp, name)
}

func (i installation) cleanup() {
	for _, t := range i.targets {
		_ = t.root.Remove(t.name + ".prev")
		_ = t.root.Remove(t.name + ".next")
	}
}

func (i installation) recover() error {
	b, err := i.private.ReadFile("pending.json")
	if errors.Is(err, os.ErrNotExist) {
		i.cleanup()
		return nil
	}
	if err != nil {
		return err
	}
	for _, t := range i.targets {
		if _, err := t.root.Lstat(t.name + ".prev"); err == nil {
			if err = t.root.Rename(t.name+".prev", t.name); err != nil {
				return err
			}
		} else if !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	if err = write(i.private, "rejected.json", b, 0600); err != nil {
		return err
	}
	if err = i.private.Remove("pending.json"); err != nil {
		return err
	}
	i.cleanup()
	return i.restart()
}

func (i installation) apply(id identity, files map[string][]byte, idle func() bool) error {
	if _, err := i.private.Stat("pending.json"); !errors.Is(err, os.ErrNotExist) {
		return invalid
	}
	i.cleanup()
	for _, t := range i.targets {
		info, err := t.root.Lstat(t.name)
		if err != nil || !info.Mode().IsRegular() || len(files[t.src]) == 0 {
			i.cleanup()
			return invalid
		}
		if err = write(t.root, t.name+".next", files[t.src], t.mode); err != nil {
			i.cleanup()
			return err
		}
	}
	if !idle() {
		i.cleanup()
		return errBusy
	}
	marker, _ := json.Marshal(id)
	if err := write(i.private, "pending.json", marker, 0600); err != nil {
		i.cleanup()
		return err
	}
	// В случае потери питания служба на следующем старте видит pending.json.
	for _, t := range i.targets {
		if err := t.root.Link(t.name, t.name+".prev"); err != nil {
			return errors.Join(err, i.recover())
		}
		if err := t.root.Rename(t.name+".next", t.name); err != nil {
			return errors.Join(err, i.recover())
		}
		dir, err := t.root.Open(filepath.Dir(t.name))
		if err == nil {
			_ = dir.Sync()
			dir.Close()
		}
	}
	if err := i.restart(); err != nil || !i.healthy(id) {
		return errors.Join(invalid, i.recover())
	}
	if err := i.private.Remove("pending.json"); err != nil {
		return errors.Join(err, i.recover())
	}
	i.cleanup()
	_ = i.private.Remove("rejected.json")
	return nil
}
