package api

import (
	"github.com/FlexEbat/dpistack/panel/internal/auth"

	"encoding/json"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

// The Alert Center. It sits beside GET /api/alerts, the feed
// of status changes, which stays as it is. The routes run one verb each and send its
// JSON on as it is; the verb is the only writer of alerts-state.json.
var (
	alertKey      = regexp.MustCompile(`^(behaviour:(device|country|scan|dns|upload|beacon|tls):[a-f0-9:.]{2,45}|watch:[a-z0-9_.-]{1,64}|monitor:(ping|tcp|dns|https?|snmp):[A-Za-z0-9_-]{1,32}|sid:[0-9]{1,10})$`)
	alertNote     = regexp.MustCompile(`^[A-Za-z0-9 ._:/@+,=-]{0,80}$`)
	alertStates   = map[string]bool{"new": true, "acknowledged": true, "snoozed": true, "resolved": true}
	alertSources  = map[string]bool{"behaviour": true, "monitor": true, "watchdog": true, "suricata": true}
	alertSeverity = map[string]bool{"crit": true, "warn": true, "info": true}
	alertDur      = map[string]bool{"1h": true, "4h": true, "24h": true, "7d": true}
	alertUser     = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._@-]{0,31}$`)
)

// alertCenterList handles GET /api/alert-center?state=&source=&severity=&assignee=.
// assignee is a user name, "mine" (the user asking) or "none".
func (s *server) alertCenterList(w http.ResponseWriter, r *http.Request) {
	q, perr := url.ParseQuery(r.URL.RawQuery) // a query that does not parse is refused, not half read
	state, source, sev, asg := q.Get("state"), q.Get("source"), q.Get("severity"), q.Get("assignee")
	if asg == "mine" {
		asg = who(r).Name
	}
	if perr != nil || (state != "" && !alertStates[state]) || (source != "" && !alertSources[source]) || (sev != "" && !alertSeverity[sev]) ||
		(asg != "" && asg != "none" && !alertUser.MatchString(asg)) {
		writeError(w, http.StatusBadRequest, "bad filter: state is new, acknowledged, snoozed or resolved; source is watchdog, monitor, behaviour or suricata; severity is crit, warn or info; assignee is a user name, mine or none")
		return
	}
	period := q.Get("range")
	switch period {
	case "", "1h", "6h", "24h", "7d":
	default:
		writeError(w, 400, "invalid alert range")
		return
	}
	out, err := s.cfg.Ctl.AlertsList(r.Context(), state, source, sev, asg, period)
	if err != nil {
		opError(w, err)
		return
	}
	passJSON(w, out)
}

// alertCenterHistory handles GET /api/alert-center/history?limit=.
func (s *server) alertCenterHistory(w http.ResponseWriter, r *http.Request) {
	limit := 0
	q, perr := url.ParseQuery(r.URL.RawQuery)
	if perr != nil {
		writeError(w, http.StatusBadRequest, "the query does not parse")
		return
	}
	if v := q.Get("limit"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 500 {
			writeError(w, http.StatusBadRequest, "limit is a number from 1 to 500")
			return
		}
		limit = n
	}
	out, err := s.cfg.Ctl.AlertsHistory(r.Context(), limit)
	if err != nil {
		opError(w, err)
		return
	}
	passJSON(w, out)
}

// alertCenterAct handles POST /api/alert-center with {action, key, for, note, to}.
// assign needs to (a user of the panel, or "me"); unassign takes nothing more.
func (s *server) alertCenterAct(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Action string `json:"action"`
		Key    string `json:"key"`
		For    string `json:"for"`
		Note   string `json:"note"`
		To     string `json:"to"`
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, `the body is {"action":"ack|snooze|resolve|reopen|assign|unassign","key":"watch:disk.free","for":"1h","note":"","to":"user"}`)
		return
	}
	if body.To != "" && body.Action != "assign" {
		writeError(w, http.StatusBadRequest, "to is only for assign")
		return
	}
	switch body.Action {
	case "note", "ack", "resolve", "reopen", "unassign":
		if body.For != "" {
			writeError(w, http.StatusBadRequest, "for is only for snooze")
			return
		}
	case "snooze":
		if !alertDur[body.For] {
			writeError(w, http.StatusBadRequest, "snooze for 1h, 4h, 24h or 7d")
			return
		}
	case "assign":
		if body.For != "" {
			writeError(w, http.StatusBadRequest, "for is only for snooze")
			return
		}
		if body.To == "me" {
			body.To = who(r).Name
		}
		if !alertUser.MatchString(body.To) {
			writeError(w, http.StatusBadRequest, "assign needs to: a user of the panel, or me")
			return
		}
		if _, found, err := s.users.Find(body.To); err != nil || !found {
			writeError(w, http.StatusNotFound, "no such user")
			return
		}
	default:
		writeError(w, http.StatusBadRequest, "action is ack, snooze, resolve, reopen, assign or unassign")
		return
	}
	if !alertKey.MatchString(body.Key) {
		writeError(w, http.StatusBadRequest, "key is watch:<check>, monitor:<kind>:<name>, behaviour:<check>:<host> or sid:<number>")
		return
	}
	if !alertNote.MatchString(body.Note) || (body.Action == "note" && strings.TrimSpace(body.Note) == "") {
		writeError(w, http.StatusBadRequest, "the note is 80 characters of letters, digits and . _ : / @ + , = -")
		return
	}
	if body.Action == "assign" || body.Action == "unassign" {
		detail := body.Action + " " + body.Key
		if body.To != "" {
			detail += " to " + body.To
		}
		auditDetail(r, detail)
		if _, err := s.cfg.Ctl.AlertsAssign(r.Context(), body.Key, body.To, body.Note, who(r).Name); err != nil {
			opError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
		return
	}
	auditDetail(r, body.Action+" "+body.Key)
	if _, err := s.cfg.Ctl.AlertsAct(r.Context(), body.Action, body.Key, body.For, body.Note, who(r).Name); err != nil {
		opError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *server) alertDeliveries(w http.ResponseWriter, r *http.Request) {
	out, err := s.cfg.Ctl.AlertDeliveries(r.Context())
	if err != nil {
		opError(w, err)
		return
	}
	passJSON(w, out)
}
func (s *server) alertTest(w http.ResponseWriter, r *http.Request) {
	if !who(r).Has(auth.PermTestsRun) {
		writeError(w, http.StatusForbidden, "permission denied")
		return
	}
	var b struct {
		Channel string `json:"channel"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&b) != nil {
		writeError(w, 400, "expected channel")
		return
	}
	switch b.Channel {
	case "log", "tg", "mail", "webhook", "syslog":
	default:
		writeError(w, 400, "invalid delivery channel")
		return
	}
	auditDetail(r, "channel test "+b.Channel)
	if err := s.cfg.Ctl.AlertTest(r.Context(), b.Channel); err != nil {
		opError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *server) behaviourReport(w http.ResponseWriter, r *http.Request) {
	status := s.cfg.Store.BehaviourStatus()
	type check struct {
		Name    string `json:"name"`
		Enabled bool   `json:"enabled"`
		Count   int    `json:"count"`
		Detail  string `json:"detail"`
		Latest  string `json:"latest"`
		Key     string `json:"key"`
	}
	checks := []check{}
	for _, name := range []string{"device", "country", "scan", "dns", "upload", "beacon", "tls"} {
		checks = append(checks, check{Name: name, Enabled: status.Enabled[name]})
	}
	if s.cfg.Ctl != nil {
		data, err := s.cfg.Ctl.AlertsList(r.Context(), "", "behaviour", "", "", "")
		var list struct {
			Alerts []struct {
				Key, Detail string
				Last        string `json:"last_seen"`
				Count       int    `json:"count_24h"`
				Cleared     bool
			}
		}
		if err != nil || json.Unmarshal(data, &list) != nil {
			writeError(w, http.StatusServiceUnavailable, "behaviour findings unavailable")
			return
		}
		for _, a := range list.Alerts {
			if a.Cleared {
				continue
			}
			for i, c := range checks {
				if !strings.HasPrefix(a.Key, "behaviour:"+c.Name+":") {
					continue
				}
				checks[i].Count += a.Count
				if a.Last > c.Latest {
					checks[i].Latest = a.Last
					checks[i].Key = a.Key
					checks[i].Detail = a.Detail
				}
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"available": status.Available, "geo": status.Geo, "checks": checks})
}
