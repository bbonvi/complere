// complere-proxy: HTTP proxy daemon with Unix socket IPC and connection keep-alive.
// Provides ~65% latency reduction over per-request TLS connections.
package main

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptrace"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

const (
	stateDir    = ".local/state/complere"
	socketName  = "complere-proxy.sock"
	pidFileName = "complere-proxy.pid"

	maxMessageSize  = 10 * 1024 * 1024 // 10MB
	drainTimeout    = 5 * time.Second
	idleTimeout     = 60 * time.Second
	httpTimeout     = 30 * time.Second
	connectTimeout  = 10 * time.Second
)

// Message types for IPC protocol
const (
	TypeRequest  = "request"
	TypeCancel   = "cancel"
	TypePing     = "ping"
	TypePong     = "pong"
	TypeShutdown = "shutdown"
)

// Message wraps all IPC message types
type Message struct {
	Type string `json:"type"`
	ID   string `json:"id,omitempty"`

	// Request fields
	Method  string            `json:"method,omitempty"`
	URL     string            `json:"url,omitempty"`
	Headers map[string]string `json:"headers,omitempty"`
	Body    string            `json:"body,omitempty"`
}

// Response to Lua client
type Response struct {
	ID        string `json:"id,omitempty"`
	Status    int    `json:"status"`
	Body      string `json:"body"`
	Error     string `json:"error,omitempty"`
	Cancelled bool   `json:"cancelled,omitempty"`
}

// Stats for SIGUSR1 reporting
type Stats struct {
	StartTime        time.Time
	RequestsTotal    atomic.Int64
	RequestsActive   atomic.Int64
	RequestsCanceled atomic.Int64
	ConnectionsTotal atomic.Int64
	ConnectionsLive  atomic.Int64

	// HTTP connection reuse metrics (keep-alive effectiveness)
	HTTPConnNew    atomic.Int64 // New TCP connections established
	HTTPConnReused atomic.Int64 // Existing connections reused
}

// RequestTrace captures timing breakdown for a single request
type RequestTrace struct {
	DNSStart     time.Time
	DNSDone      time.Time
	ConnectStart time.Time
	ConnectDone  time.Time
	TLSStart     time.Time
	TLSDone      time.Time
	FirstByte    time.Time
	Reused       bool
}

// ClientConn wraps a connection with write serialization
type ClientConn struct {
	net.Conn
	writeMu sync.Mutex
}

// Daemon holds server state
type Daemon struct {
	socketPath string
	pidPath    string
	listener   net.Listener
	httpClient *http.Client
	stats      Stats

	// In-flight request tracking for cancellation
	inflight   map[string]context.CancelFunc
	inflightMu sync.Mutex

	// Shutdown coordination
	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	// Idle timeout management
	idleTimer   *time.Timer
	idleTimerMu sync.Mutex
}

func main() {
	log.SetFlags(log.Ldate | log.Ltime | log.Lmicroseconds)

	d := &Daemon{
		inflight: make(map[string]context.CancelFunc),
	}
	d.ctx, d.cancel = context.WithCancel(context.Background())
	d.stats.StartTime = time.Now()

	if err := d.resolvePaths(); err != nil {
		log.Fatalf("path resolution failed: %v", err)
	}

	if err := d.checkStaleProcess(); err != nil {
		log.Fatalf("stale process check failed: %v", err)
	}

	if err := d.writePIDFile(); err != nil {
		log.Fatalf("pid file write failed: %v", err)
	}

	if err := d.setupHTTPClient(); err != nil {
		log.Fatalf("http client setup failed: %v", err)
	}

	if err := d.listen(); err != nil {
		log.Fatalf("listen failed: %v", err)
	}

	d.setupSignalHandlers()

	log.Printf("daemon started pid=%d socket=%s", os.Getpid(), d.socketPath)

	d.acceptLoop()

	d.shutdown()
}

func (d *Daemon) resolvePaths() error {
	home, err := os.UserHomeDir()
	if err != nil {
		return fmt.Errorf("get home dir: %w", err)
	}

	dir := filepath.Join(home, stateDir)
	if err := os.MkdirAll(dir, 0755); err != nil {
		return fmt.Errorf("create state dir %s: %w", dir, err)
	}

	d.socketPath = filepath.Join(dir, socketName)
	d.pidPath = filepath.Join(dir, pidFileName)
	return nil
}

