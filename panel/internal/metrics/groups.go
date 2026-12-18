package metrics

import (
	"math"
	"strings"
)

// Readings holds only observed values. Keys are group/name[:label].
type Readings map[string]float64

var units = map[string]string{
	"cpu": "%", "core": "%", "load1": "", "load5": "", "load15": "",
	"memory": "%", "used": "bytes", "cache": "bytes", "free": "bytes", "total": "bytes",
	"swap": "%", "swap_used": "bytes", "swap_total": "bytes",
	"mount": "%", "space": "bytes", "inodes": "%", "read": "B/s", "write": "B/s", "busy": "%",
	"in": "bit/s", "out": "bit/s", "packets": "pkt/s", "errors": "/s", "lost": "/s",
	"uptime": "s", "processes": "", "temperature": "°C",
	"kernel": "%", "flows": "", "engine_memory": "bytes", "decoder": "/min", "gaps": "/min", "rules": "", "reload": "unix", "failed": "", "detect": "µs",
	"growth": "B/h", "freshness": "s", "events": "/s", "redis": "",
	"app": "bit/s", "queries": "/s", "nx": "%", "country": "bit/s",
	"severity": "/min", "p50": "ms", "p95": "ms", "sessions": "",
}

type buckets struct {
	sum   []float64
	count []int
}

// Aggregate sparse readings in one walk. Bound the response even across a
// full day of changing labels, keeping the newest labels first.
func grouped(ring []Sample, start, step int64, n int, end int64) map[string]map[string]SeriesOut {
	all := map[string]map[string]*buckets{}
	for i := len(ring) - 1; i >= 0; i-- {
		s := ring[i]
		if s.T < start || s.T > end {
			continue
		}
		k := int((s.T - start) / step)
		if k >= n {
			continue
		}
		for key, v := range s.Extra {
			group, name, _ := strings.Cut(key, "/")
			base, _, _ := strings.Cut(name, ":")
			if _, ok := units[base]; !ok || math.IsNaN(v) || math.IsInf(v, 0) {
				continue
			}
			g := all[group]
			if g == nil {
				g = map[string]*buckets{}
				all[group] = g
			}
			b := g[name]
			if b == nil {
				if len(g) >= 512 {
					continue
				}
				b = &buckets{make([]float64, n), make([]int, n)}
				g[name] = b
			}
			if base == "reload" && b.count[k] > 0 {
				continue
			}
			b.sum[k] += v
			b.count[k]++
		}
	}
	out := map[string]map[string]SeriesOut{}
	for group, keys := range map[string]string{
		"host":     "cpu load1 load5 load15 memory used total free cache swap swap_used swap_total uptime processes",
		"suricata": "kernel flows engine_memory decoder gaps rules reload failed detect",
		"pipeline": "growth freshness redis",
		"traffic":  "queries nx",
		"alerts":   "sessions p50 p95",
	} {
		out[group] = map[string]SeriesOut{}
		for _, key := range strings.Fields(keys) {
			out[group][key] = SeriesOut{Unit: units[key], Values: make([]*float64, n)}
		}
	}
	for group, g := range all {
		if out[group] == nil {
			continue
		}
		for name, b := range g {
			base, _, _ := strings.Cut(name, ":")
			values := make([]*float64, n)
			for k, count := range b.count {
				if count > 0 {
					v := b.sum[k] / float64(count)
					values[k] = &v
				}
			}
			out[group][name] = SeriesOut{Available: true, Unit: units[base], Values: values}
		}
	}
	return out
}
