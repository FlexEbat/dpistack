package flowstore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"sort"
	"strings"
	"time"
)

type TrafficQuery struct {
	network                                  *Network
	From, To                                 time.Time
	Home                                     []netip.Prefix
	Lookup                                   func(netip.Addr) (string, string)
	Direction, Encrypted, Alerts, Text, Sort string
	Apps, Countries                          []string
	Offset                                   int
}
type TrafficFlow struct {
	ID, Time, Src, Dst, Proto, App, Country, Owner, Direction, DNS string
	Sport, Dport, Days                                             int
	Sent, Received, Packets, Age                                   int64
	Encrypted, DPI                                                 bool
	Risks, Alerts                                                  []string
	TLS                                                            *TLSInfo
}
type TLSInfo struct {
	SNI, Version, Subject, Issuerdn, NotAfter string
	JA3                                       struct{ Hash string }
}
type TrafficGroup struct {
	Name                       string
	Sent, Received, Previous   int64
	Flows, Alerts, Answers, NX int
	New                        bool
	Peers, Apps, Countries     map[string]bool
	Buckets                    []int64
}
type TrafficReport struct {
	Bytes, Encrypted                                int64
	Count, New                                      int
	Flows                                           []*TrafficFlow
	Hosts, Applications, Countries, Owners, Domains map[string]*TrafficGroup
	TLS                                             []*TLSInfo
	Marks                                           [48]int
	AppCounts, CountryCounts                        map[string]int
}
type trafficEvent struct {
	AppProto string      `json:"app_proto"`
	ID       json.Number `json:"flow_id"`
	Flow     struct {
		Sent     int64 `json:"bytes_toserver"`
		Received int64 `json:"bytes_toclient"`
		Out      int64 `json:"pkts_toserver"`
		In       int64 `json:"pkts_toclient"`
		Age      int64
	}
	Netflow struct{ Bytes, Pkts, Age int64 }
	NDPI    struct {
		Proto     string
		Encrypted *int
		Risks     map[string]struct{ Risk, Severity string } `json:"flow_risk"`
	}
	Alert struct{ Signature string }
	TLS   struct {
		SNI, Version, Subject, Issuerdn string
		NotAfter                        string `json:"notafter"`
		JA3                             struct{ Hash string }
	}
	DNS struct {
		Type, Rcode, RRName string
		Queries             []struct{ RRName string }
		Answers             []struct{ RRName, Rdata string }
	}
}

// A display name such as TLS.YouTube may replace the transport protocol.
// Older records may only carry the compound name, without an encrypted flag.
func encryptedProtocol(name string) bool {
	protocol, _, _ := strings.Cut(name, ".")
	switch strings.ToLower(protocol) {
	case "tls", "https", "quic", "ssh", "doh", "dot":
		return true
	}
	return false
}

func (e *trafficEvent) tlsInfo() *TLSInfo {
	t := e.TLS
	return &TLSInfo{t.SNI, t.Version, t.Subject, t.Issuerdn, t.NotAfter, t.JA3}
}

type flowContext struct {
	app      string
	alerts   []string
	times    []int64
	risks    map[string]bool
	tls      *TLSInfo
	complete bool
}

func (e *trafficEvent) addRisks(risks map[string]bool) {
	for _, v := range e.NDPI.Risks {
		if v.Risk != "" {
			risks[strings.TrimSpace(v.Risk+" "+v.Severity)] = true
		}
	}
}

type trafficRow struct {
	ts                                  int64
	kind, src, dst, proto, app, country string
	sport, dport                        int
	e                                   trafficEvent
}

func (r *trafficRow) id() string { return r.e.ID.String() }

// DNS absolute names end with a root dot. Treat them like the same
// server name in TLS when grouping and checking retained history.
func trafficDomain(name string) string {
	return strings.ToLower(strings.TrimSuffix(name, "."))
}

func (r *trafficRow) name() string {
	if r.kind == "tls" {
		return r.e.TLS.SNI
	}
	if len(r.e.DNS.Queries) > 0 {
		return r.e.DNS.Queries[0].RRName
	}
	return r.e.DNS.RRName
}

