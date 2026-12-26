package api

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
)

type aiObject = map[string]any
type aiArgs = map[string]string
type aiTool struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Fields      string `json:"fields"`
	Required    string `json:"required"`
	Path        string `json:"path"`
	Action      bool   `json:"action"`
	Enabled     bool   `json:"enabled"`
}

var catalogue = []aiTool{
	{"summary", "Sensor and alert summary", "", "", "summary", false, true},
	{"list_alerts", "Filter the Alert Center queue", "state source severity range assignee limit", "", "alerts", false, true},
	{"get_alert", "Inspect one Alert Center key", "id", "id", "alerts/{id}", false, true},
	{"search_events", "Search stored network events", "from to ip src dst port sid sev type q app country domain sni flow_id limit", "", "events", false, true},
	{"get_flow", "Events for a decimal flow ID", "id from to limit", "id", "flows/{id}", false, true},
	{"top_talkers", "Top hosts, applications and countries by bytes", "from to limit", "", "top", false, true},
	{"host_summary", "Asset and traffic for an IP", "ip from to", "ip", "hosts/{ip}", false, true},
	{"rule_lookup", "Rule description and state by SID", "sid", "sid", "rules/{sid}", false, true},
	{"system_status", "Component and health check status", "", "", "status", false, true},
	{"geo_lookup", "Local country and network owner lookup", "ip", "ip", "geo/{ip}", false, true},
	{"local_rules", "Review local signatures", "", "", "rules/local", false, true},
	{"exceptions", "List exception scopes and expiry", "limit", "", "exceptions", false, true},
	{"run_check", "Request a built-in disk, clock or capture freshness check", "check", "check", "", true, false},
	{"propose_exception", "Suggest a temporary panel suppression for one source IP", "sid ip days note", "sid ip days note", "", true, true},
	{"propose_block", "Suggest a temporary IPS block for one IP", "ip days note", "ip days note", "", true, false},
	{"propose_rule", "Suggest one local alert rule for review", "rule", "rule", "", true, false},
}

type aiProposal struct {
	ID       string    `json:"id"`
	Tool     string    `json:"tool"`
	Args     aiArgs    `json:"args"`
	Token    string    `json:"token"`
	Owner    string    `json:"owner"`
	TokenID  string    `json:"tokenId"`
	Expires  time.Time `json:"expires"`
	State    string    `json:"state"`
	Result   string    `json:"result,omitempty"`
	Reviewer string    `json:"reviewer,omitempty"`
	Revision int       `json:"revision"`
}
type aiFile struct {
	Enabled   map[string]bool
	Auto      bool
	Proposals []aiProposal
}
type aiState struct {
	mu    sync.Mutex
	calls map[string][]time.Time
}

func aiScope(scope string) bool { return scope == "ai:read" || scope == "ai:propose" }
func aiHTTPS(r *http.Request) bool {
	o, _ := r.Context().Value(ctxKey{}).(origin)
	return r.TLS != nil || o.peer.IsLoopback() && r.Header.Get("X-Forwarded-Proto") == "https"
}
func aiAddresses(list []string) bool {
	if len(list) > 32 {
		return false
	}
	for _, v := range list {
		if strings.Contains(v, "%") {
			return false
		}
		if _, e := netip.ParsePrefix(v); e != nil {
			if _, e = netip.ParseAddr(v); e != nil {
				return false
			}
		}
	}
	return true
}
func aiAllowed(ip netip.Addr, list []string) bool {
	if len(list) == 0 {
		return true
	}
	for _, v := range list {
		if a, e := netip.ParseAddr(v); e == nil && a.Unmap() == ip.Unmap() {
			return true
		}
		if p, e := netip.ParsePrefix(v); e == nil && p.Contains(ip) {
			return true
		}
	}
	return false
}
func (s *server) aiRate(id string) bool {
	s.ai.mu.Lock()
	defer s.ai.mu.Unlock()
	now := s.cfg.Now()
	if s.ai.calls == nil {
		s.ai.calls = map[string][]time.Time{}
	}
	for k, ts := range s.ai.calls {
		for len(ts) > 0 && !ts[0].After(now.Add(-time.Minute)) {
			ts = ts[1:]
		}
		if len(ts) == 0 {
			delete(s.ai.calls, k)
		} else {
			s.ai.calls[k] = ts
		}
	}
	if len(s.ai.calls[id]) >= 60 {
		return false
	}
	s.ai.calls[id] = append(s.ai.calls[id], now)
	return true
}
func (s *server) aiRoutes(m *http.ServeMux) {
	for _, path := range []string{"/mcp", "/api/ai/v1", "/api/ai/v1/"} {
		m.HandleFunc(path, s.aiExternal)
	}
	if s.cfg.DisableAI {
		m.HandleFunc("/api/ai/", http.NotFound)
		return
	}
	for _, path := range []string{"GET /api/ai/tools", "PUT /api/ai/tools", "GET /api/ai/activity", "GET /api/ai/proposals", "POST /api/ai/proposals/{id}/{decision}"} {
		m.HandleFunc(path, s.need(auth.PermAI, s.aiPanel))
	}
}
func (s *server) aiPath() string {
	if s.cfg.PrefsFile == "" {
		return ""
	}
	return filepath.Join(filepath.Dir(s.cfg.PrefsFile), "ai-proposals.json")
}

