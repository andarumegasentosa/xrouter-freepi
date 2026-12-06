//go:build ignore

// Static HTTP liveness probe for the scratch-based xrouter-core image
// (no shell, so the check must be a self-contained binary).
// Exit 0 when GET http://127.0.0.1:$PORT/api/health answers 2xx.
package main

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"time"
)

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get("http://" + net.JoinHostPort("127.0.0.1", port) + "/api/health")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		fmt.Fprintf(os.Stderr, "GET /api/health: %s\n", resp.Status)
		os.Exit(1)
	}
}
