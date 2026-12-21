package flowstore

import (
	"maps"
	"os"
	"strings"
	"testing"
	"time"
)

func TestBehaviourChecks(t *testing.T) {
	cfg := maps.Clone(behaviourDefaults)
	cfg["SCAN_HOSTS"] = "3"
	cfg["BEACON_COUNT"] = "3"
	cfg["DNS_COUNT"] = "2"
	d := newDetector(cfg)
	now := time.Date(2026, 12, 21, 0, 0, 0, 0, time.UTC)
	at := func(seconds int) int64 { return now.Add(time.Duration(seconds) * time.Second).UnixNano() }
	flow := func(sec int, host, peer, cc string, n int64) {
		var e trafficEvent
		e.Flow.Sent = n
		d.observe(at(sec), "flow", host, peer, cc, "TCP", 443, e)
	}
	flow(-100, "10.0.0.1", "192.0.2.1", "AU", 10)
	if len(d.findings) != 0 {
		t.Fatal("baseline generated findings")
	}
	d.ready = true
	for _, sec := range []int{0, 30, 60} {
		flow(sec, "10.0.0.2", "203.0.113.1", "BR", 400000000)
	}
	flow(62, "10.0.0.2", "203.0.113.2", "BR", 10)
	flow(63, "10.0.0.2", "203.0.113.3", "BR", 10)
	var e trafficEvent
	e.DNS.RRName = strings.Repeat("x", 60)
	for i, typ := range []string{"query", "response", "query"} {
		e.DNS.Type = typ
		d.observe(at(i), "dns", "10.0.0.1", "192.0.2.53", "", "UDP", 53, e)
	}
	for i, v := range []string{"TLS 1.0", "TLS 1.2", "unknown"} {
		e.TLS.Version = v
		d.observe(at(i), "tls", "10.0.0.1", "192.0.2.2", "", "TCP", 443, e)
	}
	got := map[string]int{}
	for _, f := range d.findings {
		got[f.Check]++
		if f.Check == "dns" && f.Time != at(2) {
			t.Fatal(f)
		}
	}
	for k := range primary {
		if got[k] != 1 {
			t.Errorf("%s: %+v", k, d.findings)
		}
	}
}

func TestBehaviourWindowAndDisable(t *testing.T) {
	cfg := maps.Clone(behaviourDefaults)
	cfg["SCAN_HOSTS"] = "2"
	cfg["BEACON_COUNT"] = "3"
	d := newDetector(cfg)
	for i, sec := range []int64{1, 1, 62, 70, 100} {
		peer := "a"
		if i >= 2 {
			peer = "b"
		}
		d.add("scan", "host", peer, "", sec*1e9, 0)
		d.add("beacon", "host", "peer", "service", sec*1e9, 0)
	}
	if len(d.findings) != 0 {
		t.Fatal(d.findings)
	}
	for _, key := range primary {
		cfg[key] = "0"
	}
	cfg["TLS_MIN"] = "off"
	d = newDetector(cfg)
	d.ready = true
	var e trafficEvent
	e.TLS.Version = "TLS 1.0"
	e.DNS.RRName = strings.Repeat("a", 80)
	for _, k := range []string{"dns", "tls", "flow"} {
		d.observe(time.Now().UnixNano(), k, "10.0.0.1", "192.0.2.5", "DE", "TCP", 443, e)
	}
	if len(d.findings) != 0 || len(d.windows) != 0 {
		t.Fatal(d.findings)
	}
}

func TestBehaviourDailyStore(t *testing.T) {
	s, now := fixture(t)
	ctx := t.Context()
	cfg := maps.Clone(behaviourDefaults)
	cfg["UPLOAD_MB"] = "1"
	d := newDetector(cfg)
	initial := line(now.Add(-48*time.Hour), "flow")
	must(t, os.WriteFile(s.Source, []byte(initial), 0600))
	must(t, s.Poll(ctx))
	must(t, d.scan(ctx, s, *now))
	pair := ""
	for _, kind := range []string{"flow", "netflow"} {
		pair += strings.Replace(line(*now, kind), `"tls":`, `"flow_id":45,"flow":{"bytes_toserver":1100000},"netflow":{"bytes":1100000},"tls":`, 1)
	}
	must(t, os.WriteFile(s.Source, []byte(initial+pair), 0600))
	must(t, s.Poll(ctx))
	for range 2 {
		must(t, d.scan(ctx, s, *now))
	}
	if len(d.findings) != 1 || d.findings[0].Check != "upload" {
		t.Fatalf("double counted or baseline lost: %v", d.findings)
	}
	replay := newDetector(cfg)
	replay.floor = now.UnixNano()
	must(t, replay.scan(ctx, s, *now))
	if len(replay.findings) != 0 {
		t.Fatal(replay.findings)
	}
}