// Caller holds mu. Never silently replace unreadable policy with defaults.
func (s *server) aiLoad() (aiFile, error) {
	f := aiFile{Enabled: map[string]bool{}}
	for _, t := range catalogue {
		f.Enabled[t.Name] = t.Enabled
	}
	data, e := os.ReadFile(s.aiPath())
	if errors.Is(e, os.ErrNotExist) {
		return f, nil
	}
	if e != nil {
		return f, e
	}
	if json.Unmarshal(data, &f) != nil || f.Enabled == nil {
		return f, errors.New("invalid policy")
	}
	for i, p := range f.Proposals {
		if p.State == "pending" && !p.Expires.After(s.cfg.Now()) {
			f.Proposals[i].State = "expired"
		}
	}
	return f, nil
}
func (s *server) aiSave(f aiFile) error {
	path := s.aiPath()
	if path == "" {
		return errors.New("storage unavailable")
	}
	tmp, e := os.CreateTemp(filepath.Dir(path), ".proposal-*")
	if e != nil {
		return e
	}
	defer os.Remove(tmp.Name())
	e = json.NewEncoder(tmp).Encode(f)
	if e == nil {
		e = tmp.Sync()
	}
	ce := tmp.Close()
	if e != nil {
		return e
	}
	if ce != nil {
		return ce
	}
	return os.Rename(tmp.Name(), path)
}
func toolByName(name string) aiTool {
	for _, t := range catalogue {
		if t.Name == name {
			return t
		}
	}
	return aiTool{}
}
func validArgs(t aiTool, a aiArgs) bool {
	if t.Name == "" {
		return false
	}
	for k, v := range a {
		if k == "" || strings.ContainsAny(k, " \n\t") || !strings.Contains(" "+t.Fields+" ", " "+k+" ") || len(v) > 4096 {
			return false
		}
	}
	for _, k := range strings.Fields(t.Required) {
		if strings.TrimSpace(a[k]) == "" {
			return false
		}
	}
	if x := a["limit"]; x != "" {
		n, e := strconv.Atoi(x)
		if e != nil || n < 1 || n > 200 {
			return false
		}
	}
	if x := a["ip"]; x != "" {
		if ip, e := netip.ParseAddr(x); e != nil || ip.Zone() != "" {
			return false
		}
	}
	if x := a["sid"]; x != "" {
		if n, e := strconv.ParseUint(x, 10, 32); e != nil || n == 0 {
			return false
		}
	}
	switch t.Name {
	case "get_alert":
		return alertKey.MatchString(a["id"])
	case "run_check":
		return a["check"] == "disk" || a["check"] == "clock" || a["check"] == "fresh"
	case "propose_exception", "propose_block":
		n, e := strconv.Atoi(a["days"])
		return e == nil && n > 0 && n <= 365 && excNote.MatchString(a["note"])
	case "propose_rule":
		return strings.HasPrefix(a["rule"], "alert ") && !strings.ContainsAny(a["rule"], "\r\n\x00") && strings.HasSuffix(a["rule"], ")")
	}
	return true
}
func (s *server) aiPropose(r *http.Request, tk auth.Token, t aiTool, a aiArgs) (any, int) {
	if tk.Scope != "ai:propose" || t.Name == "propose_block" && !s.aiIPS(r.Context()) {
		return nil, 403
	}
	s.ai.mu.Lock()
	f, e := s.aiLoad()
	if e != nil || !f.Enabled[t.Name] {
		s.ai.mu.Unlock()
		return nil, 503
	}
	if len(f.Proposals) >= 256 {
		i := 0
		for i < len(f.Proposals) && (f.Proposals[i].State == "pending" || f.Proposals[i].State == "running") {
			i++
		}
		if i == len(f.Proposals) {
			s.ai.mu.Unlock()
			return nil, 409
		}
		f.Proposals = append(f.Proposals[:i], f.Proposals[i+1:]...)
	}
	var id [16]byte
	if _, e = rand.Read(id[:]); e != nil {
		s.ai.mu.Unlock()
		return nil, 500
	}
	p := aiProposal{ID: hex.EncodeToString(id[:]), Tool: t.Name, Args: a, Owner: tk.User, TokenID: tk.ID, Token: tk.Name, Expires: s.cfg.Now().Add(7 * 24 * time.Hour), State: "pending", Revision: 1}
	f.Proposals = append(f.Proposals, p)
	e = s.aiSave(f)
	s.ai.mu.Unlock()
	if e != nil {
		return nil, 503
	}
	if f.Auto && p.Tool == "run_check" {
		return s.aiReview(r, p.ID, "approve", 1, nil, true)
	}
	return aiObject{"id": p.ID, "state": p.State, "expires": p.Expires}, 202
}
func (s *server) aiReview(r *http.Request, id, decision string, rev int, args aiArgs, automatic bool) (any, int) {
	by := who(r).Name
	if automatic {
		by = "automatic"
	}
	s.ai.mu.Lock()
	defer s.ai.mu.Unlock()
	f, e := s.aiLoad()
	if e != nil {
		return nil, 503
	}
	for i := range f.Proposals {
		p := &f.Proposals[i]
		if p.ID != id {
			continue
		}
		if p.State != "pending" || rev != p.Revision {
			return nil, 409
		}
		t := toolByName(p.Tool)
		detail := decision + " " + id + " " + p.Tool + " via AI token " + p.Token + " by " + by
		if automatic {
			detail += " check=" + p.Args["check"]
		}
		auditDetail(r, detail)
		switch decision {
		case "reject":
			p.State = "rejected"
		case "edit":
			if !validArgs(t, args) {
				return nil, 400
			}
			p.Args = args
		case "approve":
			if !f.Enabled[p.Tool] || !t.Action || !validArgs(t, p.Args) {
				return nil, 409
			}
			perm := auth.PermRulesEdit
			if p.Tool == "run_check" {
				perm = auth.PermTestsRun
			}
			if (automatic && (!f.Auto || t.Name != "run_check")) || (!automatic && !who(r).Has(perm)) {
				return nil, 403
			}
			owner, found, err := s.users.Find(p.Owner)
			if err != nil || !found || !owner.Has(perm) || !owner.Has(auth.PermAI) || s.mustSetUp2FA(owner) {
				return nil, 403
			}
			tokens, err := s.tokens.List()
			ok := false
			for _, tk := range tokens {
				if tk.ID == p.TokenID && tk.Kind == "ai" && tk.User == p.Owner && tk.Scope == "ai:propose" && !tk.Expired(s.cfg.Now()) {
					ok = true
				}
			}
			if !ok || err != nil {
				return nil, 403
			}
			p.State = "running"
		default:
			return nil, 400
		}
		p.Reviewer = by
		p.Revision++
		if s.aiSave(f) != nil {
			return nil, 503
		}
		if decision != "approve" {
			return aiObject{"state": p.State}, 200
		}
		// Persist the claim before releasing the lock. A crash cannot replay a change.
		copyP := *p
		s.ai.mu.Unlock()
		err := func() error {
			defer s.ai.mu.Lock()
			return s.aiExecute(r, &copyP, by)
		}()
		f, e = s.aiLoad()
		if e != nil {
			return nil, 503
		}
		for i := range f.Proposals {
			if f.Proposals[i].ID == id {
				f.Proposals[i].State = "approved"
				f.Proposals[i].Result = copyP.Result
				if err != nil {
					f.Proposals[i].State = "failed"
				}
			}
		}
		if s.aiSave(f) != nil || err != nil {
			return nil, 503
		}
		return aiObject{"id": id, "state": "approved", "result": copyP.Result}, 200
	}
	return nil, 404
}
func (s *server) aiExecute(r *http.Request, p *aiProposal, by string) error {
	a := p.Args
	ctx := context.WithoutCancel(r.Context())
	switch p.Tool {
	case "run_check":
		if !s.ops.begin(&s.ops.testsRunning) {
			return errors.New("tests are already running")
		}
		defer s.ops.end(&s.ops.testsRunning)
		out, e := s.cfg.Ctl.TestRun(ctx, a["check"], nil)
		var exit *ctl.ExitError
		if errors.As(e, &exit) && exit.Code == 1 {
			out, e = []byte(exit.Output), nil
		}
		if e != nil {
			return e
		}
		results, ok := parseTestResults(out)
		if ok && len(results) == 1 {
			switch results[0].Status {
			case "pass", "fail", "skip":
				p.Result = results[0].Status
				return nil
			}
		}
		return errors.New("invalid check result")
	case "propose_exception":
		_, e := s.cfg.Ctl.ExceptionAdd(ctx, ctl.ExceptionAdd{Scope: "panel", Kind: "suppress", SID: a["sid"], IP: a["ip"], Track: "src", Days: a["days"], Note: a["note"], By: by})
		return e
	case "propose_block":
		if !s.aiIPS(ctx) {
			return errors.New("IPS required")
		}
		_, e := s.cfg.Ctl.HostAdd(ctx, ctl.HostAdd{Kind: "block", Address: a["ip"], Days: a["days"], Note: a["note"], By: by})
		return e
	case "propose_rule":
		s.configMu.Lock()
		defer s.configMu.Unlock()
		text, e := s.cfg.Ctl.ConfigRead(ctx, "local.rules")
		if e != nil {
			return e
		}
		body := []byte(text + "\n" + a["rule"] + "\n")
		report, e := s.cfg.Ctl.RulesLocalCheck(ctx, body)
		var verdict struct {
			OK       bool
			Problems []json.RawMessage
		}
		if e != nil || json.Unmarshal(report, &verdict) != nil || !verdict.OK || len(verdict.Problems) > 0 {
			return errors.New("invalid local rule")
		}
		if _, e = s.cfg.Ctl.ConfigWrite(ctx, "local.rules", "--check", body); e != nil {
			return e
		}
		_, e = s.cfg.Ctl.ConfigWrite(ctx, "local.rules", "--apply", body)
		return e
	}
	return errors.New("invalid tool")
}
func aiSameOrigin(r *http.Request) bool {
	values := r.Header.Values("Origin")
	if len(values) == 0 {
		return true
	}
	u, e := url.Parse(values[0])
	return len(values) == 1 && e == nil && u.Scheme == "https" && strings.EqualFold(u.Host, r.Host) && u.User == nil && u.Path == "" && u.RawQuery == "" && u.Fragment == ""
}

func (s *server) aiIPS(ctx context.Context) bool {
	data, e := s.cfg.Ctl.IPSStatus(ctx)
	var mode struct {
		Mode    string
		Pending bool
	}
	return e == nil && json.Unmarshal(data, &mode) == nil && mode.Mode == "ips" && !mode.Pending
}
