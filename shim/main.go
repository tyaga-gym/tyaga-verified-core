package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

const (
	maxBodyBytes         = 64 * 1024
	maxWorkerStdoutBytes = 4096
	maxWorkerStderrBytes = 4096
	defaultWorkerTimeout = time.Second
	workerWaitDelay      = 100 * time.Millisecond
	workerEngine         = "rust-v1"
	defaultPort          = "8788"
)

type Server struct {
	workerBin     string
	workerSha256  string
	workerTimeout time.Duration
}

type limitedBuffer struct {
	buf        bytes.Buffer
	limit      int
	overflow   bool
	onOverflow func()
}

func newLimitedBuffer(limit int, onOverflow func()) *limitedBuffer {
	return &limitedBuffer{limit: limit, onOverflow: onOverflow}
}

func (l *limitedBuffer) Write(p []byte) (int, error) {
	if l.buf.Len() < l.limit {
		remain := l.limit - l.buf.Len()
		if len(p) > remain {
			l.buf.Write(p[:remain])
			if !l.overflow {
				l.overflow = true
				if l.onOverflow != nil {
					l.onOverflow()
				}
			}
		} else {
			l.buf.Write(p)
		}
	} else if !l.overflow {
		l.overflow = true
		if l.onOverflow != nil {
			l.onOverflow()
		}
	}
	return len(p), nil
}

func computeFileSHA256(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func NewServer(workerBin string) (*Server, error) {
	if strings.TrimSpace(workerBin) == "" {
		return nil, errors.New("VERIFIER_WORKER_BIN is required")
	}
	absBin, err := filepath.Abs(workerBin)
	if err != nil {
		return nil, fmt.Errorf("resolve VERIFIER_WORKER_BIN %q: %w", workerBin, err)
	}
	info, err := os.Stat(absBin)
	if err != nil {
		return nil, fmt.Errorf("stat VERIFIER_WORKER_BIN %q: %w", absBin, err)
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("VERIFIER_WORKER_BIN %q must be a regular file", absBin)
	}
	if err := syscall.Access(absBin, 0x1); err != nil {
		return nil, fmt.Errorf("VERIFIER_WORKER_BIN %q is not executable: %w", absBin, err)
	}
	digest, err := computeFileSHA256(absBin)
	if err != nil {
		return nil, fmt.Errorf("hash VERIFIER_WORKER_BIN %q: %w", absBin, err)
	}
	return &Server{
		workerBin:     absBin,
		workerSha256:  digest,
		workerTimeout: defaultWorkerTimeout,
	}, nil
}

func logJSON(fields map[string]any) {
	line, err := json.Marshal(fields)
	if err != nil {
		log.Printf(`{"level":"error","event":"log_marshal_failed"}`)
		return
	}
	log.Print(string(line))
}

func (s *Server) effectiveTimeout() time.Duration {
	if s.workerTimeout > 0 {
		return s.workerTimeout
	}
	return defaultWorkerTimeout
}

func (s *Server) runWorker(ctx context.Context, req VerifyRequest) (VerifyResponse, error) {
	runCtx, cancel := context.WithCancel(ctx)
	defer cancel()

	cmd := exec.CommandContext(runCtx, s.workerBin)
	cmd.WaitDelay = workerWaitDelay
	cmd.Stdin = strings.NewReader(req.EncodeWireV1())
	stdout := newLimitedBuffer(maxWorkerStdoutBytes, cancel)
	stderr := newLimitedBuffer(maxWorkerStderrBytes, cancel)
	cmd.Stdout = stdout
	cmd.Stderr = stderr

	err := cmd.Run()
	if stdout.overflow {
		return VerifyResponse{}, fmt.Errorf("verifier worker stdout exceeded %d bytes", maxWorkerStdoutBytes)
	}
	if stderr.overflow {
		return VerifyResponse{}, fmt.Errorf("verifier worker stderr exceeded %d bytes", maxWorkerStderrBytes)
	}
	if err != nil {
		return VerifyResponse{}, fmt.Errorf("verifier worker failed: %w (stderr=%s)", err, strings.TrimSpace(stderr.buf.String()))
	}
	return ParseWireV1Response(stdout.buf.String(), workerEngine)
}

func decodeVerifyRequest(r io.Reader) (VerifyRequest, error) {
	var req *VerifyRequest
	dec := json.NewDecoder(r)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		return VerifyRequest{}, err
	}
	if req == nil {
		return VerifyRequest{}, errors.New("request body must be a JSON object")
	}
	var trailing any
	if err := dec.Decode(&trailing); err != io.EOF {
		return VerifyRequest{}, errors.New("trailing data after JSON payload")
	}
	return *req, nil
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":           true,
			"engine":       workerEngine,
			"binarySha256": s.workerSha256,
		})
	})
	mux.HandleFunc("POST /v1/verify", func(w http.ResponseWriter, r *http.Request) {
		limited := http.MaxBytesReader(w, r.Body, maxBodyBytes)
		defer limited.Close()
		req, err := decodeVerifyRequest(limited)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json payload"})
			return
		}
		if err := req.Validate(); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), s.effectiveTimeout())
		defer cancel()
		resp, err := s.runWorker(ctx, req)
		if err != nil {
			logJSON(map[string]any{
				"level": "error",
				"event": "verifier_worker_error",
				"err":   err.Error(),
			})
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "verifier worker unavailable"})
			return
		}
		w.Header().Set("X-Verifier-Binary-Sha256", s.workerSha256)
		w.Header().Set("X-Verifier-Engine", resp.Engine)
		writeJSON(w, http.StatusOK, resp)
	})
	return mux
}

func main() {
	healthcheck := flag.Bool("healthcheck", false, "run HTTP healthcheck against localhost")
	flag.Parse()

	port := os.Getenv("PORT")
	if port == "" {
		port = defaultPort
	}
	if *healthcheck {
		os.Exit(runHealthcheck(port))
	}

	srv, err := NewServer(os.Getenv("VERIFIER_WORKER_BIN"))
	if err != nil {
		log.Fatalf("init server: %v", err)
	}
	httpSrv := &http.Server{
		Addr:              ":" + port,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 3 * time.Second,
		ReadTimeout:       5 * time.Second,
		WriteTimeout:      5 * time.Second,
		IdleTimeout:       30 * time.Second,
	}
	logJSON(map[string]any{
		"level":        "info",
		"event":        "shim_start",
		"addr":         httpSrv.Addr,
		"engine":       workerEngine,
		"binarySha256": srv.workerSha256,
	})
	if err := httpSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatalf("listen: %v", err)
	}
}

func runHealthcheck(port string) int {
	client := http.Client{Timeout: 1500 * time.Millisecond}
	res, err := client.Get("http://127.0.0.1:" + port + "/healthz")
	if err != nil {
		return 1
	}
	_ = res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}