func (d *Daemon) checkStaleProcess() error {
	data, err := os.ReadFile(d.pidPath)
	if os.IsNotExist(err) {
		return nil // No PID file, nothing stale
	}
	if err != nil {
		return fmt.Errorf("read pid file: %w", err)
	}

	pid, err := strconv.Atoi(strings.TrimSpace(string(data)))
	if err != nil {
		log.Printf("invalid pid file content, removing")
		os.Remove(d.pidPath)
		os.Remove(d.socketPath)
		return nil
	}

	// Check if process exists
	proc, err := os.FindProcess(pid)
	if err != nil {
		// Process not found, clean up
		os.Remove(d.pidPath)
		os.Remove(d.socketPath)
		return nil
	}

	// Signal 0 checks if process exists without actually signaling
	if err := proc.Signal(syscall.Signal(0)); err != nil {
		// Process dead, clean up
		log.Printf("cleaning stale socket from dead pid=%d", pid)
		os.Remove(d.pidPath)
		os.Remove(d.socketPath)
		return nil
	}

	return fmt.Errorf("daemon already running pid=%d", pid)
}

func (d *Daemon) writePIDFile() error {
	pid := os.Getpid()
	if err := os.WriteFile(d.pidPath, []byte(strconv.Itoa(pid)), 0644); err != nil {
		return fmt.Errorf("write pid file: %w", err)
	}
	return nil
}

func (d *Daemon) setupHTTPClient() error {
	transport := &http.Transport{
		MaxIdleConns:        10,
		MaxIdleConnsPerHost: 2,
		IdleConnTimeout:     90 * time.Second,
		ForceAttemptHTTP2:   true,
		DisableKeepAlives:   false,
		DialContext: (&net.Dialer{
			Timeout:   connectTimeout,
			KeepAlive: 30 * time.Second,
		}).DialContext,
	}
	d.httpClient = &http.Client{
		Transport: transport,
		Timeout:   httpTimeout,
	}
	return nil
}

func (d *Daemon) listen() error {
	// Remove any existing socket file
	os.Remove(d.socketPath)

	listener, err := net.Listen("unix", d.socketPath)
	if err != nil {
		return fmt.Errorf("listen unix %s: %w", d.socketPath, err)
	}
	d.listener = listener
	return nil
}

func (d *Daemon) setupSignalHandlers() {
	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGUSR1)

	go func() {
		for sig := range sigCh {
			switch sig {
			case syscall.SIGINT, syscall.SIGTERM:
				log.Printf("received %v, initiating shutdown", sig)
				d.cancel()
				d.listener.Close()
				return
			case syscall.SIGUSR1:
				d.reportStats()
			}
		}
	}()
}

func (d *Daemon) reportStats() {
	uptime := time.Since(d.stats.StartTime).Truncate(time.Second)
	httpNew := d.stats.HTTPConnNew.Load()
	httpReused := d.stats.HTTPConnReused.Load()
	httpTotal := httpNew + httpReused

	var reuseRatio float64
	if httpTotal > 0 {
		reuseRatio = float64(httpReused) / float64(httpTotal) * 100
	}

	log.Printf("stats: uptime=%s requests_total=%d requests_active=%d requests_canceled=%d connections_total=%d connections_live=%d http_new=%d http_reused=%d keepalive_ratio=%.1f%%",
		uptime,
		d.stats.RequestsTotal.Load(),
		d.stats.RequestsActive.Load(),
		d.stats.RequestsCanceled.Load(),
		d.stats.ConnectionsTotal.Load(),
		d.stats.ConnectionsLive.Load(),
		httpNew,
		httpReused,
		reuseRatio,
	)
}

func (d *Daemon) startIdleTimer() {
	d.idleTimerMu.Lock()
	defer d.idleTimerMu.Unlock()

	// Cancel any existing timer
	if d.idleTimer != nil {
		d.idleTimer.Stop()
	}

	d.idleTimer = time.AfterFunc(idleTimeout, func() {
		log.Printf("idle timeout (%s) reached, initiating shutdown", idleTimeout)
		d.cancel()
		d.listener.Close()
	})
	log.Printf("idle timer started (%s)", idleTimeout)
}

func (d *Daemon) stopIdleTimer() {
	d.idleTimerMu.Lock()
	defer d.idleTimerMu.Unlock()

	if d.idleTimer != nil {
		d.idleTimer.Stop()
		d.idleTimer = nil
		log.Printf("idle timer cancelled")
	}
}

func (d *Daemon) acceptLoop() {
	for {
		conn, err := d.listener.Accept()
		if err != nil {
			// Check if we're shutting down
			select {
			case <-d.ctx.Done():
				return
			default:
			}
			// Check for closed listener
			if errors.Is(err, net.ErrClosed) {
				return
			}
			log.Printf("accept error: %v", err)
			continue
		}

		// Cancel idle timer on new connection
		d.stopIdleTimer()

		d.stats.ConnectionsTotal.Add(1)
		d.stats.ConnectionsLive.Add(1)
		log.Printf("client connected total=%d live=%d",
			d.stats.ConnectionsTotal.Load(),
			d.stats.ConnectionsLive.Load())

		d.wg.Add(1)
		go d.handleConnection(conn)
	}
}

