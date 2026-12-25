package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

const (
	maxWorkerV1StdoutBytes = 4096
	maxWorkerV2StdoutBytes = 16384
	maxWorkerStderrBytes   = 4096
	maxPoolWorkers         = 32
	stderrSyncWindow       = 100 * time.Microsecond
	stderrDrainGrace       = 20 * time.Millisecond
)

type PoolStats struct {
	PoolSize     int   `json:"poolSize"`
	WorkerSpawns int64 `json:"workerSpawns"`
}

func defaultPoolSize() int {
	n := runtime.GOMAXPROCS(0)
	if n < 1 {
		n = 1
	}
	if n > 4 {
		n = 4
	}
	return n
}

func parsePoolSize(raw string) (int, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return defaultPoolSize(), nil
	}
	n, err := strconv.Atoi(trimmed)
	if err != nil || n < 1 || n > maxPoolWorkers {
		return 0, fmt.Errorf("VERIFIER_WORKERS must be an integer in [1..%d], got %q", maxPoolWorkers, raw)
	}
	return n, nil
}

type workerPool struct {
	workerBin string
	poolSize  int

	sem    chan struct{}
	spawns atomic.Int64

	mu       sync.Mutex
	closed   bool
	idle     []*workerProc
	inFlight map[*workerProc]struct{}
	wg       sync.WaitGroup
}

func newWorkerPool(workerBin string, poolSize int) *workerPool {
	return &workerPool{
		workerBin: workerBin,
		poolSize:  poolSize,
		sem:       make(chan struct{}, poolSize),
		inFlight:  make(map[*workerProc]struct{}),
	}
}

func (p *workerPool) Stats() PoolStats {
	return PoolStats{
		PoolSize:     p.poolSize,
		WorkerSpawns: p.spawns.Load(),
	}
}

func (p *workerPool) Close() {
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		return
	}
	p.closed = true
	idle := p.idle
	p.idle = nil
	inFlight := make([]*workerProc, 0, len(p.inFlight))
	for w := range p.inFlight {
		inFlight = append(inFlight, w)
	}
	p.mu.Unlock()

	for _, w := range inFlight {
		w.kill()
	}
	for _, w := range idle {
		w.killAndWait()
	}
	p.wg.Wait()
}

func (p *workerPool) checkout() (*workerProc, bool, error) {
	for {
		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			return nil, false, errors.New("verifier worker pool is closed")
		}
		if len(p.idle) > 0 {
			w := p.idle[len(p.idle)-1]
			p.idle = p.idle[:len(p.idle)-1]
			if w.isDead() {
				p.mu.Unlock()
				w.killAndWait()
				continue
			}
			p.inFlight[w] = struct{}{}
			p.wg.Add(1)
			p.mu.Unlock()
			return w, true, nil
		}
		p.mu.Unlock()

		w, err := startWorkerProc(p.workerBin)
		if err != nil {
			return nil, false, err
		}
		p.spawns.Add(1)

		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			w.killAndWait()
			return nil, false, errors.New("verifier worker pool is closed")
		}
		p.inFlight[w] = struct{}{}
		p.wg.Add(1)
		p.mu.Unlock()
		return w, false, nil
	}
}

func (p *workerPool) release(w *workerProc, reusable bool) {
	p.mu.Lock()
	delete(p.inFlight, w)
	keep := reusable && !p.closed && !w.isDead()
	if keep {
		p.idle = append(p.idle, w)
	}
	p.mu.Unlock()

	if !keep {
		w.killAndWait()
	}
	p.wg.Done()
}

// Execute runs a single request/response exchange on a pooled worker and invokes parseFn
// before deciding whether the worker may be returned to the pool.
func (p *workerPool) Execute(
	ctx context.Context,
	wireReq string,
	maxStdoutBytes int,
	parseFn func(line string) error,
) error {
	select {
	case p.sem <- struct{}{}:
	case <-ctx.Done():
		return fmt.Errorf("verifier worker pool acquire canceled: %w", ctx.Err())
	}
	defer func() { <-p.sem }()

	for attempt := 0; attempt < 2; attempt++ {
		w, reused, err := p.checkout()
		if err != nil {
			return err
		}

		line, alive, cleanIdleEOF, rtErr := w.roundTrip(ctx, wireReq, maxStdoutBytes)
		if rtErr != nil {
			p.release(w, false)
			if reused && cleanIdleEOF && attempt == 0 && ctx.Err() == nil {
				continue
			}
			return rtErr
		}

		if err := parseFn(line); err != nil {
			p.release(w, false)
			return err
		}

		p.release(w, alive)
		return nil
	}
	return errors.New("verifier worker unavailable after idle recycle")
}

