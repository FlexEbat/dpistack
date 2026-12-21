package flowstore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"maps"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// BehaviourSink keeps the ingester independent of the privileged command.
type BehaviourSink interface {
	SettingsList(context.Context) ([]byte, error)
	BehaviourAlerts(context.Context, []byte) error
}

var behaviourDefaults = map[string]string{
	"DEVICE_DAYS": "7", "COUNTRY_DAYS": "7", "SCAN_HOSTS": "100", "SCAN_MIN": "1", "DNS_LENGTH": "60", "DNS_COUNT": "200", "DNS_MIN": "10", "UPLOAD_MB": "1000", "UPLOAD_MIN": "60", "BEACON_COUNT": "10", "BEACON_JITTER_PCT": "10", "BEACON_MIN": "60", "TLS_MIN": "1.2"}
var primary = map[string]string{"device": "DEVICE_DAYS", "country": "COUNTRY_DAYS", "scan": "SCAN_HOSTS", "dns": "DNS_COUNT", "upload": "UPLOAD_MB", "beacon": "BEACON_COUNT", "tls": "TLS_MIN"}

type BehaviourState struct {
	Available bool            `json:"available"`
	Enabled   map[string]bool `json:"enabled"`
	Geo       bool            `json:"geo"`
}

func (s *Store) BehaviourStatus() BehaviourState {
	if s != nil {
		if v := s.behaviour.Load(); v != nil {
			return *v
		}
	}
	return BehaviourState{}
}

type finding struct {
	Check string `json:"check"`
	Host  string `json:"host"`
	Peer  string `json:"peer,omitempty"`
	Time  int64  `json:"time"`
	Value string `json:"value"`
}
type sample struct {
	at, bytes int64
	peer      string
}
type window struct {
	samples  []sample
	distinct map[string]int
	sum      int64
	span     int64
}

func (w *window) expire(at int64) {
	for len(w.samples) > 0 && w.samples[0].at <= at-w.span {
		x := w.samples[0]
		w.samples = w.samples[1:]
		w.sum -= x.bytes
		if w.distinct != nil {
			w.distinct[x.peer]--
			if w.distinct[x.peer] == 0 {
				delete(w.distinct, x.peer)
			}
		}
	}
}

type detector struct {
	settings map[string]string
	home     TrafficQuery
	last     map[string]int64
	windows  map[string]*window
	findings []finding
	rows     map[string]int64
	ready    bool
	floor    int64
}

