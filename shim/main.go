package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"strings"
	"time"
)

const (
	maxBodyBytes   = 64 * 1024
	workerTimeout  = 200 * time.Millisecond
	defaultPort    = "8788"
)

type Server struct {
	rattleBin    string
	rattleSha256 string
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

func NewServer(rattleBin string) (*Server, error) {
	if rattleBin == "" {
		return &Server{}, nil
	}
	digest, err := computeFileSHA256(rattleBin)
	if err != nil {
		return nil, fmt.Errorf("hash RATTLE_BIN %q: %w", rattleBin, err)
	}
	return &Server{rattleBin: rattleBin, rattleSha256: digest}, nil
}

func (s *Server) runRattle(ctx context.Context, req VerifyRequest) (VerifyResponse, error) {
	cmd := exec.CommandContext(ctx, s.rattleBin)
	cmd.Stdin = strings.NewReader(req.EncodeWireV1())
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return VerifyResponse{}, fmt.Errorf("rattle worker failed: %w (stderr=%s)", err, strings.TrimSpace(stderr.String()))
	}
	return ParseWireV1Response(stdout.String(), "rattle-v1")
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
		mode := "go-reference-fallback"
		if s.rattleBin != "" {
			mode = "rattle-v1"
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":           true,
			"engine":       mode,
			"binarySha256": s.rattleSha256,
		})
	})
	mux.HandleFunc("POST /v1/verify", func(w http.ResponseWriter, r *http.Request) {
		limited := http.MaxBytesReader(w, r.Body, maxBodyBytes)
		defer limited.Close()
		var req VerifyRequest
		dec := json.NewDecoder(limited)
		dec.DisallowUnknownFields()
		if err := dec.Decode(&req); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json payload"})
			return
		}
		if err := req.Validate(); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		var resp VerifyResponse
		if s.rattleBin != "" {
			ctx, cancel := context.WithTimeout(r.Context(), workerTimeout)
			defer cancel()
			out, err := s.runRattle(ctx, req)
			if err != nil {
				log.Printf(`{"level":"error","event":"rattle_worker_error","err":%q}`, err.Error())
				writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "rattle worker unavailable"})
				return
			}
			resp = out
			w.Header().Set("X-Rattle-Binary-Sha256", s.rattleSha256)
		} else {
			resp = ReferenceVerify(req)
		}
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
		client := http.Client{Timeout: 1500 * time.Millisecond}
		res, err := client.Get("http://127.0.0.1:" + port + "/healthz")
		if err != nil || res.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		os.Exit(0)
	}

	srv, err := NewServer(os.Getenv("RATTLE_BIN"))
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
	log.Printf(`{"level":"info","event":"shim_start","addr":%q,"rattleEnabled":%t}`, httpSrv.Addr, srv.rattleBin != "")
	if err := httpSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatalf("listen: %v", err)
	}
}
