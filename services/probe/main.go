package main

import (
	"encoding/json"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"time"
)

const maxRequestBodyBytes = 4 * 1024

type probeRequest struct {
	URL string `json:"url"`
}

func newServerHandler(auth *Authenticator, limiter *RateLimiter, prober *Prober) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	})

	mux.HandleFunc("POST /probe", func(w http.ResponseWriter, r *http.Request) {
		if !limiter.Allow(r.RemoteAddr) {
			writeJSON(w, http.StatusTooManyRequests, map[string]any{"error": "Rate limit exceeded."})
			return
		}

		r.Body = http.MaxBytesReader(w, r.Body, maxRequestBodyBytes)
		rawBody, err := io.ReadAll(r.Body)
		if err != nil {
			writeJSON(w, http.StatusRequestEntityTooLarge, map[string]any{"error": "Request body too large or unreadable."})
			return
		}

		if err := auth.Verify(r, rawBody); err != nil {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "Unauthorized."})
			return
		}

		var payload probeRequest
		if err := json.Unmarshal(rawBody, &payload); err != nil || strings.TrimSpace(payload.URL) == "" {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "Valid url field is required."})
			return
		}

		result := prober.Probe(r.Context(), payload.URL)
		writeJSON(w, http.StatusOK, result)
	})

	return mux
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func main() {
	secret := os.Getenv("PROBE_SHARED_SECRET")
	if len(secret) < 32 {
		log.Fatal("PROBE_SHARED_SECRET must be set to at least 32 characters")
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	auth := NewAuthenticator(secret)
	limiter := NewRateLimiter(60, time.Minute)
	prober := NewProber()

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           newServerHandler(auth, limiter, prober),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       30 * time.Second,
	}

	log.Printf("Flixora probe service listening on :%s", port)
	log.Fatal(srv.ListenAndServe())
}