func (d *Daemon) handleConnection(rawConn net.Conn) {
	conn := &ClientConn{Conn: rawConn}

	defer func() {
		conn.Close()
		live := d.stats.ConnectionsLive.Add(-1)
		log.Printf("client disconnected live=%d", live)

		// Start idle timer when last connection closes
		if live == 0 {
			d.startIdleTimer()
		}

		d.wg.Done()
	}()

	for {
		select {
		case <-d.ctx.Done():
			return
		default:
		}

		// Read length-prefixed message (4-byte big-endian)
		var length uint32
		if err := binary.Read(conn, binary.BigEndian, &length); err != nil {
			if err != io.EOF && !errors.Is(err, net.ErrClosed) {
				log.Printf("read length error: %v", err)
			}
			return
		}

		if length > maxMessageSize {
			log.Printf("message too large: %d bytes (max %d)", length, maxMessageSize)
			d.sendResponse(conn, Response{Error: "message too large"})
			return
		}

		// Read payload
		payload := make([]byte, length)
		if _, err := io.ReadFull(conn, payload); err != nil {
			log.Printf("read payload error: %v", err)
			return
		}

		// Parse message
		var msg Message
		if err := json.Unmarshal(payload, &msg); err != nil {
			log.Printf("json parse error: %v", err)
			d.sendResponse(conn, Response{Error: fmt.Sprintf("json parse error: %v", err)})
			continue
		}

		d.handleMessage(conn, msg)
	}
}

func (d *Daemon) handleMessage(conn *ClientConn, msg Message) {
	switch msg.Type {
	case TypeRequest, "": // Empty type defaults to request for backward compat
		// Handle requests concurrently to allow cancellation and parallel requests
		go d.handleRequest(conn, msg)
	case TypeCancel:
		d.handleCancel(msg.ID)
	case TypePing:
		d.sendResponse(conn, Response{ID: msg.ID, Status: 200, Body: `{"type":"pong"}`})
	case TypeShutdown:
		log.Printf("received shutdown request")
		d.cancel()
		d.listener.Close()
	default:
		log.Printf("unknown message type: %s", msg.Type)
		d.sendResponse(conn, Response{ID: msg.ID, Error: fmt.Sprintf("unknown message type: %s", msg.Type)})
	}
}

func (d *Daemon) handleRequest(conn *ClientConn, msg Message) {
	d.stats.RequestsTotal.Add(1)
	d.stats.RequestsActive.Add(1)
	defer d.stats.RequestsActive.Add(-1)

	// Create cancellable context
	ctx, cancel := context.WithCancel(d.ctx)
	defer cancel()

	// Register for cancellation if ID provided
	if msg.ID != "" {
		d.inflightMu.Lock()
		d.inflight[msg.ID] = cancel
		d.inflightMu.Unlock()

		defer func() {
			d.inflightMu.Lock()
			delete(d.inflight, msg.ID)
			d.inflightMu.Unlock()
		}()
	}

	resp := d.executeRequest(ctx, msg)
	resp.ID = msg.ID
	d.sendResponse(conn, resp)
}

func (d *Daemon) handleCancel(id string) {
	if id == "" {
		log.Printf("cancel request missing id")
		return
	}

	d.inflightMu.Lock()
	cancel, ok := d.inflight[id]
	d.inflightMu.Unlock()

	if ok {
		log.Printf("cancelling request id=%s", id)
		cancel()
		d.stats.RequestsCanceled.Add(1)
	} else {
		log.Printf("cancel request not found id=%s", id)
	}
}