func newDetector(cfg map[string]string) *detector {
	d := &detector{settings: cfg, last: map[string]int64{}, windows: map[string]*window{}, rows: map[string]int64{}}
	home := cfg["HOME_NET"]
	if home == "auto" || home == "" {
		home = "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
	}
	for _, v := range strings.Split(home, ",") {
		v = strings.TrimSpace(v)
		if p, err := netip.ParsePrefix(v); err == nil {
			d.home.Home = append(d.home.Home, p)
		} else if ip, err := netip.ParseAddr(v); err == nil {
			d.home.Home = append(d.home.Home, netip.PrefixFrom(ip, ip.BitLen()))
		}
	}
	return d
}
func (d *detector) num(k string) int64 { v, _ := strconv.ParseInt(d.settings[k], 10, 64); return v }
func (d *detector) emit(kind, host, peer string, at int64, value string) {
	if at > d.floor {
		d.findings = append(d.findings, finding{kind, host, peer, at, value})
	}
}
func (d *detector) seen(kind, host, peer, country string, at int64) {
	days := d.num(primary[kind])
	if days == 0 {
		return
	}
	key := host + "/" + country
	old := d.last[key]
	if (d.ready || d.floor > 0) && at-old > days*int64(24*time.Hour) {
		d.emit(kind, host, peer, at, country)
	}
	d.last[key] = max(old, at)
}
func (d *detector) add(kind, host, peer, service string, at, n int64) {
	threshold := d.num(primary[kind])
	if threshold <= 0 {
		return
	}
	key := kind + "/" + host + "/" + service
	w := d.windows[key]
	if w == nil {
		w = &window{span: d.num(strings.ToUpper(kind)+"_MIN") * int64(time.Minute)}
		if kind == "scan" {
			w.distinct = map[string]int{}
		}
		d.windows[key] = w
	}
	if len(w.samples) > 0 && at < w.samples[len(w.samples)-1].at {
		return
	}
	w.expire(at)
	w.samples = append(w.samples, sample{at, n, peer})
	w.sum += n
	var value string
	switch kind {
	case "scan":
		w.distinct[peer]++
		if int64(len(w.distinct)) < threshold {
			return
		}
		value = strconv.Itoa(len(w.distinct))
	case "dns":
		if int64(len(w.samples)) < threshold {
			return
		}
		value = strconv.Itoa(len(w.samples))
	case "upload":
		if w.sum < threshold*1000000 {
			return
		}
		value = strconv.FormatInt(w.sum/1000000, 10)
	case "beacon":
		if threshold < 3 || int64(len(w.samples)) < threshold {
			return
		}
		mean := (at - w.samples[0].at) / (threshold - 1)
		tolerance := mean * d.num("BEACON_JITTER_PCT") / 100
		for i := 1; i < len(w.samples); i++ {
			gap := w.samples[i].at - w.samples[i-1].at
			if gap <= 0 || gap < mean-tolerance || gap > mean+tolerance {
				w.samples = w.samples[1:]
				return
			}
		}
		value = strconv.FormatFloat(float64(mean)/1e9, 'f', 3, 64)
	}
	d.emit(kind, host, peer, at, value)
	// Count disjoint bursts instead of firing on every subsequent packet.
	delete(d.windows, key)
}
func (d *detector) observe(at int64, kind, src, dst, country, proto string, port int, e trafficEvent) {
	a, ae := netip.ParseAddr(src)
	b, be := netip.ParseAddr(dst)
	if ae != nil || be != nil || !a.IsGlobalUnicast() || !b.IsGlobalUnicast() {
		return
	}
	local, remote := d.home.local(src), !d.home.local(dst)
	if !local && remote {
		return
	}
	switch kind {
	case "flow", "netflow":
		if !remote {
			d.seen("device", dst, src, "", at)
		}
		if !local {
			if kind == "flow" && e.Flow.Received > 0 {
				d.add("upload", dst, src, src, at, e.Flow.Received)
			}
			return
		}
		d.seen("device", src, dst, "", at)
		d.add("scan", src, dst, "", at, 0)
		if !remote {
			return
		}
		if len(country) == 2 {
			d.seen("country", src, dst, country, at)
		}
		n := e.Flow.Sent
		if kind == "netflow" {
			n = e.Netflow.Bytes
		}
		if n > 0 {
			d.add("upload", src, dst, dst, at, n)
		}
		d.add("beacon", src, dst, fmt.Sprintf("%s/%s/%d", dst, proto, port), at, 0)
	case "dns":
		if !local || strings.EqualFold(e.DNS.Type, "answer") || strings.EqualFold(e.DNS.Type, "response") {
			return
		}
		name := e.DNS.RRName
		for _, q := range e.DNS.Queries {
			if len(q.RRName) > len(name) {
				name = q.RRName
			}
		}
		if int64(len(strings.TrimSuffix(name, "."))) >= d.num("DNS_LENGTH") {
			d.add("dns", src, dst, "", at, 0)
		}
	case "tls":
		v := strings.TrimPrefix(strings.ReplaceAll(strings.ToUpper(e.TLS.Version), " ", ""), "TLS")
		if !local {
			src, dst = dst, src
		}
		if (v == "1.0" || v == "1.1" || v == "1.2") && d.settings["TLS_MIN"] != "off" && v < d.settings["TLS_MIN"] {
			d.emit("tls", src, dst, at, v)
		}
	}
}

