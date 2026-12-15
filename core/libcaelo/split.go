package main

import "C"

import (
	"encoding/json"
	"os"

	"github.com/TeamGDB/Caelo/core/internal/split"
)

// Called in the app on its private, bounded spool file. The privileged
// service has no file-import operation.
//
//export caelo_split_import
func caelo_split_import(path *C.char) *C.char {
	f, err := os.Open(C.GoString(path))
	if err != nil {
		return failure(split.ErrList)
	}
	defer f.Close()
	if stat, err := f.Stat(); err != nil || !stat.Mode().IsRegular() || stat.Size() > split.MaxBytes {
		return failure(split.ErrLimit)
	}
	prefixes, err := split.Import(f)
	if err != nil {
		return failure(err)
	}
	return marshal(map[string]any{"ok": true, "prefixes": prefixes})
}

//export caelo_split_routes
func caelo_split_routes(payload *C.char) *C.char {
	var request struct {
		split.Network
		Policy split.Policy `json:"policy"`
	}
	if json.Unmarshal([]byte(C.GoString(payload)), &request) != nil {
		return failure(split.ErrRoutes)
	}
	plan, err := request.Policy.Routes(request.Network)
	if err != nil {
		return failure(err)
	}
	return marshal(map[string]any{"ok": true, "included": plan.Included, "excluded": plan.Excluded})
}
