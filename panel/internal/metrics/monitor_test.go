package metrics

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
	"github.com/FlexEbat/dpistack/panel/internal/geoip"
	"github.com/FlexEbat/dpistack/panel/internal/geoip/geoiptest"
)

func fixture(t *testing.T, root, path, data string) string {
	t.Helper()
	p := filepath.Join(root, path)
	if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestDefaultHostPaths(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("Linux virtual filesystems")
	}
	r := Readings{}
	new(Monitor).host(r, 0)
	if r["host/total"] <= 0 || r["host/uptime"] <= 0 {
		t.Fatal("missing /proc readings")
	}
}

func TestHostCounters(t *testing.T) {
	root := t.TempDir()
	m := Monitor{Root: root}
	fixture(t, root, "proc/meminfo", "MemTotal: 100 kB\nMemAvailable: 25 kB\nMemFree: 10 kB\nCached: 12 kB\nSwapTotal: 40 kB\nSwapFree: 20 kB")
	fixture(t, root, "proc/loadavg", "0.1 0.3 0.4 1/100 100")
	fixture(t, root, "proc/self/mounts", "/dev/sda / ext4 rw 0 0")
	fixture(t, root, "sys/class/thermal/thermal_zone0/temp", "53500\n")
	tick := func(n int) Readings {
		fixture(t, root, "proc/stat", fmt.Sprintf("cpu %d 0 0 %d 0 0 0 0\ncpu0 %d 0 0 %d 0 0 0 0", n, n, n, 3*n))
		fixture(t, root, "proc/net/dev", fmt.Sprintf("eth0: %d 1 0 0 0 0 0 0 %d 2 0 0", n, 2*n))
		fixture(t, root, "proc/diskstats", fmt.Sprintf("8 0 sda 0 0 %d 0 0 0 %d 0 0 %d", n, n, 100*n))
		r := Readings{}
		m.host(r, 30)
		return r
	}
	checkGap := func(r Readings) {
		for _, key := range []string{"cpu", "core:0", "read:sda", "in:eth0"} {
			if _, ok := r["host/"+key]; ok {
				t.Errorf("unexpected rate %s", key)
			}
		}
	}
	checkGap(tick(50))
	r := tick(80)
	for key, want := range map[string]float64{"cpu": 50, "core:0": 25, "read:sda": 512, "write:sda": 512, "busy:sda": 10, "in:eth0": 8, "out:eth0": 16, "memory": 75, "cache": 12288, "swap": 50, "temperature:thermal_zone0": 53.5, "load15": 0.4} {
		if r["host/"+key] != want {
			t.Errorf("%s want %v got %v", key, want, r["host/"+key])
		}
	}
	if _, ok := r["host/mount:/"]; !ok {
		t.Error("missing root mount")
	}
	checkGap(tick(1))
}

