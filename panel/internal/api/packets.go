package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/audit"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

func (s *server) packetStatus(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Ctl != nil {
		ring, err := s.cfg.Ctl.PacketRing(r.Context())
		if err == nil {
			writeJSON(w, http.StatusOK, ring)
			return
		}
	}
	writeError(w, http.StatusServiceUnavailable, "packet ring unavailable")
}

type packetTimes struct{ Start, End string }
type packetEvent struct {
	ID            json.Number `json:"flow_id"`
	Type          string      `json:"event_type"`
	Src           string      `json:"src_ip"`
	Dst           string      `json:"dest_ip"`
	Sport         int         `json:"src_port"`
	Dport         int         `json:"dest_port"`
	Proto         string
	Flow, Netflow packetTimes
}

func packetTime(v string) int64 {
	for _, layout := range []string{time.RFC3339Nano, "2006-01-02T15:04:05-0700"} {
		if t, err := time.Parse(layout, v); err == nil && time.Unix(0, t.UnixNano()).Equal(t) {
			return t.UnixNano()
		}
	}
	return 0
}

func (e packetEvent) filter() (ctl.PacketFilter, bool) {
	times := e.Flow
	if e.Type == "netflow" {
		times = e.Netflow
	}
	a, ae := netip.ParseAddr(e.Src)
	b, be := netip.ParseAddr(e.Dst)
	f := ctl.PacketFilter{Src: a.String(), Dst: b.String(), Sport: e.Sport, Dport: e.Dport, Proto: strings.ToUpper(e.Proto), Start: packetTime(times.Start), End: packetTime(times.End)}
	return f, ae == nil && be == nil && a.Zone() == "" && b.Zone() == "" && a.BitLen() == b.BitLen() && f.Sport > 0 && f.Sport <= 65535 && f.Dport > 0 && f.Dport <= 65535 && (f.Proto == "TCP" || f.Proto == "UDP") && f.Start > 0 && f.End >= f.Start
}

// Netflow emits two directions sharing one ID. Only combine records with
// identical endpoints and protocol, preferring the complete flow's bounds.
func packetMatch(events []packetEvent) (ctl.PacketFilter, bool) {
	var result ctl.PacketFilter
	complete := false
	for i, e := range events {
		f, ok := e.filter()
		if !ok {
			return result, false
		}
		if i == 0 {
			result = f
			complete = e.Type == "flow"
			continue
		}
		if result.Proto != f.Proto {
			return result, false
		}
		same := result.Src == f.Src && result.Dst == f.Dst && result.Sport == f.Sport && result.Dport == f.Dport
		reverse := result.Src == f.Dst && result.Dst == f.Src && result.Sport == f.Dport && result.Dport == f.Sport
		if !same && !reverse {
			return result, false
		}
		if e.Type == "flow" {
			if complete && result != f {
				return result, false
			}
			result = f
			complete = true
		} else if !complete {
			result.Start = min(result.Start, f.Start)
			result.End = max(result.End, f.End)
		}
	}
	return result, len(events) > 0 && len(events) <= 3
}

func (s *server) packetFlow(ctx context.Context, id string, at time.Time) (ctl.PacketFilter, bool, error) {
	var candidates []packetEvent
	add := func(raw []byte) {
		var e packetEvent
		if json.Unmarshal(raw, &e) == nil && e.ID.String() == id && (e.Type == "flow" || e.Type == "netflow") {
			candidates = append(candidates, e)
		}
	}
	if s.cfg.Store != nil {
		rows, err := s.cfg.Store.PacketEvents(ctx, id, at)
		if err != nil {
			return ctl.PacketFilter{}, false, err
		}
		for _, row := range rows {
			add(row.Event)
		}
	} else if s.cfg.Eve != nil {
		for _, row := range s.cfg.Eve.Recent(eve.Query{Type: "flow", Since: at, Limit: 500}) {
			if row.Time.Equal(at) {
				add(row.Line)
			}
		}
	}
	f, ok := packetMatch(candidates)
	return f, ok, nil
}

// Only one bounded export per process. Buffering allows a clean JSON error
// on a rotated file or size refusal before sending any packet bytes.
var exporting atomic.Bool

func (s *server) packetDownload(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	var b struct {
		ID   string `json:"flow_id"`
		Time string `json:"time"`
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	d.DisallowUnknownFields()
	if d.Decode(&b) != nil || d.Decode(new(any)) != io.EOF {
		writeError(w, http.StatusBadRequest, "invalid flow reference")
		return
	}
	id, err := strconv.ParseUint(b.ID, 10, 64)
	at, tErr := time.Parse(time.RFC3339Nano, b.Time)
	if err != nil || id == 0 || strconv.FormatUint(id, 10) != b.ID || tErr != nil || at.Year() < 1970 || at.Year() > 2200 {
		writeError(w, http.StatusBadRequest, "invalid flow reference")
		return
	}
	auditDetail(r, fmt.Sprintf("flow_id=%s time=%s", b.ID, at.UTC().Format(time.RFC3339Nano)))
	if s.cfg.Ctl == nil || s.cfg.Audit == nil || actorOf(r) == nil {
		writeError(w, http.StatusServiceUnavailable, "packet export unavailable")
		return
	}
	if !exporting.CompareAndSwap(false, true) {
		writeError(w, http.StatusTooManyRequests, "another packet export is running")
		return
	}
	defer exporting.Store(false)
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	f, ok, err := s.packetFlow(ctx, b.ID, at)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "packet export unavailable")
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "flow or exact capture times unavailable")
		return
	}
	data, err := s.cfg.Ctl.ExportPackets(ctx, f)
	if errors.Is(err, ctl.ErrNoPackets) {
		writeError(w, http.StatusNotFound, "no retained packets for this flow")
		return
	}
	if errors.Is(err, ctl.ErrPacketLimit) {
		writeError(w, http.StatusRequestEntityTooLarge, "packet export exceeds 64 MiB")
		return
	}
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "packet export unavailable")
		return
	}
	// Commit the audit record before releasing sensitive data.
	a := actorOf(r)
	o, _ := r.Context().Value(ctxKey{}).(origin)
	if err := s.cfg.Audit.Write(audit.Entry{User: who(r).Name, IP: o.client.String(), Action: "POST /api/pcap", Target: r.URL.Path, Result: audit.ResultOK, Detail: a.detail}); err != nil {
		writeError(w, http.StatusServiceUnavailable, "packet export unavailable")
		return
	}
	a.recorded = true
	w.Header().Set("Content-Type", "application/vnd.tcpdump.pcap")
	w.Header().Set("Content-Disposition", `attachment; filename="flow-`+b.ID+`.pcap"`)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	_, _ = w.Write(data)
}
