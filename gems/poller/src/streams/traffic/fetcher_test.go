package traffic

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/voodu/poller/client"
	"github.com/voodu/poller/streams/digest"
)

type counters struct {
	mu     sync.Mutex
	lines  int
	errors int
	notify map[string]int
}

func (c *counters) StreamPollIncr(_, _ string) {}

func (c *counters) StreamLinesIncr(_, _ string, n int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.lines += n
}

func (c *counters) StreamErrorIncr(_, _ string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.errors++
}

func (c *counters) StreamNotifyIncr(_, _, result string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.notify[result]++
}

type request struct {
	id string
	ts time.Time
}

// box is a controller that answers the dump the way the real one does: by
// time, and strictly newer than `since`.
type box struct {
	*httptest.Server

	mu       sync.Mutex
	requests []request
	status   int
	asked    []int64
}

func newBox(t *testing.T, requests ...request) *box {
	t.Helper()

	b := &box{requests: requests, status: http.StatusOK}

	b.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b.mu.Lock()
		defer b.mu.Unlock()

		if r.URL.Path != "/api/pat/v1/traffic/dump" {
			t.Errorf("unexpected path: %s", r.URL.Path)
		}

		if !strings.HasPrefix(r.Header.Get("Authorization"), "Voodu ") {
			t.Errorf("request was not signed: %q", r.Header.Get("Authorization"))
		}

		since, err := strconv.ParseInt(r.URL.Query().Get("since"), 10, 64)
		if err != nil {
			t.Errorf("since: %v", err)
		}

		b.asked = append(b.asked, since)

		w.WriteHeader(b.status)

		for _, req := range b.requests {
			if b.status == http.StatusOK && req.ts.After(time.Unix(since, 0)) {
				fmt.Fprintf(w, `{"id":%q,"ts":%q,"ip":"203.0.113.7"}`+"\n", req.id, req.ts.UTC().Format(time.RFC3339Nano))
			}
		}
	}))

	t.Cleanup(b.Close)

	return b
}

// rails keeps what every accepted digest held, read from the folder the way
// the ingest job reads it.
type rails struct {
	*httptest.Server

	mu        sync.Mutex
	root      string
	watermark int64
	refuse    bool
	batches   [][]string
}

func newRails(t *testing.T, root string) *rails {
	t.Helper()

	s := &rails{root: root}

	s.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()

		switch r.URL.Path {
		case "/internal/poller/traffic_watermark":
			_ = json.NewEncoder(w).Encode(map[string]any{"version": 1, "since": s.watermark})
		case "/internal/poller/digest":
			if s.refuse {
				w.WriteHeader(http.StatusInternalServerError)

				return
			}

			var ask client.DigestRequest

			_ = json.NewDecoder(r.Body).Decode(&ask)

			if ask.Type != StreamType || ask.ServerID != "7" {
				t.Errorf("digest = %+v", ask)
			}

			folder := digest.FolderPath(s.root, StreamType, ask.SyncHash)

			raw, err := os.ReadFile(filepath.Join(folder, "data.ndjson"))
			if err != nil {
				t.Errorf("digest folder: %v", err)
			}

			s.batches = append(s.batches, idsOf(t, raw))

			w.WriteHeader(http.StatusAccepted)
		default:
			t.Errorf("unexpected rails path: %s", r.URL.Path)
		}
	}))

	t.Cleanup(s.Close)

	return s
}

func idsOf(t *testing.T, raw []byte) []string {
	t.Helper()

	var ids []string

	for _, line := range strings.Split(strings.TrimSpace(string(raw)), "\n") {
		var record struct{ ID string }

		if err := json.Unmarshal([]byte(line), &record); err != nil {
			t.Errorf("line %q: %v", line, err)
		}

		ids = append(ids, record.ID)
	}

	return ids
}

func newFetcher(t *testing.T, b *box, s *rails) (*Fetcher, *counters) {
	t.Helper()

	m := &counters{notify: map[string]int{}}
	server := client.Server{ID: "7", Endpoint: b.URL, PAT: "pat-1"}

	return NewFetcher(server, s.root, time.Hour, client.NewRailsClient(s.URL, "tok"), m), m
}

func pendingFolders(t *testing.T, root string) int {
	t.Helper()

	n, err := digest.CountPending(root, StreamType)
	if err != nil {
		t.Fatal(err)
	}

	return n
}

func TestTheRequestsReachRailsAndTheWatermarkMoves(t *testing.T) {
	now := time.Now()
	b := newBox(t, request{"a", now.Add(-2 * time.Minute)}, request{"b", now.Add(-time.Minute)})
	s := newRails(t, t.TempDir())
	f, m := newFetcher(t, b, s)

	f.catchUp(context.Background())

	if got := fmt.Sprint(s.batches); got != "[[a b]]" {
		t.Fatalf("batches = %s", got)
	}

	if want := now.Add(-time.Minute).Unix(); f.watermark != want {
		t.Errorf("watermark = %d, want %d", f.watermark, want)
	}

	if m.lines != 2 || m.errors != 0 {
		t.Errorf("lines=%d errors=%d", m.lines, m.errors)
	}
}

// The controller compares `ts > since` in whole seconds, so a request logged
// in the same second as the watermark comes only because of the overlap.
func TestARequestInTheSameSecondIsNotLost(t *testing.T) {
	second := time.Unix(time.Now().Unix()-60, 0)
	b := newBox(t, request{"first", second.Add(100 * time.Millisecond)})
	s := newRails(t, t.TempDir())
	f, _ := newFetcher(t, b, s)

	f.catchUp(context.Background())

	b.requests = append(b.requests, request{"late", second.Add(900 * time.Millisecond)})

	f.catchUp(context.Background())

	last := s.batches[len(s.batches)-1]
	if got := fmt.Sprint(last); got != "[first late]" {
		t.Fatalf("second tick brought %s", got)
	}
}

