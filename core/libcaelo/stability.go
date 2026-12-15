package main

import "C"

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"time"

	"github.com/TeamGDB/Caelo/core/internal/diag"
	"github.com/TeamGDB/Caelo/core/internal/probe"
)

// A handle only lives while its blocking call owns a tunnel. Polling never
// holds the network operation or transfers any configuration to the UI.
type stabilityRun struct {
	cancel    context.CancelFunc
	completed atomic.Int32
}

var stabilityRuns sync.Map

//export caelo_measure_stability
func caelo_measure_stability(configText, url *C.char, timeoutMs C.int, token C.longlong) *C.char {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	job := &stabilityRun{cancel: cancel}
	if _, used := stabilityRuns.LoadOrStore(token, job); used {
		return failure(errors.New("stability probe already running"))
	}
	defer stabilityRuns.Delete(token)
	result, err := probe.RunStable(ctx, C.GoString(configText), probe.Options{
		URL:            C.GoString(url),
		Timeout:        time.Duration(timeoutMs) * time.Millisecond,
		Verbose:        diag.Verbose(),
		MeasureLatency: true,
	}, func(n int) { job.completed.Store(int32(n)) })
	if err != nil {
		return failure(err)
	}
	return success(result)
}

//export caelo_stability_progress
func caelo_stability_progress(token C.longlong, stop C.int) C.int {
	value, ok := stabilityRuns.Load(token)
	if !ok {
		return 0
	}
	job := value.(*stabilityRun)
	if stop != 0 {
		job.cancel()
	}
	return C.int(job.completed.Load())
}
