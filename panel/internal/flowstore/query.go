package flowstore

import (
	"context"
	"encoding/json"
	"fmt"
	"net/netip"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// The JSON operator keeps the decimal token even above SQLite's signed
// integer range. Extracting a number as REAL would merge adjacent IDs.
const flowIDExpr = `trim(raw -> '$.flow_id', '"')`

// Page uses event time plus the stable primary key within that UTC day.
// A later insert at the head cannot shift an older page.
type Event struct {
	ID           int64           `json:"id"`
	Type         string          `json:"type"`
	Time         string          `json:"time"`
	Event        json.RawMessage `json:"event"`
	Raw          string          `json:"raw,omitempty"`
	SuppressedBy string          `json:"suppressed_by,omitempty"`
}
type Page struct {
	Events []Event  `json:"events"`
	Cursor string   `json:"next_cursor,omitempty"`
	Types  []string `json:"types"`
}
type Query struct {
	where     []string
	args      []any
	from, to  time.Time
	limit     int
	cursorDay string
	raw       bool
}

func (q *Query) add(clause string, args ...any) {
	q.where = append(q.where, clause)
	q.args = append(q.args, args...)
}

func ParseQuery(v url.Values) (Query, error) {
	q := Query{limit: 50}
	for key, list := range v {
		bad := fmt.Errorf("invalid flow store filter: %s", key)
		if len(list) != 1 || len([]rune(list[0])) > 256 {
			return q, bad
		}
		val := strings.TrimSpace(list[0])
		if val == "" {
			continue
		}
		switch key {
		case "from", "to":
			t, err := time.Parse(time.RFC3339Nano, val)
			if err != nil || !time.Unix(0, t.UnixNano()).Equal(t) {
				return q, bad
			}
			if key == "from" {
				q.from = t.UTC()
				q.add("ts>=?", t.UnixNano())
			} else {
				q.to = t.UTC()
				q.add("ts<?", t.UnixNano())
			}
		case "limit", "port", "sid", "sev":
			n, err := strconv.ParseUint(val, 10, 32)
			if err != nil || n == 0 {
				return q, bad
			}
			switch key {
			case "limit":
				if n > 500 {
					return q, bad
				}
				q.limit = int(n)
			case "port":
				if n > 65535 {
					return q, bad
				}
				q.add("(sport=? OR dport=?)", n, n)
			case "sid":
				q.add("sid=?", n)
			case "sev":
				if n > 3 {
					return q, bad
				}
				q.add("sev=?", n)
			}
		case "cursor":
			a, b, ok := strings.Cut(val, ":")
			ts, err := strconv.ParseInt(a, 10, 64)
			id, e := strconv.ParseInt(b, 10, 64)
			if !ok || err != nil || e != nil || id <= 0 {
				return q, bad
			}
			q.cursorDay = time.Unix(0, ts).UTC().Format(dayFormat)
			q.add("(ts,id)<(?,?)", ts, id)
		case "src", "dst", "ip":
			a, err := netip.ParseAddr(val)
			if err != nil || a.Zone() != "" {
				return q, bad
			}
			if key == "ip" {
				q.add("(src=? OR dst=?)", a.String(), a.String())
			} else {
				q.add(key+"=?", a.String())
			}
		case "raw":
			if val != "true" && val != "false" {
				return q, bad
			}
			q.raw = val == "true"
		case "flow_id":
			id, err := strconv.ParseUint(val, 10, 64)
			if err != nil {
				return q, bad
			}
			q.add(flowIDExpr+"=?", strconv.FormatUint(id, 10))
		case "category":
			q.add("instr(lower(json_extract(raw,'$.alert.category')),lower(?))>0", val)
		case "type":
			q.add("kind=?", val)
		case "q":
			q.add("instr(lower(raw),lower(?))>0", val)
		case "app":
			q.add("(? COLLATE NOCASE IN (app,ndpi,proto))", val)
		case "sni", "domain", "host":
			q.add("instr(lower("+key+"),lower(?))>0", val)
		case "country":
			if len(val) != 2 {
				return q, bad
			}
			q.add("country=?", strings.ToUpper(val))
		case "suppressed":
			switch val {
			case "true":
				q.add("mark<>''")
			case "false":
				q.add("mark=''")
			default:
				return q, bad
			}
		default:
			return q, bad
		}
	}
	if !q.from.IsZero() && !q.to.IsZero() && !q.from.Before(q.to) {
		return q, fmt.Errorf("from must precede to")
	}
	return q, nil
}

// Open only intersecting days, newest first. Sequential reads avoid
// SQLite's attachment limit even with years of daily files.
func (s *Store) Search(ctx context.Context, q Query) (Page, error) {
	s.files.RLock()
	defer s.files.RUnlock()
	out := Page{Events: []Event{}, Types: []string{}}
	days, err := s.days()
	if err != nil {
		return out, err
	}
	types := map[string]bool{}
	where := ""
	if len(q.where) > 0 {
		where = " WHERE " + strings.Join(q.where, " AND ")
	}
	var cursor string
	for i := len(days) - 1; i >= 0; i-- {
		day := days[i]
		if !q.from.IsZero() && day < q.from.Format(dayFormat) {
			break
		}
		if q.cursorDay != "" && day > q.cursorDay || !q.to.IsZero() && day > q.to.Format(dayFormat) {
			continue
		}
		db, err := s.open(day, false)
		if err != nil {
			return out, err
		}
		rows, err := db.QueryContext(ctx, "SELECT id,ts,kind,mark,raw FROM events"+where+" ORDER BY ts DESC,id DESC LIMIT ?", append(q.args, q.limit+1-len(out.Events))...)
		if err != nil {
			db.Close()
			return out, err
		}
		for rows.Next() {
			if len(out.Events) == q.limit {
				out.Cursor = cursor
				break
			}
			var e Event
			var ts int64
			var raw string
			if err = rows.Scan(&e.ID, &ts, &e.Type, &e.SuppressedBy, &raw); err != nil {
				rows.Close()
				db.Close()
				return out, err
			}
			e.Event = json.RawMessage(raw)
			if q.raw {
				e.Raw = raw
			}
			e.Time = stamp(ts)
			types[e.Type] = true
			cursor = fmt.Sprintf("%d:%d", ts, e.ID)
			out.Events = append(out.Events, e)
		}
		rows.Close()
		db.Close()
		if err = rows.Err(); err != nil {
			return out, err
		}
		if out.Cursor != "" {
			break
		}
	}
	for typ := range types {
		out.Types = append(out.Types, typ)
	}
	sort.Strings(out.Types)
	return out, nil
}

// PacketEvents only matches connection records at the exact displayed
// timestamp. Fetch one extra row so callers can reject ambiguous results.
func (s *Store) PacketEvents(ctx context.Context, id string, at time.Time) ([]Event, error) {
	q := Query{from: at.UTC(), to: at.UTC(), limit: 4}
	q.add("ts=? AND kind IN ('flow','netflow') AND "+flowIDExpr+"=?", at.UnixNano(), id)
	page, err := s.Search(ctx, q)
	return page.Events, err
}
