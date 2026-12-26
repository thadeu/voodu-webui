// poller — Go binary that polls voodu controllers in parallel
// and persists per-pod NDJSON to disk. See gems/poller/README.md
// for the full spec.
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"
	"time"

	"github.com/voodu/poller/client"
	"github.com/voodu/poller/observability"
	"github.com/voodu/poller/poller"
	activitystream "github.com/voodu/poller/streams/activity"
	"github.com/voodu/poller/streams/digest"
	metricsstream "github.com/voodu/poller/streams/metrics"
	statestream "github.com/voodu/poller/streams/state"
	trafficstream "github.com/voodu/poller/streams/traffic"
)

// Config captures every env var the binary reads. Populated once at
// startup; immutable for the lifetime of the process.
type Config struct {
	RailsURL          string
	InternalToken     string
	IntervalSeconds   int
	StorageDir        string
	ObservabilityAddr string
	Verbose           bool

	// Per-stream enable flags. Logs default ON (existing behaviour);
	// metrics + state default OFF and must be opted in.
	LogsEnabled     bool
	MetricsEnabled  bool
	StateEnabled    bool
	ActivityEnabled bool
	TrafficEnabled  bool

	// Per-stream tick intervals (seconds, floor 5).
	MetricsIntervalSeconds  int
	StateIntervalSeconds    int
	ActivityIntervalSeconds int
	TrafficIntervalSeconds  int

	// LogBackfillSeconds bounds how far back a per-pod log fetch reaches
	// on resume (default 24h — covers any overnight poller downtime). A pod
	// offline longer recovers only the last window; the rest is past
	// docker's retention anyway. Caps the one-time catch-up payload —
	// steady-state windows stay ~Interval.
	LogBackfillSeconds int

	// LogTailLines is the per-pod `tail` sent with every log fetch (default
	// 10000). It stops dockerd from decoding a pod's whole log file on each
	// poll; a bigger burst still loses nothing (the poller widens the read).
	// 0 sends no tail: the old full read, as an escape hatch.
	LogTailLines int

	// DigestRoot is the parent of storage/poller/<streamType>/. Defaults
	// to the same directory tree the logs poller uses so all on-disk
	// artefacts sit under one storage root.
	DigestRoot string
}