func (q TrafficQuery) local(ip string) bool {
	a, _ := netip.ParseAddr(ip)
	for _, p := range q.Home {
		if p.Contains(a) {
			return true
		}
	}
	return false
}
func group(m map[string]*TrafficGroup, name string) *TrafficGroup {
	if m[name] == nil {
		m[name] = &TrafficGroup{Name: name, Peers: map[string]bool{}, Apps: map[string]bool{}, Countries: map[string]bool{}}
	}
	return m[name]
}
func (g *TrafficGroup) add(f *TrafficFlow, peer string, reverse bool, i int) {
	a, b := f.Sent, f.Received
	if reverse {
		a, b = b, a
	}
	g.Sent += a
	g.Received += b
	g.Flows++
	g.Alerts += len(f.Alerts)
	g.Peers[peer] = true
	g.Apps[f.App] = true
	if f.Country != "" {
		g.Countries[f.Country] = true
	}
	if i >= 0 {
		if g.Buckets == nil {
			g.Buckets = make([]int64, 48)
		}
		g.Buckets[i] += a + b
	}
}

const reportBudget = 256 << 20

var ErrTrafficSize = errors.New("traffic range too large")

// Read old names and address pairs without decoding old EVE payloads.
// Keep only the two comparison windows for correlation, with a hard budget.
func (s *Store) Traffic(ctx context.Context, q TrafficQuery) (*TrafficReport, error) {
	s.files.RLock()
	defer s.files.RUnlock()
	days, err := s.days()
	if err != nil {
		return nil, err
	}
	from, to := q.From.UnixNano(), q.To.UnixNano()
	prev := from - (to - from)
	recent := q.To.AddDate(0, 0, -30).UnixNano()
	seen := map[string]bool{}
	pairs := map[[2]string]uint32{}
	var records []*trafficRow
	budget := reportBudget
	for _, day := range days {
		if day > q.To.UTC().Format(dayFormat) {
			break
		}
		db, err := s.open(day, false)
		if err != nil {
			return nil, err
		}
		err = func() error {
			defer db.Close()
			// Old days only contribute distinct names, endpoints and the days
			// on which each pair was active. Do not copy every old event into Go.
			if day < time.Unix(0, prev).UTC().Format(dayFormat) {
				old, err := db.QueryContext(ctx, `SELECT DISTINCT
 CASE WHEN kind IN ('flow','netflow') THEN src ELSE '' END,
 CASE WHEN kind IN ('flow','netflow') THEN dst ELSE '' END,
 CASE WHEN kind IN ('tls','dns') THEN coalesce(nullif(domain,''),sni,'') ELSE '' END,
 CASE WHEN ts>=? AND kind IN ('flow','netflow') THEN (? - ts)/86400000000000 ELSE -1 END
 FROM events WHERE kind IN ('flow','netflow','tls','dns')`, recent, to-1)
				if err != nil {
					return err
				}
				defer old.Close()
				for old.Next() {
					var src, dst, name string
					var slot int
					if err := old.Scan(&src, &dst, &name, &slot); err != nil {
						return err
					}
					if dst != "" {
						seen[dst] = true
					}
					if name != "" {
						seen[trafficDomain(name)] = true
					}
					if slot >= 0 {
						pairs[[2]string{src, dst}] |= 1 << uint(slot)
					}
					if len(seen)+len(pairs) > 500000 {
						return ErrTrafficSize
					}
				}
				return old.Err()
			}
			rows, err := db.QueryContext(ctx, `SELECT ts,kind,src,dst,sport,dport,proto,app,ndpi,country,sni,domain,
 CASE WHEN ts>=? THEN raw ELSE '' END FROM events
 WHERE ts<? AND kind IN ('flow','netflow','alert','tls','dns')
 AND (ts>=? OR kind!='alert') ORDER BY ts,id`, prev, to, prev)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var r trafficRow
				var raw, ndpi, sni, domain string
				if err := rows.Scan(&r.ts, &r.kind, &r.src, &r.dst, &r.sport, &r.dport, &r.proto, &r.app, &ndpi, &r.country, &sni, &domain, &raw); err != nil {
					return err
				}
				if r.ts < from {
					if r.kind == "flow" || r.kind == "netflow" {
						seen[r.dst] = true
					}
					if (r.kind == "dns" || r.kind == "tls") && domain != "" {
						seen[trafficDomain(domain)] = true
					}
					if r.kind == "tls" && sni != "" {
						seen[trafficDomain(sni)] = true
					}
				}
				if r.ts >= recent && (r.kind == "flow" || r.kind == "netflow") {
					k := [2]string{r.src, r.dst}
					pairs[k] |= 1 << uint((to-1-r.ts)/int64(24*time.Hour))
				}
				if len(seen)+len(pairs) > 500000 {
					return ErrTrafficSize
				}
				if raw == "" {
					continue
				}
				budget -= len(raw) + 1024
				if budget < 0 {
					return ErrTrafficSize
				}
				if json.Unmarshal([]byte(raw), &r.e) != nil {
					continue
				}
				if r.ts < from && (r.kind == "dns" || r.kind == "tls") && r.name() != "" {
					seen[trafficDomain(r.name())] = true
				}
				if ndpi != "" && !strings.EqualFold(ndpi, "unknown") {
					r.app = ndpi
				}
				if p := r.e.NDPI.Proto; p != "" && !strings.EqualFold(p, "unknown") {
					r.app = p
				}
				records = append(records, &r)
			}
			return rows.Err()
		}()
		if err != nil {
			return nil, err
		}
	}
	return summarize(ctx, q, records, seen, pairs)
}

