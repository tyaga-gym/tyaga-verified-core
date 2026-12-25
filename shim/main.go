package main

import (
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
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

const (
	maxBodyBytes         = 64 * 1024
	defaultWorkerTimeout = time.Second
	workerWaitDelay      = 100 * time.Millisecond
	workerEngine         = "rust-v1"
	workerEngineV2       = "rust-v2"
	defaultPort          = "8788"
)

type Server struct {
	workerBin     string
	workerSha256  string
	workerTimeout time.Duration
	pool          *workerPool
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
	poolSize, err := parsePoolSize(os.Getenv("VERIFIER_WORKERS"))
	if err != nil {
		return nil, err
	}
	return NewServerWithPoolSize(workerBin, poolSize)
}

func NewServerWithPoolSize(workerBin string, poolSize int) (*Server, error) {
	if poolSize < 1 || poolSize > maxPoolWorkers {
		return nil, fmt.Errorf("poolSize must be in [1..%d], got %d", maxPoolWorkers, poolSize)
	}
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
		pool:          newWorkerPool(absBin, poolSize),
	}, nil
}

func (s *Server) Close() {
	if s.pool != nil {
		s.pool.Close()
	}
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
	var parsed VerifyResponse
	err := s.pool.Execute(ctx, req.EncodeWireV1(), maxWorkerV1StdoutBytes, func(line string) error {
		resp, parseErr := ParseWireV1Response(line, workerEngine)
		if parseErr != nil {
			return parseErr
		}
		parsed = resp
		return nil
	})
	if err != nil {
		return VerifyResponse{}, err
	}
	return parsed, nil
}

func (s *Server) runWorkerV2(ctx context.Context, req VerifyV2Request) (VerifyV2Response, error) {
	var parsed VerifyV2Response
	err := s.pool.Execute(ctx, req.EncodeWireV2(), maxWorkerV2StdoutBytes, func(line string) error {
		resp, parseErr := ParseWireV2Response(line, workerEngineV2)
		if parseErr != nil {
			return parseErr
		}
		parsed = resp
		return nil
	})
	if err != nil {
		return VerifyV2Response{}, err
	}
	return parsed, nil
}

func decodeJSONObject[T any](r io.Reader) (T, error) {
	var zero T
	var req *T
	dec := json.NewDecoder(r)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		return zero, err
	}
	if req == nil {
		return zero, errors.New("request body must be a JSON object")
	}
	var trailing any
	if err := dec.Decode(&trailing); err != io.EOF {
		return zero, errors.New("trailing data after JSON payload")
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
		stats := s.pool.Stats()
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":           true,
			"engine":       workerEngine,
			"protocols":    []string{"v1", "v2"},
			"binarySha256": s.workerSha256,
			"poolSize":     stats.PoolSize,
			"workerSpawns": stats.WorkerSpawns,
		})
	})
	mux.HandleFunc("POST /v1/verify", func(w http.ResponseWriter, r *http.Request) {
		limited := http.MaxBytesReader(w, r.Body, maxBodyBytes)
		defer limited.Close()
		req, err := decodeJSONObject[VerifyRequest](limited)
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
	mux.HandleFunc("POST /v2/verify", func(w http.ResponseWriter, r *http.Request) {
		limited := http.MaxBytesReader(w, r.Body, maxBodyBytes)
		defer limited.Close()
		req, err := decodeJSONObject[VerifyV2Request](limited)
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
		resp, err := s.runWorkerV2(ctx, req)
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
	defer srv.Close()

	httpSrv := &http.Server{
		Addr:              ":" + port,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 3 * time.Second,
		ReadTimeout:       5 * time.Second,
		WriteTimeout:      5 * time.Second,
		IdleTimeout:       30 * time.Second,
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT)
	go func() {
		<-sigCh
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = httpSrv.Shutdown(ctx)
		srv.Close()
	}()

	stats := srv.pool.Stats()
	logJSON(map[string]any{
		"level":        "info",
		"event":        "shim_start",
		"addr":         httpSrv.Addr,
		"engine":       workerEngine,
		"protocols":    []string{"v1", "v2"},
		"poolSize":     stats.PoolSize,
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