// Read only appended rows between polls. On startup, aggregate older
// history in SQLite and replay the last hour to rebuild rolling windows.
func (d *detector) scan(ctx context.Context, s *Store, now time.Time) error {
	s.files.RLock()
	defer s.files.RUnlock()
	days, err := s.days()
	if err != nil {
		return err
	}
	history := now.AddDate(0, 0, -int(max(d.num("DEVICE_DAYS"), d.num("COUNTRY_DAYS"))))
	start := now.Add(-time.Hour)
	for k, t := range d.last {
		if t < history.UnixNano() {
			delete(d.last, k)
		}
	}
	for k, w := range d.windows {
		w.expire(start.UnixNano())
		if len(w.samples) == 0 {
			delete(d.windows, k)
		}
	}
	for _, day := range days {
		if day < min(history.UTC().Format(dayFormat), start.UTC().Format(dayFormat)) || d.ready && day < start.UTC().Format(dayFormat) {
			continue
		}
		db, err := s.open(day, false)
		if err != nil {
			return err
		}
		err = func() error {
			defer db.Close()
			if !d.ready && history.Before(start) {
				rows, err := db.QueryContext(ctx, "SELECT src,dst,country,max(ts) FROM events WHERE kind IN ('flow','netflow') AND ts>=? AND ts<? GROUP BY src,dst,country", history.UnixNano(), start.UnixNano())
				if err != nil {
					return err
				}
				for rows.Next() {
					var src, dst, country string
					var at int64
					if err = rows.Scan(&src, &dst, &country, &at); err != nil {
						rows.Close()
						return err
					}
					if d.home.local(src) {
						d.seen("device", src, dst, "", at)
						if !d.home.local(dst) && len(country) == 2 {
							d.seen("country", src, dst, country, at)
						}
					}
					if d.home.local(dst) {
						d.seen("device", dst, src, "", at)
					}
				}
				rows.Close()
				if err = rows.Err(); err != nil {
					return err
				}
			}
			if day < start.UTC().Format(dayFormat) {
				return nil
			}
			rows, err := db.QueryContext(ctx, `SELECT id,ts,kind,src,dst,country,proto,dport,raw FROM events e
    WHERE id>? AND ts>=? AND kind IN ('flow','netflow','dns','tls')
    AND (kind!='netflow' OR NOT EXISTS (SELECT 1 FROM events f WHERE f.kind='flow' AND f.ts=e.ts AND f.raw->'$.flow_id'=e.raw->'$.flow_id'))
    ORDER BY ts,id`, d.rows[day], start.UnixNano())
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var id, at int64
				var kind, src, dst, country, proto string
				var port int
				var raw []byte
				if err = rows.Scan(&id, &at, &kind, &src, &dst, &country, &proto, &port, &raw); err != nil {
					return err
				}
				d.rows[day] = max(id, d.rows[day])
				var e trafficEvent
				if json.Unmarshal(raw, &e) == nil {
					d.observe(at, kind, src, dst, country, proto, port, e)
				}
			}
			return rows.Err()
		}()
		if err != nil {
			return err
		}
	}
	d.ready = true
	return nil
}

func (s *Store) runBehaviour(ctx context.Context, ticks <-chan struct{}) {
	var d *detector
	var next, refresh time.Time
	checkpoint := filepath.Join(s.Dir, "behaviour.cursor")
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticks:
		}
		now := s.Now()
		if now.Before(next) {
			continue
		}
		next = now.Add(30 * time.Second)
		err := func() error {
			if d == nil || !now.Before(refresh) {
				data, err := s.Sink.SettingsList(ctx)
				if err != nil {
					return err
				}
				var settings struct{ Keys []struct{ Key, Value string } }
				if json.Unmarshal(data, &settings) != nil || len(settings.Keys) == 0 {
					return errors.New("behaviour settings unavailable")
				}
				cfg := maps.Clone(behaviourDefaults)
				for _, k := range settings.Keys {
					if k.Key == "HOME_NET" || strings.HasPrefix(k.Key, "BEHAVIOUR_") {
						cfg[strings.TrimPrefix(k.Key, "BEHAVIOUR_")] = k.Value
					}
				}
				if d == nil || !maps.Equal(cfg, d.settings) {
					d = newDetector(cfg)
					data, _ = os.ReadFile(checkpoint)
					d.floor, _ = strconv.ParseInt(string(data), 10, 64)
				}
				refresh = now.Add(5 * time.Minute)
			}
			if _, err := os.Stat(s.Source); err != nil {
				return err
			}
			if err := d.scan(ctx, s, now); err != nil {
				return err
			}
			for len(d.findings) > 0 {
				n := min(128, len(d.findings))
				data, err := json.Marshal(d.findings[:n])
				if err != nil {
					return err
				}
				if err = s.Sink.BehaviourAlerts(ctx, data); err != nil {
					return err
				}
				d.findings = d.findings[n:]
			}
			d.findings = nil
			d.floor = 0
			if err := os.WriteFile(checkpoint+".new", []byte(strconv.FormatInt(now.UnixNano(), 10)), 0600); err != nil {
				return err
			}
			if err := os.Rename(checkpoint+".new", checkpoint); err != nil {
				return err
			}
			st := &BehaviourState{Available: true, Enabled: map[string]bool{}}
			for k, v := range primary {
				st.Enabled[k] = d.settings[v] != "off" && d.settings[v] != "0"
			}
			if s.Geo != nil {
				country, city, _ := s.Geo.Available()
				st.Geo = country || city
			}
			s.behaviour.Store(st)
			return nil
		}()
		if err != nil && ctx.Err() == nil {
			log.Printf("behaviour: %v", err)
			s.behaviour.Store(nil)
			d = nil
		}
	}
}
