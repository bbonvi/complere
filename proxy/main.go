// Minimal HTTP proxy daemon with Unix socket IPC for keep-alive benchmarking.
// POC only - not production ready.
package main

import (
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

const socketPath = "/tmp/complere-proxy.sock"

// Request from Lua client
type Request struct {
	Method  string            `json:"method"`
	URL     string            `json:"url"`
	Headers map[string]string `json:"headers,omitempty"`
	Body    string            `json:"body,omitempty"`
}

// Response to Lua client
type Response struct {
	Status int    `json:"status"`
	Body   string `json:"body"`
	Error  string `json:"error,omitempty"`
}

var httpClient *http.Client

func main() {
	log.SetFlags(log.Ltime | log.Lmicroseconds)
	log.Println("starting complere-proxy daemon")

	// Remove stale socket
	os.Remove(socketPath)

	// Configure HTTP client with keep-alive
	transport := &http.Transport{
		MaxIdleConns:        10,
		MaxIdleConnsPerHost: 2,
		IdleConnTimeout:     90 * time.Second,
		ForceAttemptHTTP2:   true,
		DisableKeepAlives:   false,
	}
	httpClient = &http.Client{
		Transport: transport,
		Timeout:   30 * time.Second,
	}

	// Listen on Unix socket
	listener, err := net.Listen("unix", socketPath)
	if err != nil {
		log.Fatalf("failed to listen: %v", err)
	}
	defer listener.Close()
	defer os.Remove(socketPath)

	log.Printf("listening on %s", socketPath)

	// Handle shutdown gracefully
	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		log.Println("shutting down")
		listener.Close()
		os.Exit(0)
	}()

	// Accept connections
	for {
		conn, err := listener.Accept()
		if err != nil {
			// Check if listener was closed (shutdown)
			if opErr, ok := err.(*net.OpError); ok && opErr.Err.Error() == "use of closed network connection" {
				return
			}
			log.Printf("accept error: %v", err)
			continue
		}
		log.Println("client connected")
		go handleConnection(conn)
	}
}

func handleConnection(conn net.Conn) {
	defer conn.Close()
	defer log.Println("client disconnected")

	for {
		// Read length-prefixed message (4-byte big-endian)
		var length uint32
		if err := binary.Read(conn, binary.BigEndian, &length); err != nil {
			if err != io.EOF {
				log.Printf("read length error: %v", err)
			}
			return
		}

		// Sanity check
		if length > 10*1024*1024 {
			log.Printf("message too large: %d bytes", length)
			return
		}

		// Read payload
		payload := make([]byte, length)
		if _, err := io.ReadFull(conn, payload); err != nil {
			log.Printf("read payload error: %v", err)
			return
		}

		// Parse request
		var req Request
		if err := json.Unmarshal(payload, &req); err != nil {
			sendResponse(conn, Response{Status: 0, Error: fmt.Sprintf("json parse error: %v", err)})
			continue
		}

		log.Printf("request: %s %s", req.Method, req.URL)

		// Execute HTTP request
		resp := executeRequest(req)
		sendResponse(conn, resp)
	}
}

func executeRequest(req Request) Response {
	t0 := time.Now()

	httpReq, err := http.NewRequest(req.Method, req.URL, nil)
	if err != nil {
		return Response{Status: 0, Error: fmt.Sprintf("create request error: %v", err)}
	}

	// Set headers
	for k, v := range req.Headers {
		httpReq.Header.Set(k, v)
	}

	httpResp, err := httpClient.Do(httpReq)
	if err != nil {
		return Response{Status: 0, Error: fmt.Sprintf("http error: %v", err)}
	}
	defer httpResp.Body.Close()

	body, err := io.ReadAll(httpResp.Body)
	if err != nil {
		return Response{Status: 0, Error: fmt.Sprintf("read body error: %v", err)}
	}

	elapsed := time.Since(t0)
	log.Printf("response: %d (%s)", httpResp.StatusCode, elapsed)

	return Response{
		Status: httpResp.StatusCode,
		Body:   string(body),
	}
}

func sendResponse(conn net.Conn, resp Response) {
	payload, err := json.Marshal(resp)
	if err != nil {
		log.Printf("marshal error: %v", err)
		return
	}

	// Write length prefix
	length := uint32(len(payload))
	if err := binary.Write(conn, binary.BigEndian, length); err != nil {
		log.Printf("write length error: %v", err)
		return
	}

	// Write payload
	if _, err := conn.Write(payload); err != nil {
		log.Printf("write payload error: %v", err)
		return
	}
}