// loadConfig reads env vars with defaults. Returns an error if a
// required value (the internal token) is missing.
func loadConfig() (*Config, error) {
	token := os.Getenv("POLLER_TOKEN")
	if token == "" {
		return nil, fmt.Errorf("POLLER_TOKEN is required")
	}

	railsURL := os.Getenv("RAILS_INTERNAL_URL")
	if railsURL == "" {
		railsURL = "http://127.0.0.1:3000"
	}

	intervalStr := os.Getenv("POLLER_INTERVAL_SECONDS")
	interval := 15
	if intervalStr != "" {
		if n, err := strconv.Atoi(intervalStr); err == nil {
			interval = n
		}
	}
	if interval < 5 {
		interval = 5
	}

	storage := os.Getenv("POLLER_STORAGE_DIR")
	if storage == "" {
		storage = filepath.Join(".", "storage", "logs")
	}
	abs, err := filepath.Abs(storage)
	if err != nil {
		return nil, fmt.Errorf("resolve storage dir: %w", err)
	}

	obsAddr := os.Getenv("POLLER_OBSERVABILITY_ADDR")
	if obsAddr == "" {
		obsAddr = ":9999"
	}

	verbose := os.Getenv("POLLER_VERBOSE") == "1"

	metricsInterval := envIntSeconds("POLLER_METRICS_INTERVAL_SECONDS", 14, 5)
	stateInterval := envIntSeconds("POLLER_STATE_INTERVAL_SECONDS", 15, 5)
	// 30s — an operator acts on a box dozens of times a day, not thousands of
	// times an hour, so polling at the metrics cadence would spend four
	// requests a minute to learn nothing. Half a minute is well inside what
	// "did my deploy land" tolerates.
	activityInterval := envIntSeconds("POLLER_ACTIVITY_INTERVAL_SECONDS", 30, 5)
	// 30s — the screen it feeds refreshes at that pace.
	trafficInterval := envIntSeconds("POLLER_TRAFFIC_INTERVAL_SECONDS", 30, 5)
	logBackfill := envIntSeconds("POLLER_LOG_BACKFILL_SECONDS", 24*60*60, 60)
	logTailLines := envIntSeconds("POLLER_LOG_TAIL_LINES", poller.DefaultLogTailLines, 0)

	// All the lanes default ON. The binary owns logs, state and
	// metrics — there is no Ruby pipeline behind it any more, so
	// there is no gate to flip either. The per-stream flags remain
	// as narrow levers: `POLLER_METRICS=0` stops that one lane
	// while logs + state keep flowing. Turning a lane off means
	// nobody fills it; that is the operator's call to make knowingly,
	// not something a second implementation quietly picks up.
	logsEnabled := envFlag("POLLER_LOGS", true)
	metricsEnabled := envFlag("POLLER_METRICS", true)
	stateEnabled := envFlag("POLLER_STATE", true)
	activityEnabled := envFlag("POLLER_ACTIVITY", true)
	trafficEnabled := envFlag("POLLER_TRAFFIC", true)

	// storage/poller/<type>/ sits as a sibling of storage/logs/, so the
	// digest root is the storage dir's parent. Operators can override
	// via POLLER_DIGEST_ROOT for tests.
	digestRoot := os.Getenv("POLLER_DIGEST_ROOT")
	if digestRoot == "" {
		digestRoot = filepath.Dir(abs)
	}

	return &Config{
		RailsURL:                railsURL,
		InternalToken:           token,
		IntervalSeconds:         interval,
		StorageDir:              abs,
		ObservabilityAddr:       obsAddr,
		Verbose:                 verbose,
		LogsEnabled:             logsEnabled,
		MetricsEnabled:          metricsEnabled,
		StateEnabled:            stateEnabled,
		MetricsIntervalSeconds:  metricsInterval,
		StateIntervalSeconds:    stateInterval,
		ActivityEnabled:         activityEnabled,
		ActivityIntervalSeconds: activityInterval,
		TrafficEnabled:          trafficEnabled,
		TrafficIntervalSeconds:  trafficInterval,
		LogBackfillSeconds:      logBackfill,
		LogTailLines:            logTailLines,
		DigestRoot:              digestRoot,
	}, nil
}

// envFlag reads a "1"/"0" env var, returning `def` when the var is
// unset.
func envFlag(name string, def bool) bool {
	v := os.Getenv(name)
	if v == "" {
		return def
	}

	return v == "1" || v == "true" || v == "TRUE"
}

// envIntSeconds reads an integer env var with a default + floor. The
// floor protects against runaway tick rates if someone sets a small or
// negative value by mistake.
func envIntSeconds(name string, def, floor int) int {
	v := os.Getenv(name)
	if v == "" {
		return def
	}

	n, err := strconv.Atoi(v)
	if err != nil {
		return def
	}

	if n < floor {
		return floor
	}

	return n
}

// ServerRefreshInterval is how often main.go re-fetches the server
// list from Rails. New servers get a goroutine, removed servers have
// their goroutine cancelled (next refresh tick). Servers that are
// already running keep their goroutine — their endpoint and PAT reach
// the wire through credRegistry instead, so nothing has to restart to
// pick up a rotated token.
//
// 60s, not the old 5 minutes, because this interval is also the ceiling
// on how long a rotated PAT keeps 401ing before the registry catches up.
// The cost is one GET to Rails over loopback per minute per process.
const ServerRefreshInterval = 60 * time.Second

// credRegistry holds the live endpoint + PAT for every server in the
// roster. Each refresh republishes the whole set; the stream clients
// read through it on every request via client.NewLiveVooduClient.
//
// Why it exists: the PAT used to be copied into the HTTP client when the
// stream goroutine was spawned, and `spawn` skips servers that are
// already running. Revoke a PAT in the WebUI, issue a new one, and the
// running streams kept presenting the dead token — every request 401 until
// the process was recreated. Reading through the registry means the next
// refresh fixes it in place, with the log/metric cursors intact.
type credRegistry struct {
	mu sync.RWMutex
	m  map[string]client.Credentials
}