type workerProc struct {
	cmd     *exec.Cmd
	stdinW  *os.File
	stdoutR *os.File
	stderrR *os.File

	stdoutPending []byte

	stderrMu       sync.Mutex
	stderrData     bytes.Buffer
	stderrOverflow bool
	stderrClosed   bool
	stderrWaiters  []chan struct{}
	stderrDone     chan struct{}
	stderrStarted  chan struct{}

	waitDone chan struct{}
	waitErr  error

	killOnce sync.Once
	killing  atomic.Bool
}

func startWorkerProc(workerBin string) (*workerProc, error) {
	stdinR, stdinW, err := os.Pipe()
	if err != nil {
		return nil, fmt.Errorf("create stdin pipe: %w", err)
	}
	stdoutR, stdoutW, err := os.Pipe()
	if err != nil {
		_ = stdinR.Close()
		_ = stdinW.Close()
		return nil, fmt.Errorf("create stdout pipe: %w", err)
	}
	stderrR, stderrW, err := os.Pipe()
	if err != nil {
		_ = stdinR.Close()
		_ = stdinW.Close()
		_ = stdoutR.Close()
		_ = stdoutW.Close()
		return nil, fmt.Errorf("create stderr pipe: %w", err)
	}

	cmd := exec.Command(workerBin, "--daemon")
	cmd.Stdin = stdinR
	cmd.Stdout = stdoutW
	cmd.Stderr = stderrW
	cmd.WaitDelay = workerWaitDelay
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}

	startErr := cmd.Start()
	_ = stdinR.Close()
	_ = stdoutW.Close()
	_ = stderrW.Close()
	if startErr != nil {
		_ = stdinW.Close()
		_ = stdoutR.Close()
		_ = stderrR.Close()
		return nil, fmt.Errorf("start verifier worker: %w", startErr)
	}

	w := &workerProc{
		cmd:           cmd,
		stdinW:        stdinW,
		stdoutR:       stdoutR,
		stderrR:       stderrR,
		stderrDone:    make(chan struct{}),
		stderrStarted: make(chan struct{}),
		waitDone:      make(chan struct{}),
	}

	go func() {
		w.waitErr = w.cmd.Wait()
		close(w.waitDone)
	}()
	go w.drainStderrLoop()
	<-w.stderrStarted

	return w, nil
}

func (w *workerProc) isDead() bool {
	select {
	case <-w.waitDone:
		return true
	default:
		return false
	}
}

func (w *workerProc) kill() {
	w.killOnce.Do(func() {
		w.killing.Store(true)
		if w.cmd.Process != nil {
			_ = syscall.Kill(-w.cmd.Process.Pid, syscall.SIGKILL)
			_ = w.cmd.Process.Kill()
		}
		_ = w.stdinW.SetWriteDeadline(time.Now())
		_ = w.stdoutR.SetReadDeadline(time.Now())
	})
}

func (w *workerProc) killAndWait() {
	w.kill()
	<-w.waitDone
	select {
	case <-w.stderrDone:
	case <-time.After(workerWaitDelay):
		_ = w.stderrR.SetReadDeadline(time.Now())
		<-w.stderrDone
	}
	_ = w.stdinW.Close()
	_ = w.stdoutR.Close()
	_ = w.stderrR.Close()
}

func (w *workerProc) appendStderr(p []byte) bool {
	overflowTriggered := false
	w.stderrMu.Lock()
	if w.stderrData.Len() < maxWorkerStderrBytes {
		remain := maxWorkerStderrBytes - w.stderrData.Len()
		if len(p) > remain {
			w.stderrData.Write(p[:remain])
			if !w.stderrOverflow {
				w.stderrOverflow = true
				overflowTriggered = true
			}
		} else {
			w.stderrData.Write(p)
		}
	} else if !w.stderrOverflow {
		w.stderrOverflow = true
		overflowTriggered = true
	}
	w.stderrMu.Unlock()
	return overflowTriggered
}