func TestALongBacklogArrivesInOrderAndWhole(t *testing.T) {
	start := time.Now().Add(-time.Hour)

	var requests []request
	for i := range 25 {
		requests = append(requests, request{fmt.Sprintf("r%02d", i), start.Add(time.Duration(i) * time.Minute)})
	}

	b := newBox(t, requests...)
	s := newRails(t, t.TempDir())
	f, _ := newFetcher(t, b, s)
	f.maxLines = 10

	f.catchUp(context.Background())

	if len(s.batches) < 3 {
		t.Fatalf("one tick took everything: %d batches", len(s.batches))
	}

	seen := map[string]bool{}

	for _, ids := range s.batches {
		if len(ids) > f.maxLines {
			t.Errorf("a batch has %d lines", len(ids))
		}

		for _, id := range ids {
			seen[id] = true
		}
	}

	if len(seen) != 25 {
		t.Fatalf("%d of 25 requests arrived", len(seen))
	}
}

// More requests in one second than a batch holds: cutting there would ask for
// the same second again for ever.
func TestABurstInOneSecondDoesNotLoop(t *testing.T) {
	second := time.Unix(time.Now().Unix()-60, 0)

	var requests []request
	for i := range 30 {
		requests = append(requests, request{fmt.Sprintf("b%02d", i), second.Add(time.Duration(i) * time.Millisecond)})
	}

	b := newBox(t, append(requests, request{"after", second.Add(5 * time.Second)})...)
	s := newRails(t, t.TempDir())
	f, _ := newFetcher(t, b, s)
	f.maxLines = 10

	done := make(chan struct{})

	go func() {
		f.catchUp(context.Background())
		close(done)
	}()

	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("still asking for the same second")
	}

	if f.watermark != second.Add(5*time.Second).Unix() {
		t.Errorf("watermark = %d", f.watermark)
	}
}

func TestARestartResumesFromTheWarehouse(t *testing.T) {
	b := newBox(t)
	s := newRails(t, t.TempDir())
	s.watermark = time.Now().Add(-time.Hour).Unix()
	f, _ := newFetcher(t, b, s)

	f.seedWatermark()
	f.catchUp(context.Background())

	if want := s.watermark - 1; b.asked[0] != want {
		t.Errorf("asked since %d, want %d", b.asked[0], want)
	}
}

func TestAColdStartAsksForWhatTheWarehouseKeeps(t *testing.T) {
	now := time.Now()

	for name, watermark := range map[string]int64{"empty": 0, "down for a month": now.AddDate(0, -1, 0).Unix()} {
		f := &Fetcher{watermark: watermark}

		if got, want := f.computeSince(now), now.Add(-Backfill).Unix(); got != want {
			t.Errorf("%s: since = %d, want %d", name, got, want)
		}
	}
}

func TestARefusedDigestIsAskedAgainAndLeavesNoFile(t *testing.T) {
	b := newBox(t, request{"a", time.Now().Add(-time.Minute)})
	s := newRails(t, t.TempDir())
	s.refuse = true
	f, m := newFetcher(t, b, s)

	f.catchUp(context.Background())

	if f.watermark != 0 {
		t.Errorf("watermark moved to %d without Rails", f.watermark)
	}

	if n := pendingFolders(t, s.root); n != 0 {
		t.Errorf("%d folders with IP addresses left on disk", n)
	}

	s.refuse = false

	f.catchUp(context.Background())

	if got := fmt.Sprint(s.batches); got != "[[a]]" || m.notify["fail"] != 1 {
		t.Errorf("batches = %s, notify = %v", got, m.notify)
	}
}

func TestNothingNewWritesNothing(t *testing.T) {
	b := newBox(t)
	s := newRails(t, t.TempDir())
	f, _ := newFetcher(t, b, s)

	f.catchUp(context.Background())

	if n := pendingFolders(t, s.root); n != 0 || len(s.batches) != 0 {
		t.Errorf("folders=%d batches=%d for an empty answer", n, len(s.batches))
	}
}

// A server without the plane is the common case, and not an error of the lane.
func TestAServerWithoutTrafficIsNotAnError(t *testing.T) {
	cases := map[int]int{
		http.StatusForbidden:           0,
		http.StatusNotFound:            0,
		http.StatusServiceUnavailable:  0,
		http.StatusUnauthorized:        1,
		http.StatusInternalServerError: 1,
	}

	for status, want := range cases {
		b := newBox(t)
		b.status = status
		s := newRails(t, t.TempDir())
		f, m := newFetcher(t, b, s)

		f.catchUp(context.Background())

		if m.errors != want {
			t.Errorf("%d: errors = %d, want %d", status, m.errors, want)
		}
	}
}

func TestAFullBacklogStopsTheLane(t *testing.T) {
	b := newBox(t, request{"a", time.Now().Add(-time.Minute)})
	s := newRails(t, t.TempDir())
	f, m := newFetcher(t, b, s)

	for i := range MaxPending {
		if err := os.MkdirAll(digest.FolderPath(s.root, StreamType, strconv.Itoa(i)), 0o755); err != nil {
			t.Fatal(err)
		}
	}

	f.catchUp(context.Background())

	if len(b.asked) != 0 || m.errors != 1 {
		t.Errorf("asked %d times with a full backlog, errors = %d", len(b.asked), m.errors)
	}
}