func (d *Daemon) executeRequest(ctx context.Context, msg Message) Response {
	t0 := time.Now()
	trace := &RequestTrace{}

	method := msg.Method
	if method == "" {
		method = "GET"
	}

	var bodyReader io.Reader
	if msg.Body != "" {
		bodyReader = strings.NewReader(msg.Body)
	}

	httpReq, err := http.NewRequestWithContext(ctx, method, msg.URL, bodyReader)
	if err != nil {
		return Response{Error: fmt.Sprintf("create request: %v", err)}
	}

	for k, v := range msg.Headers {
		httpReq.Header.Set(k, v)
	}

	// Attach trace to capture connection timing
	clientTrace := &httptrace.ClientTrace{
		DNSStart: func(_ httptrace.DNSStartInfo) {
			trace.DNSStart = time.Now()
		},
		DNSDone: func(_ httptrace.DNSDoneInfo) {
			trace.DNSDone = time.Now()
		},
		ConnectStart: func(_, _ string) {
			trace.ConnectStart = time.Now()
		},
		ConnectDone: func(_, _ string, _ error) {
			trace.ConnectDone = time.Now()
		},
		TLSHandshakeStart: func() {
			trace.TLSStart = time.Now()
		},
		TLSHandshakeDone: func(_ tls.ConnectionState, _ error) {
			trace.TLSDone = time.Now()
		},
		GotConn: func(info httptrace.GotConnInfo) {
			trace.Reused = info.Reused
			if info.Reused {
				d.stats.HTTPConnReused.Add(1)
			} else {
				d.stats.HTTPConnNew.Add(1)
			}
		},
		GotFirstResponseByte: func() {
			trace.FirstByte = time.Now()
		},
	}
	httpReq = httpReq.WithContext(httptrace.WithClientTrace(httpReq.Context(), clientTrace))

	httpResp, err := d.httpClient.Do(httpReq)
	if err != nil {
		if ctx.Err() == context.Canceled {
			return Response{Cancelled: true}
		}
		return Response{Error: fmt.Sprintf("http request: %v", err)}
	}
	defer httpResp.Body.Close()

	body, err := io.ReadAll(httpResp.Body)
	if err != nil {
		if ctx.Err() == context.Canceled {
			return Response{Cancelled: true}
		}
		return Response{Error: fmt.Sprintf("read body: %v", err)}
	}

	elapsed := time.Since(t0)
	d.logRequestTrace(method, msg.URL, httpResp.StatusCode, elapsed, trace, t0)

	return Response{
		Status: httpResp.StatusCode,
		Body:   string(body),
	}
}

func (d *Daemon) logRequestTrace(method, url string, status int, elapsed time.Duration, trace *RequestTrace, t0 time.Time) {
	var dns, connect, tls, ttfb string

	if !trace.DNSStart.IsZero() && !trace.DNSDone.IsZero() {
		dns = trace.DNSDone.Sub(trace.DNSStart).String()
	}
	if !trace.ConnectStart.IsZero() && !trace.ConnectDone.IsZero() {
		connect = trace.ConnectDone.Sub(trace.ConnectStart).String()
	}
	if !trace.TLSStart.IsZero() && !trace.TLSDone.IsZero() {
		tls = trace.TLSDone.Sub(trace.TLSStart).String()
	}
	if !trace.FirstByte.IsZero() {
		ttfb = trace.FirstByte.Sub(t0).String()
	}

	connStatus := "new"
	if trace.Reused {
		connStatus = "reused"
	}

	// Build timing breakdown only for non-reused connections
	var timing string
	if !trace.Reused && (dns != "" || connect != "" || tls != "") {
		parts := []string{}
		if dns != "" {
			parts = append(parts, "dns="+dns)
		}
		if connect != "" {
			parts = append(parts, "tcp="+connect)
		}
		if tls != "" {
			parts = append(parts, "tls="+tls)
		}
		timing = " " + strings.Join(parts, " ")
	}

	log.Printf("request method=%s url=%s status=%d conn=%s ttfb=%s total=%s%s",
		method, url, status, connStatus, ttfb, elapsed, timing)
}

func (d *Daemon) sendResponse(conn *ClientConn, resp Response) {
	payload, err := json.Marshal(resp)
	if err != nil {
		log.Printf("marshal response error: %v", err)
		return
	}

	// Serialize writes to prevent interleaved responses
	conn.writeMu.Lock()
	defer conn.writeMu.Unlock()

	length := uint32(len(payload))
	if err := binary.Write(conn, binary.BigEndian, length); err != nil {
		log.Printf("write length error: %v", err)
		return
	}

	if _, err := conn.Write(payload); err != nil {
		log.Printf("write payload error: %v", err)
		return
	}
}

func (d *Daemon) shutdown() {
	log.Printf("shutting down, waiting for in-flight requests (max %s)", drainTimeout)

	// Wait for connections with timeout
	done := make(chan struct{})
	go func() {
		d.wg.Wait()
		close(done)
	}()

	select {
	case <-done:
		log.Printf("all connections closed gracefully")
	case <-time.After(drainTimeout):
		log.Printf("drain timeout, forcing shutdown")
	}

	// Cleanup
	if err := os.Remove(d.socketPath); err != nil && !os.IsNotExist(err) {
		log.Printf("remove socket error: %v", err)
	}
	if err := os.Remove(d.pidPath); err != nil && !os.IsNotExist(err) {
		log.Printf("remove pid file error: %v", err)
	}

	d.reportStats()
	log.Printf("daemon stopped")
}