func (w *workerProc) notifyStderrDrained() {
	w.stderrMu.Lock()
	waiters := w.stderrWaiters
	w.stderrWaiters = nil
	w.stderrMu.Unlock()
	for _, ch := range waiters {
		close(ch)
	}
}

func (w *workerProc) isStderrOverflow() bool {
	w.stderrMu.Lock()
	defer w.stderrMu.Unlock()
	return w.stderrOverflow
}

func (w *workerProc) stderrSnippet() string {
	w.stderrMu.Lock()
	defer w.stderrMu.Unlock()
	return strings.TrimSpace(w.stderrData.String())
}

func (w *workerProc) drainStderrLoop() {
	defer close(w.stderrDone)
	close(w.stderrStarted)
	buf := make([]byte, 4096)
	for {
		n, err := w.stderrR.Read(buf)
		if n > 0 {
			if w.appendStderr(buf[:n]) {
				w.kill()
			}
			if !w.killing.Load() {
				_ = w.stderrR.SetReadDeadline(time.Now().Add(stderrDrainGrace))
			}
		}
		if err != nil {
			if errors.Is(err, os.ErrDeadlineExceeded) {
				if w.killing.Load() {
					w.stderrMu.Lock()
					w.stderrClosed = true
					w.stderrMu.Unlock()
					w.notifyStderrDrained()
					return
				}
				_ = w.stderrR.SetReadDeadline(time.Time{})
				w.notifyStderrDrained()
				continue
			}
			w.stderrMu.Lock()
			w.stderrClosed = true
			w.stderrMu.Unlock()
			w.notifyStderrDrained()
			return
		}
	}
}

func (w *workerProc) syncStderrOverflow() bool {
	w.stderrMu.Lock()
	if w.stderrOverflow {
		w.stderrMu.Unlock()
		return true
	}
	if w.stderrClosed {
		ov := w.stderrOverflow
		w.stderrMu.Unlock()
		return ov
	}
	ch := make(chan struct{})
	w.stderrWaiters = append(w.stderrWaiters, ch)
	w.stderrMu.Unlock()

	_ = w.stderrR.SetReadDeadline(time.Now().Add(stderrSyncWindow))
	select {
	case <-ch:
	case <-w.stderrDone:
	}
	return w.isStderrOverflow()
}

func (w *workerProc) readBoundedLine(maxBytes int) (string, bool, error) {
	var line []byte
	buf := make([]byte, 4096)
	for {
		if len(w.stdoutPending) > 0 {
			if idx := bytes.IndexByte(w.stdoutPending, '\n'); idx >= 0 {
				take := idx + 1
				if len(line)+take > maxBytes {
					return "", true, nil
				}
				line = append(line, w.stdoutPending[:take]...)
				w.stdoutPending = append(w.stdoutPending[:0], w.stdoutPending[take:]...)
				return string(line), false, nil
			}
			if len(line)+len(w.stdoutPending) > maxBytes {
				return "", true, nil
			}
			line = append(line, w.stdoutPending...)
			w.stdoutPending = w.stdoutPending[:0]
		}

		n, err := w.stdoutR.Read(buf)
		if n > 0 {
			w.stdoutPending = append(w.stdoutPending, buf[:n]...)
			if idx := bytes.IndexByte(w.stdoutPending, '\n'); idx >= 0 {
				take := idx + 1
				if len(line)+take > maxBytes {
					return "", true, nil
				}
				line = append(line, w.stdoutPending[:take]...)
				w.stdoutPending = append(w.stdoutPending[:0], w.stdoutPending[take:]...)
				return string(line), false, nil
			}
			if len(line)+len(w.stdoutPending) > maxBytes {
				return "", true, nil
			}
		}
		if err != nil {
			if errors.Is(err, io.EOF) && len(line) > 0 {
				return string(line), false, nil
			}
			return "", false, err
		}
	}
}

func (w *workerProc) checkExtraStdout(lineLen, maxBytes int) (overflow bool, hasExtra bool) {
	if len(w.stdoutPending) == 0 {
		return false, false
	}
	total := lineLen + len(w.stdoutPending)
	w.stdoutPending = w.stdoutPending[:0]
	if total > maxBytes {
		return true, true
	}
	// Drain briefly to detect stdout overflow following a valid first line.
	_ = w.stdoutR.SetReadDeadline(time.Now().Add(stderrDrainGrace))
	defer func() { _ = w.stdoutR.SetReadDeadline(time.Time{}) }()
	buf := make([]byte, 4096)
	for total <= maxBytes {
		n, err := w.stdoutR.Read(buf)
		total += n
		if total > maxBytes {
			return true, true
		}
		if err != nil {
			break
		}
	}
	return total > maxBytes, true
}