func newCredRegistry() *credRegistry {
	return &credRegistry{m: map[string]client.Credentials{}}
}

// replace swaps in the credentials for the whole roster. Wholesale rather
// than upsert so a server removed in the WebUI drops out of the registry
// in the same pass that cancels its goroutines.
func (r *credRegistry) replace(servers []client.Server) {
	next := make(map[string]client.Credentials, len(servers))
	for _, s := range servers {
		next[s.ID] = client.Credentials{Endpoint: s.Endpoint, PAT: s.PAT}
	}

	r.mu.Lock()
	r.m = next
	r.mu.Unlock()
}

// fn returns the resolver handed to one server's HTTP client. It reads
// the CURRENT value on every call — never snapshot it. A server dropped
// from the roster resolves to the zero value; its goroutine is being
// cancelled in the same refresh, so the failed request is moot.
func (r *credRegistry) fn(serverID string) client.CredentialsFunc {
	return func() client.Credentials {
		r.mu.RLock()
		defer r.mu.RUnlock()

		return r.m[serverID]
	}
}

// DrainBudget is how long we wait for in-flight ticks to finish on
// SIGTERM before yanking the rug.
const DrainBudget = 5 * time.Second

func main() {
	cfg, err := loadConfig()
	if err != nil {
		log.Fatalf("[poller] config: %v", err)
	}

	if err := os.MkdirAll(cfg.StorageDir, 0o755); err != nil {
		log.Fatalf("[poller] mkdir storage: %v", err)
	}

	// One writer per volume, enforced here rather than trusted to the
	// rollout: during a blue/green apply the previous pod's poller is still
	// running, and this one must wait for it to exit before touching the
	// same files. See poller.VolumeLock.
	lockCtx, lockCancel := signalContext()

	volumeLock, err := poller.AcquireVolumeLock(lockCtx, cfg.StorageDir, func(path string) {
		log.Printf("[poller] storage volume is locked by another poller (%s) — waiting for it to exit", path)
	})

	lockCancel()

	if err != nil {
		log.Fatalf("[poller] volume lock: %v", err)
	}

	defer volumeLock.Release()

	log.Printf("[poller] storage volume locked (%s)", filepath.Join(cfg.StorageDir, poller.LockFileName))

	state := observability.NewState()
	go func() {
		if err := state.Listen(cfg.ObservabilityAddr); err != nil {
			log.Printf("[poller] observability listener exited: %v", err)
		}
	}()

	writer := poller.NewWriter(cfg.StorageDir, state.CapHitIncr)
	railsClient := client.NewRailsClient(cfg.RailsURL, cfg.InternalToken)
	creds := newCredRegistry()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT)

	// Track per-(server, stream) goroutines so we can reap removed
	// servers and wait on them at shutdown. The key is
	// "<stream>|<serverID>".
	type runningStream struct {
		cancel context.CancelFunc
		done   chan struct{}
	}
	running := map[string]runningStream{}
	var runningMu sync.Mutex
	var wg sync.WaitGroup

	logsInterval := time.Duration(cfg.IntervalSeconds) * time.Second
	logBackfill := time.Duration(cfg.LogBackfillSeconds) * time.Second
	metricsInterval := time.Duration(cfg.MetricsIntervalSeconds) * time.Second
	stateInterval := time.Duration(cfg.StateIntervalSeconds) * time.Second
	activityInterval := time.Duration(cfg.ActivityIntervalSeconds) * time.Second
	trafficInterval := time.Duration(cfg.TrafficIntervalSeconds) * time.Second

	spawn := func(stream, serverID string, run func(context.Context)) {
		key := stream + "|" + serverID
		// Keyed on identity alone, deliberately: a server whose endpoint or
		// PAT changed keeps its goroutine (and its log/metric cursors) and
		// reads the new values through credRegistry. Adding credentials to
		// this key would restart the stream on every rotation instead.
		runningMu.Lock()
		defer runningMu.Unlock()

		if _, ok := running[key]; ok {
			return
		}

		ictx, icancel := context.WithCancel(ctx)
		done := make(chan struct{})

		wg.Add(1)
		go func() {
			defer wg.Done()
			defer close(done)
			run(ictx)
			log.Printf("[poller] %s %s: goroutine exited", stream, serverID)

			// Forget the stream so the next refresh respawns it. Left in the
			// map, an exited stream looked "running" forever and the server
			// silently stopped being polled until the pod was restarted.
			runningMu.Lock()
			if cur, ok := running[key]; ok && cur.done == done {
				delete(running, key)
			}
			runningMu.Unlock()
		}()

		running[key] = runningStream{cancel: icancel, done: done}
		log.Printf("[poller] %s %s: spawned", stream, serverID)
	}

	refresh := func() {
		servers, err := railsClient.FetchServers()
		if err != nil {
			log.Printf("[poller] refresh: %v", err)

			return
		}

		state.SetServerCount(len(servers))

		// Publish credentials BEFORE spawning: a goroutine that starts
		// below resolves them on its first tick, and one already running
		// picks up a rotated PAT here without being restarted.
		creds.replace(servers)

		seen := map[string]bool{} // key = "<stream>|<serverID>"

		for _, isl := range servers {
			isl := isl // capture for closures

			if cfg.LogsEnabled {
				seen["logs|"+isl.ID] = true
				p := poller.NewServerPoller(isl, cfg.StorageDir, logsInterval, logBackfill, writer, state)
				p.Verbose = cfg.Verbose
				p.TailLines = cfg.LogTailLines
				// Live credentials — the PAT copied into isl is a snapshot
				// and goes stale the moment the operator rotates it.
				p.Voodu = client.NewLiveVooduClient(creds.fn(isl.ID))
				spawn("logs", isl.ID, p.Run)
			}

			if cfg.MetricsEnabled {
				seen["metrics|"+isl.ID] = true
				f := metricsstream.NewFetcher(isl, cfg.DigestRoot, metricsInterval, railsClient, state)
				f.Verbose = cfg.Verbose
				f.Voodu = client.NewLiveVooduClient(creds.fn(isl.ID))
				spawn("metrics", isl.ID, f.Run)
			}

			if cfg.StateEnabled {
				seen["state|"+isl.ID] = true
				f := statestream.NewFetcher(isl, cfg.DigestRoot, stateInterval, railsClient, state)
				f.Verbose = cfg.Verbose
				f.Voodu = client.NewLiveVooduClient(creds.fn(isl.ID))
				spawn("state", isl.ID, f.Run)
			}

			if cfg.ActivityEnabled {
				seen["activity|"+isl.ID] = true
				f := activitystream.NewFetcher(isl, cfg.DigestRoot, activityInterval, railsClient, state)
				f.Verbose = cfg.Verbose
				f.Voodu = client.NewLiveVooduClient(creds.fn(isl.ID))
				spawn("activity", isl.ID, f.Run)
			}

			if cfg.TrafficEnabled {
				seen["traffic|"+isl.ID] = true
				f := trafficstream.NewFetcher(isl, cfg.DigestRoot, trafficInterval, railsClient, state)
				f.Verbose = cfg.Verbose
				f.Voodu = client.NewLiveVooduClient(creds.fn(isl.ID))
				spawn("traffic", isl.ID, f.Run)
			}
		}

		runningMu.Lock()
		for key, r := range running {
			if seen[key] {
				continue
			}

			log.Printf("[poller] %s: stream removed — cancelling", key)
			r.cancel()
			delete(running, key)
		}
		runningMu.Unlock()
	}

	// Cleanup goroutine: daily 03:00 UTC, purge ndjson older than 2 days.
	wg.Add(1)
	go func() {
		defer wg.Done()
		runCleanupLoop(ctx, cfg.StorageDir)
	}()

	// Digest cleanup: hourly sweep removing stale metrics/state folders
	// (Rails should have processed them; if not, GC after PendingTTL).
	wg.Add(1)
	go func() {
		defer wg.Done()
		runDigestCleanupLoop(ctx, cfg.DigestRoot)
	}()

	refresh()

	refreshTicker := time.NewTicker(ServerRefreshInterval)
	defer refreshTicker.Stop()

	for {
		select {
		case sig := <-sigCh:
			log.Printf("[poller] %s — draining", sig)

			cancel()

			done := make(chan struct{})
			go func() {
				wg.Wait()
				close(done)
			}()

			select {
			case <-done:
				log.Print("[poller] drained cleanly")
			case <-time.After(DrainBudget):
				log.Printf("[poller] drain budget (%s) exceeded — exiting", DrainBudget)
			}

			return

		case <-refreshTicker.C:
			refresh()
		}
	}
}

