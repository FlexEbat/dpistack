package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/netip"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
)

// Cold daily databases on rotating disks can take longer to read after a
// rules reload. Leave time to send a response after the query deadline.
func historyContext(w http.ResponseWriter, r *http.Request) (context.Context, context.CancelFunc) {
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(105 * time.Second))
	return ctx, cancel
}

func (s *server) storeInfo(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Store == nil {
		writeJSON(w, 200, map[string]bool{"available": false})
		return
	}
	ctx, cancel := historyContext(w, r)
	defer cancel()
	info, err := s.cfg.Store.Info(ctx)
	if err != nil {
		writeError(w, 503, "event history unavailable")
		return
	}
	writeJSON(w, 200, info)
}

func (s *server) storedEvents(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Store == nil {
		writeJSON(w, 200, map[string]any{"available": false, "events": []eveEvent{}})
		return
	}
	v := r.URL.Query()
	if r.URL.Path == "/api/eve" {
		if since := v.Get("since"); since != "" {
			v.Set("from", since)
		}
		v.Del("since")
		// The extra inspection fields belong to the history endpoint.
		for _, name := range []string{"flow_id", "category", "raw"} {
			if v.Has(name) {
				writeError(w, 400, "invalid flow store filter: "+name)
				return
			}
		}
	}
	q, err := flowstore.ParseQuery(v)
	if err != nil {
		writeError(w, 400, err.Error())
		return
	}
	ctx, cancel := historyContext(w, r)
	defer cancel()
	page, err := s.cfg.Store.Search(ctx, q)
	if err != nil {
		writeError(w, 503, "event history unavailable")
		return
	}
	present := true
	if s.cfg.Eve != nil {
		page.Types = append(page.Types, s.cfg.Eve.Types()...)
		present = s.cfg.Eve.Present() || len(page.Events) > 0
	}
	writeJSON(w, 200, map[string]any{"available": true, "events": page.Events, "types": page.Types, "next_cursor": page.Cursor, "file_present": present})
}

func (s *server) trafficReport(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Store == nil {
		writeJSON(w, 200, map[string]bool{"available": false})
		return
	}
	v, parseErr := url.ParseQuery(r.URL.RawQuery)
	if parseErr != nil || !validTrafficParams(v) {
		writeError(w, 400, "invalid traffic filter")
		return
	}
	q := flowstore.TrafficQuery{
		Direction: v.Get("direction"), Apps: v["app"], Countries: v["country"],
		Encrypted: v.Get("encrypted"), Alerts: v.Get("alerts"), Text: strings.ToLower(v.Get("q")), Sort: v.Get("sort"),
	}
	var err error
	if v.Has("offset") {
		q.Offset, err = strconv.Atoi(v.Get("offset"))
	}
	from, a := time.Parse(time.RFC3339, v.Get("from"))
	to, b := time.Parse(time.RFC3339, v.Get("to"))
	if err != nil || q.Offset < 0 || a != nil || b != nil || from.Year() < 1970 || to.Year() > 2200 || !from.Before(to) || to.Sub(from) > 366*24*time.Hour ||
		!slices.Contains([]string{"", "in", "out"}, q.Direction) || !slices.Contains([]string{"", "yes", "no"}, q.Encrypted) ||
		(q.Alerts != "" && q.Alerts != "yes") || (q.Sort != "" && q.Sort != "bytes") || len(q.Text) > 512 {
		writeError(w, 400, "invalid traffic filter")
		return
	}
	q.From, q.To = from, to
	ctx, cancel := s.beginReport(w, r)
	if cancel == nil {
		writeError(w, 503, "traffic unavailable")
		return
	}
	defer cancel()
	s.networkSettings(ctx, &q)
	out, err := s.cfg.Store.Traffic(ctx, q)
	if errors.Is(err, flowstore.ErrTrafficSize) {
		writeError(w, 413, err.Error())
		return
	}
	if err != nil {
		writeError(w, 503, "traffic unavailable")
		return
	}
	writeJSON(w, 200, out)
}

// Bound the combined memory use of Traffic and Network on a single sensor.
// Waiting for another report consumes the same deadline as the query.
func (s *server) beginReport(w http.ResponseWriter, r *http.Request) (context.Context, func()) {
	ctx, cancel := historyContext(w, r)
	select {
	case s.reportSlot <- struct{}{}:
		return ctx, func() { <-s.reportSlot; cancel() }
	case <-ctx.Done():
		cancel()
		return nil, nil
	}
}

func validTrafficParams(v url.Values) bool {
	for key, values := range v {
		switch key {
		case "country":
			for i, value := range values {
				code := strings.ToUpper(value)
				if len(code) != 2 || code[0] < 'A' || code[0] > 'Z' || code[1] < 'A' || code[1] > 'Z' {
					return false
				}
				values[i] = code
			}
		case "app":
			for _, value := range values {
				if value == "" || len(value) > 256 {
					return false
				}
			}
		case "from", "to", "direction", "encrypted", "alerts", "q", "sort", "offset":
			if len(values) != 1 {
				return false
			}
		default:
			return false
		}
	}
	return true
}

func (s *server) networkSettings(ctx context.Context, q *flowstore.TrafficQuery) string {
	segments := ""
	home := "auto"
	if s.cfg.Ctl != nil {
		var cfg struct{ Keys []struct{ Key, Value string } }
		raw, _ := s.cfg.Ctl.SettingsList(ctx)
		if json.Unmarshal(raw, &cfg) == nil {
			for _, k := range cfg.Keys {
				if k.Key == "NET_SEGMENTS" {
					segments = k.Value
				}
				if k.Key == "HOME_NET" && k.Value != "" {
					home = k.Value
				}
			}
		}
	}
	if home == "auto" {
		home = "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
	}
	for _, cidr := range strings.Split(home, ",") {
		if p, err := netip.ParsePrefix(strings.TrimSpace(cidr)); err == nil {
			q.Home = append(q.Home, p)
		} else if ip, err := netip.ParseAddr(strings.TrimSpace(cidr)); err == nil {
			q.Home = append(q.Home, netip.PrefixFrom(ip, ip.BitLen()))
		}
	}
	if s.geo != nil {
		q.Lookup = func(ip netip.Addr) (string, string) {
			info := s.geo.Lookup(ip)
			owner := info.Org
			if info.ASN != 0 {
				owner = strings.TrimSpace(fmt.Sprintf("AS%d %s", info.ASN, owner))
			}
			return info.Country, owner
		}
	}
	return segments
}