func summarize(ctx context.Context, q TrafficQuery, rows []*trafficRow, seen map[string]bool, pairs map[[2]string]uint32) (*TrafficReport, error) {
	out := &TrafficReport{Hosts: map[string]*TrafficGroup{}, Applications: map[string]*TrafficGroup{}, Domains: map[string]*TrafficGroup{}, Countries: map[string]*TrafficGroup{}, Owners: map[string]*TrafficGroup{}, AppCounts: map[string]int{}, CountryCounts: map[string]int{}}
	from, to := q.From.UnixNano(), q.To.UnixNano()
	slot := func(ts int64) int { return min(47, int(float64(ts-from)/float64(to-from)*48)) }
	// A single connection may have many alerts or TLS transactions. Index
	// them once, preserving the original decimal ID even above 2^53.
	// Do not attribute a new alert to a closed flow in the comparison
	// period when the sensor has reused its ID. An open flow can still
	// have its handshake before the start of the selected range.
	closedBefore := map[string]bool{}
	for _, r := range rows {
		if r.ts < from && r.kind == "flow" {
			closedBefore[r.id()] = true
		}
	}
	type connection struct {
		id       string
		previous bool
	}
	key := func(r *trafficRow) connection { return connection{r.id(), r.ts < from && closedBefore[r.id()]} }
	related := map[connection]*flowContext{}
	for _, r := range rows {
		id := r.id()
		if id == "" || id == "0" {
			continue
		}
		c := related[key(r)]
		if c == nil {
			c = &flowContext{}
			related[key(r)] = c
		}
		switch r.kind {
		case "flow":
			c.complete = true
			c.app = r.app
		case "netflow":
			if !c.complete && c.app == "" {
				c.app = r.app
			}
		case "tls":
			c.tls = r.e.tlsInfo()
		case "alert":
			sig := r.e.Alert.Signature
			c.alerts = append(c.alerts, sig)
			c.times = append(c.times, r.ts)
			if c.risks == nil {
				c.risks = map[string]bool{}
			}
			r.e.addRisks(c.risks)
			if strings.Contains(strings.ToLower(sig), "ndpi risk") {
				c.risks[sig] = true
			}
		}
	}
	names := map[[2]string]string{}
	previous := map[string]int64{}
	destinations := map[string]bool{}
	geo := map[string][2]string{}
	for _, r := range rows {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if r.src == "" || r.dst == "" || r.kind == "alert" {
			continue
		}
		e := &r.e
		src, dst := r.src, r.dst
		answer := r.kind == "dns" && e.DNS.Type == "answer"
		if answer && len(e.DNS.Queries) == 0 {
			src, dst = dst, src
		}
		direction, remote := "other", dst
		a, b := q.local(src), q.local(dst)
		if a && !b {
			direction = "out"
		} else if b && !a {
			direction, remote = "in", src
		}
		if q.Direction != "" && direction != q.Direction {
			continue
		}
		loc, ok := geo[remote]
		if !ok && q.Lookup != nil {
			if ip, err := netip.ParseAddr(remote); err == nil {
				loc[0], loc[1] = q.Lookup(ip)
			}
			geo[remote] = loc
		}
		country := r.country
		if country == "" {
			country = loc[0]
		}

		c := related[key(r)]
		if r.kind == "netflow" && c != nil && c.complete {
			continue
		}
		app := r.app
		if (r.kind == "tls" || r.kind == "dns") && c != nil && c.app != "" && c.app != "failed" && !strings.EqualFold(c.app, "unknown") {
			app = c.app
		}
		if app == "" || app == "failed" {
			app = "unknown"
		}
		if r.kind == "tls" && app == "unknown" {
			app = "tls"
		}
		if r.kind == "dns" && app == "unknown" {
			app = "dns"
		}
		f := &TrafficFlow{ID: r.id(), Time: stamp(r.ts), Src: src, Dst: dst, Sport: r.sport, Dport: r.dport, Proto: r.proto, App: app, Country: country, Owner: loc[1], Direction: direction, DNS: names[[2]string{src, dst}], DPI: e.NDPI.Proto != "" && !strings.EqualFold(e.NDPI.Proto, "unknown")}
		f.Sent, f.Received, f.Packets, f.Age = e.Flow.Sent, e.Flow.Received, e.Flow.In+e.Flow.Out, e.Flow.Age
		if r.kind == "netflow" {
			f.Sent, f.Packets, f.Age = e.Netflow.Bytes, e.Netflow.Pkts, e.Netflow.Age
		}
		risks := map[string]bool{}
		e.addRisks(risks)
		if c != nil {
			f.Alerts = c.alerts
			f.TLS = c.tls
			for k := range c.risks {
				risks[k] = true
			}
		}
		for k := range risks {
			f.Risks = append(f.Risks, k)
		}
		sort.Strings(f.Risks)
		f.Encrypted = f.TLS != nil || r.kind == "tls" || encryptedProtocol(e.AppProto) || encryptedProtocol(app)
		if e.NDPI.Encrypted != nil {
			f.Encrypted = *e.NDPI.Encrypted == 1
		}
		name := trafficDomain(r.name())
		if answer {
			for _, ans := range e.DNS.Answers {
				if addr, err := netip.ParseAddr(ans.Rdata); err == nil && name != "" {
					names[[2]string{src, addr.String()}] = name
				}
			}
		}
		if q.Encrypted != "" && (q.Encrypted == "yes") != f.Encrypted || q.Alerts == "yes" && len(f.Alerts) == 0 {
			continue
		}
		if q.Text != "" {
			text := fmt.Sprint(src, " ", dst, " ", r.sport, " ", r.dport, " ", r.proto, " ", app, " ", name, " ", f.DNS, " ", loc[1])
			if f.TLS != nil {
				text += " " + f.TLS.SNI
			}
			if !strings.Contains(strings.ToLower(text), q.Text) {
				continue
			}
		}
		current := r.ts >= from
		flow := r.kind == "flow" || r.kind == "netflow"
		matchesCountry := len(q.Countries) == 0 || slices.Contains(q.Countries, country)
		matchesApp := len(q.Apps) == 0 || slices.Contains(q.Apps, app)
		if current && flow {
			if matchesCountry {
				out.AppCounts[app]++
			}
			if country != "" && matchesApp {
				out.CountryCounts[country]++
			}
		}
		if !matchesApp || !matchesCountry {
			continue
		}
		if !current {
			if flow {
				previous[app] += f.Sent + f.Received
			}
			continue
		}
		if !flow {
			if name != "" {
				g := group(out.Domains, name)
				g.Peers[src] = true
				g.New = !seen[name]
				g.Flows++
				if answer {
					g.Answers++
					if e.DNS.Rcode == "NXDOMAIN" {
						g.NX++
					}
				}
			}
			if r.kind == "tls" {
				out.TLS = append(out.TLS, e.tlsInfo())
			}
			continue
		}
		if q.network != nil {
			q.network.add(q, f, r.ts)
			continue
		}
		for v := pairs[[2]string{src, dst}]; v != 0; v &= v - 1 {
			f.Days++
		}
		i := slot(r.ts)
		if !seen[dst] && !destinations[dst] {
			out.New++
			destinations[dst] = true
		}
		out.Bytes += f.Sent + f.Received
		if f.Encrypted {
			out.Encrypted += f.Sent + f.Received
		}
		out.Count++
		if c != nil {
			for _, ts := range c.times {
				if ts >= from {
					out.Marks[slot(ts)]++
				}
			}
			c.times = nil
		}
		group(out.Hosts, src).add(f, dst, false, i)
		if src != dst {
			group(out.Hosts, dst).add(f, src, true, i)
		}
		g := group(out.Applications, app)
		g.add(f, remote, false, i)
		g.Previous = previous[app]
		if country != "" {
			group(out.Countries, country).add(f, remote, false, -1)
		}
		if loc[1] != "" {
			group(out.Owners, loc[1]).add(f, remote, false, -1)
		}
		out.Flows = append(out.Flows, f)
	}
	slices.Reverse(out.Flows)
	if q.Sort == "bytes" {
		sort.SliceStable(out.Flows, func(i, j int) bool {
			a, b := out.Flows[i], out.Flows[j]
			return a.Sent+a.Received > b.Sent+b.Received
		})
	}
	start := min(q.Offset, out.Count)
	out.Flows = out.Flows[start:min(start+100, out.Count)]
	return out, nil
}