func (w *workerProc) formatFailure(stage string, opErr error, timedOut bool) (bool, error) {
	if timedOut {
		w.kill()
	} else {
		// Give an already-exiting child a brief window to finish writing stderr and exit cleanly.
		select {
		case <-w.waitDone:
		case <-time.After(workerWaitDelay):
			w.kill()
		}
	}
	<-w.waitDone
	select {
	case <-w.stderrDone:
	case <-time.After(workerWaitDelay):
		_ = w.stderrR.SetReadDeadline(time.Now())
		<-w.stderrDone
	}

	if w.isStderrOverflow() {
		return false, fmt.Errorf("verifier worker stderr exceeded %d bytes", maxWorkerStderrBytes)
	}
	stderrText := w.stderrSnippet()
	if w.waitErr != nil {
		return false, fmt.Errorf("verifier worker failed: %w (stderr=%s)", w.waitErr, stderrText)
	}
	cleanIdleEOF := !timedOut && stderrText == ""
	return cleanIdleEOF, fmt.Errorf("verifier worker %s failed: %w (stderr=%s)", stage, opErr, stderrText)
}

func (w *workerProc) roundTrip(
	ctx context.Context,
	wireReq string,
	maxStdoutBytes int,
) (line string, alive bool, cleanIdleEOF bool, err error) {
	var timedOut atomic.Bool
	cancelDone := make(chan struct{})
	stopCancel := context.AfterFunc(ctx, func() {
		defer close(cancelDone)
		timedOut.Store(true)
		w.kill()
	})
	cancelTriggered := func() bool {
		if stopCancel() {
			return false
		}
		<-cancelDone
		return true
	}

	if _, writeErr := io.WriteString(w.stdinW, wireReq); writeErr != nil {
		isTimeout := cancelTriggered() || timedOut.Load()
		cleanEOF, formatted := w.formatFailure("write stdin", writeErr, isTimeout)
		return "", false, cleanEOF, formatted
	}

	line, stdoutOverflow, readErr := w.readBoundedLine(maxStdoutBytes)
	if stdoutOverflow {
		_ = cancelTriggered()
		w.kill()
		return "", false, false, fmt.Errorf("verifier worker stdout exceeded %d bytes", maxStdoutBytes)
	}
	if readErr != nil {
		isTimeout := cancelTriggered() || timedOut.Load()
		cleanEOF, formatted := w.formatFailure("read stdout", readErr, isTimeout)
		return "", false, cleanEOF, formatted
	}

	if extraOverflow, hasExtra := w.checkExtraStdout(len(line), maxStdoutBytes); extraOverflow {
		_ = cancelTriggered()
		w.kill()
		return "", false, false, fmt.Errorf("verifier worker stdout exceeded %d bytes", maxStdoutBytes)
	} else if hasExtra {
		_ = cancelTriggered()
		w.kill()
		return "", false, false, errors.New("verifier worker emitted unexpected extra stdout")
	}

	if cancelTriggered() || timedOut.Load() || ctx.Err() != nil {
		_, formatted := w.formatFailure("timeout", ctx.Err(), true)
		return "", false, false, formatted
	}

	// If the worker already exited (e.g. one-shot test script), drain stderr to EOF and check exit status.
	select {
	case <-w.waitDone:
		<-w.stderrDone
		if w.isStderrOverflow() {
			return "", false, false, fmt.Errorf("verifier worker stderr exceeded %d bytes", maxWorkerStderrBytes)
		}
		if w.waitErr != nil {
			return "", false, false, fmt.Errorf("verifier worker failed: %w (stderr=%s)", w.waitErr, w.stderrSnippet())
		}
		return line, false, false, nil
	default:
	}

	if w.syncStderrOverflow() {
		w.kill()
		return "", false, false, fmt.Errorf("verifier worker stderr exceeded %d bytes", maxWorkerStderrBytes)
	}

	return line, !w.isDead(), false, nil
}
