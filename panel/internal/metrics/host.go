package metrics

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

func contents(path string) string { b, _ := os.ReadFile(path); return string(b) }

func numbers(f []string, n int) []float64 {
	if len(f) < n {
		return nil
	}
	v := make([]float64, n)
	for i := range v {
		u, err := strconv.ParseUint(f[i], 10, 64)
		if err != nil {
			return nil
		}
		v[i] = float64(u)
	}
	return v
}

// Counters use a separate baseline per device. A reset or a missing
// baseline leaves a gap for just that device.
func (m *Monitor) host(r Readings, dt float64) {
	root := m.Root
	if root == "" {
		root = "/"
	}
	proc := func(name string) string { return contents(filepath.Join(root, "proc", name)) }
	next := Readings{}
	delta := func(key string, value float64) (float64, bool) {
		next[key] = value
		prev, ok := m.counters[key]
		return value - prev, ok && value >= prev && dt > 0
	}
	rate := func(key string, value, scale float64) {
		if d, ok := delta(key, value); ok {
			r["host/"+key] = d * scale / dt
		}
	}
	for _, line := range strings.Split(proc("stat"), "\n") {
		f := strings.Fields(line)
		if len(f) < 9 || !strings.HasPrefix(f[0], "cpu") {
			continue
		}
		v := numbers(f[1:], 8)
		if v == nil {
			continue
		}
		key := "cpu"
		if f[0] != "cpu" {
			key = "core:" + f[0][3:]
		}
		busy, bok := delta("busy/"+key, v[0]+v[1]+v[2]+v[5]+v[6]+v[7])
		idle, iok := delta("idle/"+key, v[3]+v[4])
		if bok && iok && busy+idle > 0 {
			r["host/"+key] = 100 * busy / (busy + idle)
		}
	}
	readFields := func(file string, keys ...string) {
		f := strings.Fields(proc(file))
		for i, key := range keys {
			if i >= len(f) {
				break
			}
			if v, err := strconv.ParseFloat(f[i], 64); err == nil && v >= 0 {
				r["host/"+key] = v
			}
		}
	}
	readFields("uptime", "uptime")
	readFields("loadavg", "load1", "load5", "load15")
	mem := Readings{}
	for _, line := range strings.Split(proc("meminfo"), "\n") {
		if f := strings.Fields(line); len(f) == 3 && f[2] == "kB" {
			if v := numbers(f[1:], 1); v != nil {
				mem[f[0]] = v[0] * 1024
			}
		}
	}
	if total := mem["MemTotal:"]; total > 0 {
		r["host/total"] = total
		if free, ok := mem["MemFree:"]; ok {
			r["host/free"] = free
		}
		if cache, ok := mem["Cached:"]; ok {
			r["host/cache"] = cache + mem["SReclaimable:"]
		}
		if avail, ok := mem["MemAvailable:"]; ok && avail <= total {
			r["host/used"] = total - avail
			r["host/memory"] = 100 * (total - avail) / total
		}
	}
	total, tok := mem["SwapTotal:"]
	free, fok := mem["SwapFree:"]
	if tok && fok && total >= free {
		r["host/swap_total"] = total
		r["host/swap_used"] = total - free
		if total > 0 {
			r["host/swap"] = 100 * (total - free) / total
		}
	}
	for _, line := range strings.Split(proc("diskstats"), "\n") {
		f := strings.Fields(line)
		if len(f) < 13 || strings.HasPrefix(f[2], "loop") || strings.HasPrefix(f[2], "ram") {
			continue
		}
		if _, err := os.Stat(filepath.Join(root, "sys/class/block", f[2], "partition")); err == nil {
			continue
		}
		v := numbers(f[3:], 10)
		if v == nil {
			continue
		}
		rate("read:"+f[2], v[2], 512)
		rate("write:"+f[2], v[6], 512)
		rate("busy:"+f[2], v[9], 0.1)
	}
	for _, line := range strings.Split(proc("net/dev"), "\n") {
		name, data, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		suffix := ":" + strings.TrimSpace(name)
		if v := numbers(strings.Fields(data), 12); v != nil {
			rate("in"+suffix, v[0], 8)
			rate("out"+suffix, v[8], 8)
			rate("packets"+suffix, v[1]+v[9], 1)
			rate("errors"+suffix, v[2]+v[10], 1)
			rate("lost"+suffix, v[3]+v[11], 1)
		}
	}
	m.counters = next
	if entries, err := os.ReadDir(filepath.Join(root, "proc")); err == nil {
		count := 0
		for _, e := range entries {
			if _, err := strconv.Atoi(e.Name()); err == nil && e.IsDir() {
				count++
			}
		}
		if count > 0 {
			r["host/processes"] = float64(count)
		}
	}
	sensors, _ := filepath.Glob(filepath.Join(root, "sys/class/thermal/thermal_zone*/temp"))
	for _, p := range sensors {
		if t, err := strconv.Atoi(strings.TrimSpace(contents(p))); err == nil && t > -100000 && t < 250000 {
			r["host/temperature:"+filepath.Base(filepath.Dir(p))] = float64(t) / 1000
		}
	}
	for _, line := range strings.Split(proc("self/mounts"), "\n") {
		f := strings.Fields(line)
		if len(f) < 3 || f[1] != "/" && !strings.HasPrefix(f[0], "/dev/") {
			continue
		}
		path := strings.NewReplacer("\\040", " ", "\\134", "\\").Replace(f[1])
		if len(path) > 128 {
			continue
		}
		var st syscall.Statfs_t
		if syscall.Statfs(filepath.Join(root, path), &st) != nil || st.Blocks == 0 {
			continue
		}
		r["host/mount:"+path] = 100 * (1 - float64(st.Bavail)/float64(st.Blocks))
		r["host/space:"+path] = float64(st.Bavail) * float64(st.Bsize)
		if st.Files > 0 {
			r["host/inodes:"+path] = 100 * (1 - float64(st.Ffree)/float64(st.Files))
		}
	}
}
