package flowstore

import (
	"context"
	"encoding/json"
	"net/netip"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

type Asset struct {
	IP, Name, MAC, Vendor, First, Last, Segment string
	DNS, TLS                                    map[string]bool
	Week                                        map[string]int
	Alerts                                      int
	Sent, Received                              int64
	Apps                                        map[string]int64
	Peers                                       map[string]*Peer
	Hours                                       [24]int64
}

type Peer struct {
	Country, Owner string
	Bytes          int64
}
type Pair struct {
	From, To string
	Bytes    int64
}
type Network struct {
	Assets   map[string]*Asset
	Pairs    []*Pair
	Matrix   map[string]map[string]int64
	Segments string
	Live     bool
	first    map[string]int64
	links    map[[2]string]*Pair
	prefixes []segment
}
type segment struct {
	name   string
	prefix netip.Prefix
}

func (n *Network) segment(ip string) string {
	a, _ := netip.ParseAddr(ip)
	name, bits := "Other", -1
	for _, s := range n.prefixes {
		if s.prefix.Contains(a) && s.prefix.Bits() > bits {
			name, bits = s.name, s.prefix.Bits()
		}
	}
	return name
}

func (n *Network) asset(ip string, ts int64) *Asset {
	a := n.Assets[ip]
	if a == nil {
		first := ts
		if prev, ok := n.first[ip]; ok {
			first = min(first, prev)
		}
		a = &Asset{DNS: map[string]bool{}, TLS: map[string]bool{}, Week: map[string]int{}, IP: ip, First: time.Unix(0, first).UTC().Format(time.RFC3339Nano), Segment: n.segment(ip), Apps: map[string]int64{}, Peers: map[string]*Peer{}}
		n.Assets[ip] = a
	}
	if last, _ := time.Parse(time.RFC3339Nano, a.Last); last.UnixNano() < ts || a.Last == "" {
		a.Last = time.Unix(0, ts).UTC().Format(time.RFC3339Nano)
	}
	return a
}

func (n *Network) add(q TrafficQuery, f *TrafficFlow, ts int64) {
	total := f.Sent + f.Received
	nodes := [2]string{f.Src, f.Dst}
	groups := [2]string{"Internet", "Internet"}
	local := false
	for i, ip := range []string{f.Src, f.Dst} {
		if !q.local(ip) {
			nodes[i] = "@" + f.Country
			continue
		}
		local = true
		a := n.asset(ip, ts)
		groups[i] = a.Segment
		other, sent, received := f.Dst, f.Sent, f.Received
		if i == 1 {
			other, sent, received = f.Src, f.Received, f.Sent
		}
		a.Sent += sent
		a.Received += received
		a.Apps[f.App] += total
		a.Hours[min(23, int(float64(ts-q.From.UnixNano())/float64(q.To.Sub(q.From))*24))] += total
		peer := a.Peers[other]
		if peer == nil {
			peer = &Peer{}
			a.Peers[other] = peer
		}
		peer.Bytes += total
		if !q.local(other) {
			peer.Country, peer.Owner = f.Country, f.Owner
		}
	}
	if !local {
		return
	}
	for i, bytes := range []int64{f.Sent, f.Received} {
		from, to := groups[i], groups[1-i]
		if n.Matrix[from] == nil {
			n.Matrix[from] = map[string]int64{}
		}
		n.Matrix[from][to] += bytes
	}
	if nodes[0] > nodes[1] {
		nodes[0], nodes[1] = nodes[1], nodes[0]
	}
	if n.links[nodes] == nil {
		p := &Pair{From: nodes[0], To: nodes[1]}
		n.links[nodes] = p
		n.Pairs = append(n.Pairs, p)
	}
	n.links[nodes].Bytes += total
}

// A nil store uses the bounded EVE rings. Both paths use Traffic's complete
// flow preference, so a netflow and its final flow never double the volume.
func (s *Store) Network(ctx context.Context, q TrafficQuery, segments string, live *eve.Reader) (*Network, error) {
	n := &Network{Segments: segments, Live: s == nil, Assets: map[string]*Asset{}, Matrix: map[string]map[string]int64{}, links: map[[2]string]*Pair{}, first: map[string]int64{}}
	for item := range strings.SplitSeq(segments, ",") {
		name, cidr, _ := strings.Cut(item, "=")
		if p, err := netip.ParsePrefix(cidr); err == nil {
			n.prefixes = append(n.prefixes, segment{name, p})
			q.Home = append(q.Home, p)
		}
	}
	week := q.To.AddDate(0, 0, -7).UnixNano()
	alerts := map[string]map[string]int{}
	var rows []*trafficRow
	budget := reportBudget
	consume := func(ts int64, raw []byte) error {
		budget -= len(raw) + 1024
		if budget < 0 {
			return ErrTrafficSize
		}
		var e struct {
			trafficEvent
			Src  string `json:"src_ip"`
			Dst  string `json:"dest_ip"`
			Type string `json:"event_type"`
			DHCP struct {
				Host     string `json:"hostname"`
				Assigned string `json:"assigned_ip"`
				Client   string `json:"client_ip"`
			}
			Ether struct {
				Src string `json:"src_mac"`
				Dst string `json:"dest_mac"`
			}
		}
		if json.Unmarshal(raw, &e) != nil {
			return nil
		}
		if e.Type == "alert" && ts >= week {
			for _, ip := range []string{e.Src, e.Dst} {
				if q.local(ip) {
					if alerts[ip] == nil {
						alerts[ip] = map[string]int{}
					}
					alerts[ip][e.Alert.Signature]++
				}
			}
		}
		if ts < q.From.UnixNano() {
			return nil
		}
		switch e.Type {
		case "tls":
			if q.local(e.Src) && e.TLS.SNI != "" {
				n.asset(e.Src, ts).TLS[e.TLS.SNI] = true
			}
		case "dns", "mdns":
			if e.DNS.Type != "answer" && q.local(e.Src) {
				a := n.asset(e.Src, ts)
				if e.DNS.RRName != "" {
					a.DNS[trafficDomain(e.DNS.RRName)] = true
				}
				for _, question := range e.DNS.Queries {
					a.DNS[trafficDomain(question.RRName)] = true
				}
			}
			for _, a := range e.DNS.Answers {
				if q.local(a.Rdata) && a.RRName != "" {
					n.asset(a.Rdata, ts).Name = trafficDomain(a.RRName)
				}
			}
		case "dhcp":
			ip := e.DHCP.Assigned
			if ip == "" {
				ip = e.DHCP.Client
			}
			if ip == "" {
				ip = e.Src
			}
			if q.local(ip) && e.DHCP.Host != "" {
				n.asset(ip, ts).Name = e.DHCP.Host
			}
		case "alert", "flow", "netflow":
			for i, ip := range []string{e.Src, e.Dst} {
				if !q.local(ip) {
					continue
				}
				a := n.asset(ip, ts)
				if mac := []string{e.Ether.Src, e.Ether.Dst}[i]; mac != "" {
					a.MAC = mac
				}
				if e.Type == "alert" {
					a.Alerts++
				}
			}
			app := e.AppProto
			if e.NDPI.Proto != "" && !strings.EqualFold(e.NDPI.Proto, "unknown") {
				app = e.NDPI.Proto
			}
			rows = append(rows, &trafficRow{ts: ts, src: e.Src, dst: e.Dst, kind: e.Type, app: app, e: e.trafficEvent})
		}
		return nil
	}
	if s != nil {
		s.files.RLock()
		defer s.files.RUnlock()
		days, err := s.days()
		if err != nil {
			return nil, err
		}
		for _, d := range days {
			if d > q.To.UTC().Format(dayFormat) {
				break
			}
			db, err := s.open(d, false)
			if err != nil {
				return nil, err
			}
			err = func() error {
				defer db.Close()
				if d <= q.From.UTC().Format(dayFormat) {
					old, err := db.QueryContext(ctx, `SELECT src,dst,min(ts) FROM events WHERE ts<? AND kind IN ('flow','netflow','alert') GROUP BY src,dst`, q.From.UnixNano())
					if err != nil {
						return err
					}
					defer old.Close()
					for old.Next() {
						var src, dst string
						var ts int64
						if err := old.Scan(&src, &dst, &ts); err != nil {
							return err
						}
						for _, ip := range []string{src, dst} {
							if prior, ok := n.first[ip]; (!ok || ts < prior) && q.local(ip) {
								n.first[ip] = ts
							}
						}
						if len(n.first) > 500000 {
							return ErrTrafficSize
						}
					}
					if err := old.Err(); err != nil {
						return err
					}
					if d < q.From.UTC().Format(dayFormat) && d < q.To.AddDate(0, 0, -7).UTC().Format(dayFormat) {
						return nil
					}
				}
				events, err := db.QueryContext(ctx, `SELECT ts,raw FROM events WHERE ts>=? AND ts<? AND (ts>=? OR kind='alert') AND kind IN ('flow','netflow','alert','dns','dhcp','mdns','tls') ORDER BY ts,id`, min(week, q.From.UnixNano()), q.To.UnixNano(), q.From.UnixNano())
				if err != nil {
					return err
				}
				defer events.Close()
				for events.Next() {
					var ts int64
					var raw []byte
					if err := events.Scan(&ts, &raw); err != nil {
						return err
					}
					if err := consume(ts, raw); err != nil {
						return err
					}
				}
				return events.Err()
			}()
			if err != nil {
				return nil, err
			}
		}
	} else if live != nil {
		events := live.Recent(eve.Query{Since: time.Unix(0, min(week, q.From.UnixNano())), Limit: 10000})
		for i := len(events) - 1; i >= 0; i-- {
			e := events[i]
			if e.Time.Before(q.To) {
				if err := consume(e.Time.UnixNano(), e.Line); err != nil {
					return nil, err
				}
			}
		}
	}
	for ip, a := range n.Assets {
		a.Week = alerts[ip]
	}
	q.network = n
	_, err := summarize(ctx, q, rows, nil, nil)
	return n, err
}
