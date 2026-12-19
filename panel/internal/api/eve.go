package api

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

const (
	eveDefault = 50
	eveMax     = 500 // section 4.8: limit up to 500
)

// evePollEvery is how often a stream looks at the file. A variable so tests
// need not wait a second.
var evePollEvery = time.Second

var eveType = regexp.MustCompile(`^[a-z0-9_]{1,32}$`)

const eveOff = "event view is off (EVE_FILE=no)"

// eveEvent is one event as the screen gets it: the line itself is kept
// intact under "event".
type eveEvent struct {
	SuppressedBy string          `json:"suppressed_by,omitempty"`
	ID           uint64          `json:"id"`
	Type         string          `json:"type"`
	Time         string          `json:"time,omitempty"`
	Event        json.RawMessage `json:"event"`
}

func toEveEvent(e eve.Event) eveEvent {
	out := eveEvent{ID: e.ID, Type: e.Type, Event: json.RawMessage(e.Line)}
	if !e.Time.IsZero() {
		out.Time = e.Time.UTC().Format(time.RFC3339Nano)
	}
	return out
}

// eveQuery reads ?type=, ?q= and ?since= (the limit is separate); a bad
// value is a sentence for the screen, not a silent default.
func eveQuery(r *http.Request) (eve.Query, string) {
	var q eve.Query
	v := r.URL.Query()
	q.Type = v.Get("type")
	if q.Type != "" && !eveType.MatchString(q.Type) {
		return q, "type: lowercase Latin letters, digits and _ (up to 32 characters)"
	}
	q.Text = strings.TrimSpace(v.Get("q"))
	if len([]rune(q.Text)) > 100 {
		return q, "q: at most 100 characters"
	}
	if raw := v.Get("since"); raw != "" {
		t, err := time.Parse(time.RFC3339Nano, raw)
		if err != nil {
			return q, "since: a time in RFC 3339 format, for example 2026-10-15T10:00:00Z"
		}
		q.Since = t
	}
	return q, ""
}

// eveList handles GET /api/eve?type=&q=&since=&limit=.
//
// With EVE_FILE=no the answer says the viewer is off (available false); an
// empty list would read as "no events", which is a different statement.
func (s *server) eveList(w http.ResponseWriter, r *http.Request) {
	limit := eveDefault
	if raw := r.URL.Query().Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > eveMax {
			writeError(w, http.StatusBadRequest, "limit: an integer from 1 to "+strconv.Itoa(eveMax))
			return
		}
		limit = n
	}
	q, bad := eveQuery(r)
	if bad != "" {
		writeError(w, http.StatusBadRequest, bad)
		return
	}
	q.Limit = limit
	if s.cfg.Store != nil {
		s.storedEvents(w, r)
		return
	}

	if s.cfg.Eve == nil {
		writeJSON(w, http.StatusOK, map[string]any{"available": false, "reason": eveOff, "events": []eveEvent{}})
		return
	}
	if err := s.cfg.Eve.Poll(); err != nil {
		writeError(w, http.StatusInternalServerError, "could not read eve.json: "+err.Error())
		return
	}
	events := []eveEvent{}
	for _, e := range s.cfg.Eve.Recent(q) {
		events = append(events, toEveEvent(e))
	}
	s.markExceptions(r.Context(), events)
	writeJSON(w, http.StatusOK, map[string]any{
		"available":    true,
		"file_present": s.cfg.Eve.Present(),
		"types":        s.cfg.Eve.Types(),
		"events":       events,
	})
}

// eveStream handles GET /api/eve/stream?type=: Server-Sent Events with the
// events that arrive after the connection was made, of the chosen type
// only. It counts against the same cap as log streams.
func (s *server) eveStream(w http.ResponseWriter, r *http.Request) {
	typ := r.URL.Query().Get("type")
	if typ != "" && !eveType.MatchString(typ) {
		writeError(w, http.StatusBadRequest, "type: lowercase Latin letters, digits and _ (up to 32 characters)")
		return
	}
	if s.cfg.Eve == nil {
		writeError(w, http.StatusConflict, eveOff)
		return
	}
	if !s.takeStream() {
		writeError(w, http.StatusTooManyRequests, "too many open streams, close the extra tabs")
		return
	}
	defer s.streams.Add(-1)

	// Catch up with the file first, so that only what comes later is sent.
	if err := s.cfg.Eve.Poll(); err != nil {
		writeError(w, http.StatusInternalServerError, "could not read eve.json: "+err.Error())
		return
	}
	cursor := s.cfg.Eve.LastID()

	st := &sse{w: w, rc: http.NewResponseController(w)}
	st.begin()
	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	defer st.finish()

	poll := time.NewTicker(evePollEvery)
	defer poll.Stop()
	ping := time.NewTicker(pingEvery)
	defer ping.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ping.C:
			if err := st.write(": ping\n\n"); err != nil {
				return
			}
		case <-poll.C:
			if err := s.cfg.Eve.Poll(); err != nil {
				_ = st.write("event: error\ndata: " + errText(err) + "\n\n")
				return
			}
			// Every type is read so the cursor moves past events of other
			// types too; the choice of type is applied when sending.
			var batch []eveEvent
			for _, e := range s.cfg.Eve.After(cursor, "") {
				cursor = e.ID
				if typ != "" && e.Type != typ {
					continue
				}
				batch = append(batch, toEveEvent(e))
			}
			s.markExceptions(ctx, batch)
			for _, e := range batch {
				data, err := json.Marshal(e)
				if err != nil {
					continue
				}
				if err := st.write(fmt.Sprintf("id: %d\ndata: %s\n\n", e.ID, data)); err != nil {
					return
				}
			}
		}
	}
}

// Match a batch with the same historical intervals used by the watchdog.
// Keep the original EVE JSON intact, including large integer flow IDs.
func (s *server) markExceptions(ctx context.Context, events []eveEvent) {
	if s.cfg.Ctl == nil {
		return
	}
	var lines []byte
	var alerts []*eveEvent
	for i := range events {
		if events[i].Type == "alert" {
			alerts = append(alerts, &events[i])
			lines = append(lines, events[i].Event...)
			lines = append(lines, '\n')
		}
	}
	if len(alerts) == 0 {
		return
	}
	marks, err := s.cfg.Ctl.ExceptionMarks(ctx, lines)
	if err != nil || len(marks) != len(alerts) {
		return
	}
	for i, id := range marks {
		alerts[i].SuppressedBy = id
	}
}