func TestGroupedReadingsSurviveRestart(t *testing.T) {
	root := t.TempDir()
	clk := newClock()
	stats := func(n int) string {
		return fmt.Sprintf(`{"event_type":"stats","stats":{"uptime":%d,"capture":{"kernel_packets":%d,"kernel_drops":%d},"tcp":{"reassembly_gap":%d,"memuse":50},"flow":{"active":17,"memuse":30},"decoder":{"invalid":%d},"detect":{"engines":[{"last_reload":"2026-10-14T12:00:00.000000+0000","rules_loaded":101,"rules_failed":0}]}}}`+"\n", n, n*100, n, n, n)
	}
	path := fixture(t, root, "eve.json", stats(10))
	health := fixture(t, root, "health.json", `{"overall":"ok","checks":[{"id":"redis.eve_stream","status":"ok","value":"42"}]}`)
	m := &Monitor{Root: root, EveFile: path, HealthFile: health, Sessions: func() int { return 3 }}
	if err := os.MkdirAll(filepath.Join(root, "current"), 0700); err != nil {
		t.Fatal(err)
	}
	geoiptest.Write(t, filepath.Join(root, "current", "country.mmdb"), "GeoLite2-Country", []geoiptest.Entry{
		{Prefix: "203.0.113.0/24", Value: map[string]any{"country": map[string]any{"iso_code": "DE"}}},
	})
	m.Geo = &geoip.Reader{Dir: root, Now: clk.now}
	reader := eve.New(path)
	reader.Observe = m.Observe
	cfg := Config{Monitor: m, Inputs: Inputs{Stats: EveStats(reader)}, File: filepath.Join(root, "metrics.json"), Now: clk.now}
	c := New(cfg)
	c.Sample()
	fixture(t, root, "eve.json", stats(10)+stats(40)+strings.Repeat(`{"event_type":"alert","alert":{"severity":1}}`+"\n", 600)+`{"event_type":"flow","timestamp":"2026-10-15T12:00:02Z","flow":{"bytes_toserver":300},"app_proto":"http","dest_ip":"203.0.113.1"}
{"event_type":"dns","dns":{"type":"query"}}
{"event_type":"dns","dns":{"type":"answer","rcode":"NXDOMAIN"}}
{"event_type":"dns","dns":{"type":"answer","rcode":"NOERROR"}}
`)
	for i := 1; i <= 100; i++ {
		m.Latency(time.Duration(i) * time.Millisecond)
	}
	clk.advance(Step)
	c.Sample()
	clk.advance(Step)
	c.Sample()
	if err := c.Save(); err != nil {
		t.Fatal(err)
	}
	out, err := New(cfg).Query("1h")
	if err != nil {
		t.Fatal(err)
	}
	if len(out.Series) != 6 || len(out.Groups) != 5 {
		t.Fatal("lost series")
	}
	for key, want := range map[string]float64{"suricata/kernel": 1, "suricata/rules": 101, "suricata/failed": 0, "suricata/decoder": 60, "suricata/gaps": 60, "suricata/engine_memory": 80, "suricata/flows": 17, "pipeline/redis": 42, "pipeline/events:alert": 20, "traffic/app:http": 80, "traffic/country:DE": 80, "traffic/queries": 1.0 / 30, "traffic/nx": 50, "alerts/severity:1": 1200, "alerts/p50": 50, "alerts/p95": 95, "alerts/sessions": 3} {
		g, k, _ := strings.Cut(key, "/")
		values := out.Groups[g][k].Values
		if len(values) != 120 || values[118] == nil || *values[118] != want {
			t.Errorf("wrong %s, expected %v", key, want)
		}
	}
	for _, k := range []string{"detect", "kernel", "gaps"} {
		if out.Groups["suricata"][k].Values[119] != nil {
			t.Errorf("stale %s", k)
		}
	}
	if out.Groups["alerts"]["p50"].Values[119] != nil {
		t.Error("latency repeated")
	}
}

func TestDropShareRequiresBothCounters(t *testing.T) {
	var m Monitor
	for i, raw := range []string{
		`{"uptime":10,"capture":{"kernel_packets":10,"kernel_drops":1}}`,
		`{"uptime":20,"capture":{"kernel_packets":20}}`,
		`{"uptime":30,"capture":{"kernel_packets":30,"kernel_drops":1}}`,
		`{"uptime":40,"capture":{"kernel_packets":40,"kernel_drops":1}}`,
		`{"uptime":50,"capture":{"kernel_packets":50,"kernel_drops":3}}`,
		`{"uptime":5,"capture":{"kernel_packets":60,"kernel_drops":4}}`,
	} {
		m.Observe(eve.Event{Type: "stats", Line: []byte(`{"stats":` + raw + `}`)})
		r := Readings{}
		m.engine(r, m.stats)
		got, ok := r["suricata/kernel"]
		if ok != (i == 3 || i == 4) || i == 3 && got != 0 || i == 4 && got != 20 {
			t.Fatalf("tick %d: %v", i, r)
		}
	}
}
