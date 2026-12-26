// Package traffic owns the per-server "traffic" stream poller: every request a
// controller saw at the ingress. One goroutine per server pulls
// /api/pat/v1/traffic/dump on a fixed cadence, drops the NDJSON into a hashed
// folder under storage/poller/traffic/<hash>/, and notifies Rails via
// /internal/poller/digest.
//
// Same shape as the activity lane, and the same reason it can overlap the
// boundary: the Rails ingest UPSERTS on the request id, so a line that arrives
// twice changes nothing.
//
// Two differences, both from volume and from what the lines carry:
//
//   - A busy box writes more in a day than one digest should hold, so a tick
//     stops at MaxLines and carries on from there at once. The dump is ordered
//     by time, which is what makes stopping in the middle safe.
//   - Most servers have the plane OFF, and a PAT made before it existed is
//     refused. Neither is a failure of this lane, so neither may fill the log
//     every 30 seconds. Rails asks the controller for the reason and shows it.
package traffic

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strconv"
	"time"

	"github.com/voodu/poller/client"
	"github.com/voodu/poller/streams/digest"
)

// StreamType is the canonical name used in folder paths, metrics labels and
// digest notifications. Matches PollerDigest::TYPES on the Rails side.
const StreamType = "traffic"

// Overlap is how far behind the watermark each tick asks from. `since` is in
// unix SECONDS and the controller compares strictly, so without it a request
// that shares the newest second would be lost.
const Overlap = 1 * time.Second

// Backfill bounds how far back a tick reaches, on a cold start and after an
// outage. Seven days is what the warehouse keeps per request, so asking for
// more would fetch rows the purge removes the same day.
const Backfill = 7 * 24 * time.Hour

// MaxLines is where one tick stops reading. About 8 MB of NDJSON.
const MaxLines = 20_000

// MaxPending is this lane's own backlog cap, far below digest's: 200 folders
// of this size would be a disk problem, and the controller keeps the lines
// anyway.
const MaxPending = 20

// Metrics is the observability callback bundle. observability.State implements
// it — same interface the other lanes take.
type Metrics interface {
	StreamPollIncr(stream, server string)
	StreamLinesIncr(stream, server string, n int)
	StreamErrorIncr(stream, server string)
	StreamNotifyIncr(stream, server, result string)
}

// Fetcher runs one server's traffic polling goroutine. Construct via
// NewFetcher; call Run to block until ctx is cancelled.
type Fetcher struct {
	Server   client.Server
	Voodu    *client.VooduClient
	Rails    *client.RailsClient
	Root     string
	Interval time.Duration
	Metrics  Metrics
	Verbose  bool

	// maxLines is MaxLines, lower in tests.
	maxLines int

	// watermark is the newest request ts (unix seconds) handed to Rails.
	// Advanced only after the digest is acknowledged.
	watermark int64

	// refused is the last answer that means "nothing to collect here", kept
	// so it is logged when it changes and not on every tick.
	refused int
}

// NewFetcher wires a server descriptor to the shared dependencies. Does NOT
// spawn the goroutine — call Run.
func NewFetcher(server client.Server, root string, interval time.Duration, rails *client.RailsClient, m Metrics) *Fetcher {
	return &Fetcher{
		Server:   server,
		Voodu:    client.NewVooduClient(server.Endpoint, server.PAT),
		Rails:    rails,
		Root:     root,
		Interval: interval,
		Metrics:  m,
		maxLines: MaxLines,
	}
}

// Run blocks until ctx is cancelled, ticking on f.Interval.
func (f *Fetcher) Run(ctx context.Context) {
	t := time.NewTicker(f.Interval)
	defer t.Stop()

	f.seedWatermark()
	f.catchUp(ctx)

	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			f.catchUp(ctx)
		}
	}
}

// catchUp ticks until the controller has nothing left to hand over.
func (f *Fetcher) catchUp(ctx context.Context) {
	for ctx.Err() == nil && f.tick(ctx) {
	}
}

// seedWatermark asks Rails what the warehouse already holds, so a restart
// resumes there. A failure leaves the watermark at 0, which reads the whole
// Backfill again: more work, and no wrong number, because the ingest upserts.
func (f *Fetcher) seedWatermark() {
	if f.Rails == nil {
		return
	}

	since, err := f.Rails.FetchTrafficWatermark(f.Server.ID)
	if err != nil {
		log.Printf("[poller] traffic %s: watermark seed failed: %v (reading the last %s)", f.Server.ID, err, Backfill)

		return
	}

	f.watermark = since
}