// retentionDays is how long NDJSON files are kept on disk. Rails passes it in
// when it spawns us (see gems/poller/lib/puma/plugin/poller.rb) and it reflects
// the OPERATOR's setting, never a licence — an entitlement that could shrink
// this would delete a customer's history the day their licence lapsed. We are
// handed a number and have no idea licences exist, which is the point.
func retentionDays() int {
	raw := os.Getenv("POLLER_RETENTION_DAYS")
	if raw == "" {
		return 2
	}

	days, err := strconv.Atoi(raw)
	if err != nil || days < 1 {
		log.Printf("[poller] ignoring POLLER_RETENTION_DAYS=%q, keeping 2 days", raw)
		return 2
	}

	return days
}

// runCleanupLoop fires once a day at 03:00 UTC and removes NDJSON files older
// than the retention window. Watermarks are left in place — they are tiny and a
// stale watermark is harmless (the poller will read the latest line from disk
// on next tick).
func runCleanupLoop(ctx context.Context, root string) {
	for {
		next := nextCleanupTime(time.Now().UTC())
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Until(next)):
		}

		cutoff := time.Now().AddDate(0, 0, -retentionDays())
		if err := cleanupOlderThan(root, cutoff); err != nil {
			log.Printf("[poller] cleanup: %v", err)
		}
	}
}

