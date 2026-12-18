package metrics

import (
	"encoding/json"
	"math"
	"net/netip"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/apphist"
	"github.com/FlexEbat/dpistack/panel/internal/eve"
	"github.com/FlexEbat/dpistack/panel/internal/geoip"
	"github.com/FlexEbat/dpistack/panel/internal/health"
)

// Monitor belongs to one collector. Only Observe and Latency run outside
// the sampler, so neither the HTTP handler nor Poll waits for host I/O.
type Monitor struct {
	Root, EveFile, HealthFile string
	Geo                       *geoip.Reader
	Sessions                  func() int

	mu       sync.Mutex
	interval Readings
	stats    *engineStats
	latency  [4096]float64
	requests int

	last     time.Time
	file     os.FileInfo
	counters Readings
	prev     *engineStats
}

func (m *Monitor) Latency(d time.Duration) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.latency[m.requests%len(m.latency)] = float64(d) / float64(time.Millisecond)
	m.requests++
}

func (m *Monitor) Observe(e eve.Event) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.interval == nil {
		m.interval = Readings{}
	}
	add := func(key, label string, v float64) {
		if len(label) > 64 || label == "" || strings.ContainsAny(label, "\r\n\t") {
			return
		}
		name := key + label
		if _, ok := m.interval[name]; ok || len(m.interval) < 512 {
			m.interval[name] += v
		}
	}
	add("pipeline/events:", e.Type, 1)
	switch e.Type {
	case "stats":
		var event struct{ Stats *engineStats }
		if json.Unmarshal(e.Line, &event) == nil && event.Stats != nil {
			m.stats = event.Stats
			m.stats.timestamp = e.Time
		}
	case "alert":
		var event struct{ Alert struct{ Severity int } }
		if json.Unmarshal(e.Line, &event) == nil && event.Alert.Severity > 0 {
			add("alerts/severity:", strconv.Itoa(event.Alert.Severity), 60)
		}
	case "dns":
		var event struct{ DNS struct{ Type, Rcode string } }
		if json.Unmarshal(e.Line, &event) != nil {
			return
		}
		switch event.DNS.Type {
		case "query", "request":
			m.interval["traffic/queries"]++
		case "answer", "response":
			if event.DNS.Rcode != "" {
				m.interval["answers"]++
				if event.DNS.Rcode == "NXDOMAIN" {
					m.interval["nx"]++
				}
			}
		}
	case "flow":
		f, ok := apphist.DecodeFlow(e)
		if !ok {
			return
		}
		bits := 8 * (float64(f.Sent) + float64(f.Received))
		add("traffic/app:", f.App, bits)
		if m.Geo != nil {
			remote := f.Dst
			if apphist.IsLocal(remote) {
				remote = f.Src
			}
			if a, err := netip.ParseAddr(remote); err == nil {
				add("traffic/country:", m.Geo.Lookup(a).Country, bits)
			}
		}
	}
}