// tick moves one batch from the controller to Rails. It reports whether the
// batch was cut short, so there is more to ask for right now.
func (f *Fetcher) tick(ctx context.Context) bool {
	f.Metrics.StreamPollIncr(StreamType, f.Server.ID)

	pending, err := digest.CountPending(f.Root, StreamType)
	if err == nil && pending >= MaxPending {
		log.Printf("[poller] traffic %s: pending backlog (%d) at cap — skipping tick", f.Server.ID, pending)
		f.Metrics.StreamErrorIncr(StreamType, f.Server.ID)

		return false
	}

	since := f.computeSince(time.Now())

	body, err := f.Voodu.FetchTraffic(ctx, strconv.FormatInt(since, 10))
	if err != nil {
		f.fetchFailed(err)

		return false
	}

	defer body.Close()

	f.refused = 0

	batch, err := f.read(body, since)
	if err != nil {
		f.fail("read body", err)

		return false
	}

	if batch.lines == 0 {
		return false
	}

	if !f.deliver(batch, since) {
		return false
	}

	if batch.newest > f.watermark {
		f.watermark = batch.newest
	}

	return batch.cut
}

// deliver writes the digest folder and tells Rails about it.
func (f *Fetcher) deliver(batch batch, since int64) bool {
	ts := time.Now()
	syncHash := digest.ComputeHash(StreamType, f.Server.ID, ts)

	files := map[string]io.Reader{"data.ndjson": bytes.NewReader(batch.raw)}

	err := digest.WriteHashedFolder(f.Root, StreamType, syncHash, files, digest.Meta{
		Type:     StreamType,
		ServerID: f.Server.ID,
		TS:       ts.Unix(),
		Size:     len(batch.raw),
		Since:    strconv.FormatInt(since, 10),
	})
	if err != nil {
		f.fail("write folder", err)

		return false
	}

	err = f.Rails.NotifyDigest(client.DigestRequest{
		Type:     StreamType,
		ServerID: f.Server.ID,
		SyncHash: syncHash,
		TS:       ts.Unix(),
		Size:     len(batch.raw),
	})
	if err != nil {
		f.fail("notify", err)
		f.Metrics.StreamNotifyIncr(StreamType, f.Server.ID, "fail")

		// The next tick asks for the same window again. This copy holds IP
		// addresses and nobody will read it, so it does not wait for the GC.
		if err := digest.RemoveFolder(f.Root, StreamType, syncHash); err != nil {
			log.Printf("[poller] traffic %s: remove folder: %v", f.Server.ID, err)
		}

		return false
	}

	f.Metrics.StreamNotifyIncr(StreamType, f.Server.ID, "ok")
	f.Metrics.StreamLinesIncr(StreamType, f.Server.ID, batch.lines)

	if f.Verbose {
		log.Printf("[poller] traffic tick server=%s lines=%d size=%db hash=%s since=%d",
			f.Server.ID, batch.lines, len(batch.raw), syncHash, since)
	}

	return true
}

// fetchFailed tells "nothing to collect on this server" from a real failure.
func (f *Fetcher) fetchFailed(err error) {
	if errors.Is(err, context.Canceled) {
		return
	}

	var status *client.StatusError

	if !errors.As(err, &status) || !nothingToCollect(status.Code) {
		f.fail("fetch", err)

		return
	}

	if f.refused != status.Code {
		log.Printf("[poller] traffic %s: not available on this server: %v", f.Server.ID, err)
	}

	f.refused = status.Code
}

// nothingToCollect — 403 is a PAT without the `traffic` scope, 404 a
// controller older than the plane, 503 a controller without it.
func nothingToCollect(code int) bool {
	return code == http.StatusForbidden || code == http.StatusNotFound || code == http.StatusServiceUnavailable
}

func (f *Fetcher) fail(what string, err error) {
	log.Printf("[poller] traffic %s: %s: %v", f.Server.ID, what, err)
	f.Metrics.StreamErrorIncr(StreamType, f.Server.ID)
}

// batch is one digest's worth of lines, as the controller wrote them.
type batch struct {
	raw    []byte
	lines  int
	newest int64
	cut    bool
}

// read takes lines until the body ends or the batch is full.
//
// A full batch ends only past the second it started from. The next tick asks
// again for `newest - Overlap`, so stopping sooner would read the same lines
// for ever.
func (f *Fetcher) read(body io.Reader, since int64) (batch, error) {
	var b batch

	out := new(bytes.Buffer)

	sc := bufio.NewScanner(body)
	sc.Buffer(make([]byte, 0, 64*1024), 1<<20)

	for sc.Scan() {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}

		out.Write(line)
		out.WriteByte('\n')

		b.lines++
		b.newest = max(b.newest, seconds(line))

		if b.lines >= f.maxLines && b.newest > since+int64(Overlap.Seconds())+1 {
			b.cut = true

			break
		}
	}

	b.raw = out.Bytes()

	return b, sc.Err()
}

// seconds is the ts of a line, or 0 when it has none that can be read. The
// line is forwarded either way: Rails decides what to do with it.
func seconds(line []byte) int64 {
	var record struct {
		TS time.Time `json:"ts"`
	}

	if json.Unmarshal(line, &record) != nil || record.TS.IsZero() {
		return 0
	}

	return record.TS.Unix()
}

// computeSince returns the `since` (unix seconds) for this tick: the watermark
// less the overlap, and never further back than Backfill.
func (f *Fetcher) computeSince(now time.Time) int64 {
	return max(f.watermark-int64(Overlap.Seconds()), now.Add(-Backfill).Unix())
}