func nextCleanupTime(now time.Time) time.Time {
	candidate := time.Date(now.Year(), now.Month(), now.Day(), 3, 0, 0, 0, time.UTC)
	if !candidate.After(now) {
		candidate = candidate.Add(24 * time.Hour)
	}

	return candidate
}

// runDigestCleanupLoop fires hourly and removes digest folders older
// than digest.PendingTTL. This protects against disk fill when Rails is
// down — the fetcher itself caps pending folders, but the cleanup loop
// is what actually frees the slot.
func runDigestCleanupLoop(ctx context.Context, root string) {
	ticker := time.NewTicker(time.Hour)
	defer ticker.Stop()

	sweep := func() {
		cutoff := time.Now().Add(-digest.PendingTTL)
		if err := digest.CleanupOlderThan(root, "", cutoff); err != nil {
			log.Printf("[poller] digest cleanup: %v", err)
		}
	}

	sweep()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			sweep()
		}
	}
}

func cleanupOlderThan(root string, cutoff time.Time) error {
	return filepath.Walk(root, func(path string, info os.FileInfo, err error) error {
		if err != nil {
			return nil // skip unreadable entries; don't abort the walk
		}
		if info.IsDir() {
			return nil
		}
		if filepath.Ext(path) != ".ndjson" {
			return nil
		}
		if info.ModTime().After(cutoff) {
			return nil
		}

		if err := os.Remove(path); err != nil {
			log.Printf("[poller] cleanup remove %s: %v", path, err)
		}

		return nil
	})
}

// signalContext is a context cancelled by SIGTERM/SIGINT, for phases that
// run before the main loop's own signal handling is wired (the volume
// lock wait): a pod told to stop while still waiting for the lock must
// exit, not hold the rollout.
func signalContext() (context.Context, context.CancelFunc) {
	ctx, cancel := context.WithCancel(context.Background())
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGTERM, syscall.SIGINT)

	go func() {
		select {
		case <-ch:
			cancel()
		case <-ctx.Done():
		}
		signal.Stop(ch)
	}()

	return ctx, cancel
}