func (m *Monitor) sample(now time.Time) Readings {
	m.mu.Lock()
	counts, stats := m.interval, m.stats
	m.interval, m.stats = nil, nil
	lat := append([]float64(nil), m.latency[:min(m.requests, len(m.latency))]...)
	m.requests = 0
	m.mu.Unlock()

	r := Readings{}
	dt := now.Sub(m.last).Seconds()
	if m.last.IsZero() {
		dt = 0
	}
	m.last = now
	m.host(r, dt)
	if m.Sessions != nil {
		r["alerts/sessions"] = float64(m.Sessions())
	}
	if n := len(lat); n > 0 {
		sort.Float64s(lat)
		r["alerts/p50"] = lat[(n-1)/2]
		r["alerts/p95"] = lat[(95*n-1)/100]
	}
	if report, err := health.Read(m.HealthFile); err == nil && report != nil {
		for _, c := range report.Checks {
			if c.ID == "redis.eve_stream" && (c.Status == "ok" || c.Status == "warn") {
				if value, err := strconv.ParseUint(c.Value, 10, 64); err == nil {
					r["pipeline/redis"] = float64(value)
				}
			}
		}
	}
	st, err := os.Stat(m.EveFile)
	previous := m.file
	m.file = st
	if err != nil {
		m.prev = nil
		return r
	}
	r["pipeline/freshness"] = math.Max(0, now.Sub(st.ModTime()).Seconds())
	if stats != nil {
		m.engine(r, stats)
	}
	if previous == nil || dt <= 0 {
		return r
	}
	if os.SameFile(previous, st) && st.Size() >= previous.Size() {
		r["pipeline/growth"] = float64(st.Size()-previous.Size()) * 3600 / dt
	}
	if counts["answers"] > 0 {
		r["traffic/nx"] = 100 * counts["nx"] / counts["answers"]
	}
	for key, value := range counts {
		if strings.Contains(key, "/") {
			r[key] = value / dt
		}
	}
	return r
}

type engineStats struct {
	timestamp time.Time
	Uptime    float64
	Capture   struct {
		Packets *uint64 `json:"kernel_packets"`
		Drops   *uint64 `json:"kernel_drops"`
	}
	Flow struct{ Active, Memuse *float64 }
	TCP  struct {
		Memuse     *float64
		Reassembly *float64 `json:"reassembly_memuse"`
		Gap        *float64 `json:"reassembly_gap"`
	}
	Decoder struct{ Invalid *float64 }
	Detect  struct {
		Time    *float64 `json:"time_us"`
		Engines []struct {
			Loaded *float64 `json:"rules_loaded"`
			Failed *float64 `json:"rules_failed"`
			Reload string   `json:"last_reload"`
		}
	}
}

func (m *Monitor) engine(r Readings, s *engineStats) {
	if s.Flow.Active != nil {
		r["suricata/flows"] = *s.Flow.Active
	}
	if s.Detect.Time != nil {
		r["suricata/detect"] = *s.Detect.Time
	}
	for _, v := range []*float64{s.Flow.Memuse, s.TCP.Memuse, s.TCP.Reassembly} {
		if v != nil {
			r["suricata/engine_memory"] += *v
		}
	}
	for _, e := range s.Detect.Engines {
		if e.Loaded != nil {
			r["suricata/rules"] += *e.Loaded
		}
		if e.Failed != nil {
			r["suricata/failed"] += *e.Failed
		}
		for _, layout := range []string{"2006-01-02T15:04:05-0700", time.RFC3339Nano} {
			if t, err := time.Parse(layout, e.Reload); err == nil {
				r["suricata/reload"] = math.Max(r["suricata/reload"], float64(t.Unix()))
				break
			}
		}
	}
	prev := m.prev
	m.prev = s
	if prev == nil {
		return
	}
	dt := s.timestamp.Sub(prev.timestamp).Seconds()
	if prev.Uptime > 0 && s.Uptime > 0 {
		dt = s.Uptime - prev.Uptime
	}
	// Even a capture block can lack one counter. A missing drop count
	// must not turn a partial report into a healthy zero.
	a, b := prev.Capture, s.Capture
	if dt > 0 && a.Packets != nil && b.Packets != nil && a.Drops != nil && b.Drops != nil && *b.Packets > *a.Packets && *b.Drops >= *a.Drops {
		r["suricata/kernel"] = 100 * math.Min(1, float64(*b.Drops-*a.Drops)/float64(*b.Packets-*a.Packets))
	}
	rate := func(key string, cur, old *float64) {
		if dt > 0 && cur != nil && old != nil && *cur >= *old {
			r[key] = 60 * (*cur - *old) / dt
		}
	}
	rate("suricata/decoder", s.Decoder.Invalid, prev.Decoder.Invalid)
	rate("suricata/gaps", s.TCP.Gap, prev.TCP.Gap)
}
