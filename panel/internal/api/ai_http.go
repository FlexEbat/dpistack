package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/audit"
	"github.com/FlexEbat/dpistack/panel/internal/auth"
)

func aiBody(w http.ResponseWriter, r *http.Request, dst any) bool {
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384))
	d.DisallowUnknownFields()
	return d.Decode(dst) == nil && d.Decode(new(any)) == io.EOF
}
func aiJSON(w http.ResponseWriter, status int, data any) {
	if status >= 400 {
		writeError(w, status, http.StatusText(status))
		return
	}
	b, e := json.Marshal(data)
	if e != nil || len(b) > 65536 {
		writeError(w, 413, "response too large")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(b)
}
func (s *server) aiPanel(w http.ResponseWriter, r *http.Request) {
	if s.cfg.DisableAI {
		http.NotFound(w, r)
		return
	}
	if !sessionOnly(w, r) {
		return
	}
	if !aiHTTPS(r) || !aiSameOrigin(r) {
		writeError(w, 403, "forbidden")
		return
	}
	if r.Method == "POST" {
		var body struct {
			Revision int    `json:"revision"`
			Args     aiArgs `json:"args"`
		}
		if !aiBody(w, r, &body) {
			writeError(w, 400, "bad request")
			return
		}
		out, status := s.aiReview(r, r.PathValue("id"), r.PathValue("decision"), body.Revision, body.Args, who(r).Name)
		aiJSON(w, status, out)
		return
	}
	if r.URL.Path == "/api/ai/activity" {
		if s.cfg.Audit == nil || !who(r).Has(auth.PermAuditView) {
			writeError(w, 403, "forbidden")
			return
		}
		list, e := s.cfg.Audit.Read(audit.Filter{Action: "AI ", Limit: 100})
		if e != nil {
			writeError(w, 503, "unavailable")
			return
		}
		writeJSON(w, 200, aiObject{"entries": list})
		return
	}
	var update struct {
		Name    string `json:"name"`
		Enabled bool   `json:"enabled"`
		Auto    bool   `json:"auto"`
	}
	if r.Method == "PUT" {
		if who(r).Role != "admin" {
			writeError(w, 403, "forbidden")
			return
		}
		if !aiBody(w, r, &update) || toolByName(update.Name).Name == "" || update.Auto && (update.Name != "run_check" || !update.Enabled) {
			writeError(w, 400, "bad request")
			return
		}
	}
	s.ai.mu.Lock()
	f, e := s.aiLoad()
	if e == nil && r.Method == "PUT" {
		f.Enabled[update.Name] = update.Enabled
		if update.Name == "run_check" {
			f.Auto = update.Auto
		}
		data, _ := json.Marshal(update)
		auditDetail(r, string(data))
		e = s.aiSave(f)
	}
	s.ai.mu.Unlock()
	if e != nil {
		writeError(w, 503, "unavailable")
		return
	}
	if r.URL.Path == "/api/ai/proposals" {
		writeJSON(w, 200, aiObject{"proposals": f.Proposals})
		return
	}
	tools := append([]aiTool(nil), catalogue...)
	for i, t := range tools {
		tools[i].Enabled = f.Enabled[t.Name]
	}
	writeJSON(w, 200, aiObject{"tools": tools, "auto": f.Auto})
}

func (s *server) aiExternal(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if s.cfg.DisableAI {
		http.NotFound(w, r)
		return
	}
	if !aiSameOrigin(r) {
		writeError(w, 403, "forbidden")
		return
	}
	o, _ := r.Context().Value(ctxKey{}).(origin)
	h := r.Header.Get("Authorization")
	if !aiHTTPS(r) || len(h) < 8 || !strings.EqualFold(h[:7], "Bearer ") {
		writeError(w, 401, "AI token required over HTTPS")
		return
	}
	if blocked, _ := s.tokenLimiter.Blocked(o.client); blocked {
		writeError(w, 429, "too many requests")
		return
	}
	tk, found, e := s.tokens.Lookup(strings.TrimSpace(h[7:]))
	if e != nil || !found || tk.Kind != "ai" || !aiScope(tk.Scope) {
		s.tokenLimiter.Attempt(o.client)
		writeError(w, 401, "invalid token")
		return
	}
	auditUser(r, "AI token "+tk.Name)
	user, ok, e := s.users.Find(tk.User)
	if e != nil || !ok || !user.Has(auth.PermAI) || s.mustSetUp2FA(user) || !aiAllowed(o.client, tk.Addresses) {
		writeError(w, 403, "forbidden")
		return
	}
	if !s.aiRate(tk.ID) {
		w.Header().Set("Retry-After", "60")
		writeError(w, 429, "too many requests")
		return
	}
	s.lastUsed.Store(tk.ID, s.cfg.Now())
	_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(105 * time.Second))
	if r.URL.Path == "/mcp" {
		s.aiMCP(w, r, tk)
		return
	}
	path := strings.TrimPrefix(r.URL.Path, "/api/ai/v1/")
	if path == "openapi.json" && r.Method == "GET" {
		auditDetail(r, "openapi")
		aiJSON(w, 200, aiSpec())
		return
	}
	var name string
	a := aiArgs{}
	if path == "proposals" && r.Method == "POST" {
		var body struct {
			Tool string `json:"tool"`
			Args aiArgs `json:"args"`
		}
		if !aiBody(w, r, &body) || !toolByName(body.Tool).Action {
			writeError(w, 400, "invalid proposal")
			return
		}
		name, a = body.Tool, body.Args
	} else if r.Method == "GET" {
		q, err := url.ParseQuery(r.URL.RawQuery)
		if err != nil || len(r.URL.RawQuery) > 4096 {
			writeError(w, 400, "bad query")
			return
		}
		for k, values := range q {
			if len(values) != 1 {
				writeError(w, 400, "bad query")
				return
			}
			a[k] = values[0]
		}
		for _, t := range catalogue {
			if !t.Action && t.Path == path {
				name = t.Name
				break
			}
		}
		if name == "" {
			for _, t := range catalogue {
				prefix, key, yes := strings.Cut(t.Path, "{")
				if !yes || !strings.HasPrefix(path, prefix) {
					continue
				}
				value := strings.TrimPrefix(path, prefix)
				if strings.Contains(value, "/") {
					continue
				}
				a[strings.TrimSuffix(key, "}")] = value
				name = t.Name
				break
			}
		}
	}
	if name == "" {
		http.NotFound(w, r)
		return
	}
	out, status := s.aiCall(w, r, tk, name, a)
	aiJSON(w, status, aiWrap(out))
}
func aiSchema(t aiTool) aiObject {
	props := aiObject{}
	for _, k := range strings.Fields(t.Fields) {
		props[k] = aiObject{"type": "string"}
	}
	schema := aiObject{"type": "object", "properties": props, "additionalProperties": false}
	if t.Required != "" {
		schema["required"] = strings.Fields(t.Required)
	}
	return schema
}
func aiSpec() aiObject {
	paths := aiObject{}
	proposals := []aiObject{}
	ok := aiObject{"200": aiObject{"description": untrusted}}
	for _, t := range catalogue {
		if t.Action {
			proposals = append(proposals, aiObject{"type": "object", "required": []string{"tool", "args"}, "properties": aiObject{"tool": aiObject{"const": t.Name}, "args": aiSchema(t)}})
			continue
		}
		params := []aiObject{}
		for _, k := range strings.Fields(t.Fields) {
			where := "query"
			if strings.Contains(t.Path, "{"+k+"}") {
				where = "path"
			}
			params = append(params, aiObject{"name": k, "in": where, "required": where == "path", "schema": aiObject{"type": "string"}})
		}
		paths["/"+t.Path] = aiObject{"get": aiObject{"operationId": t.Name, "description": t.Description + ". " + untrusted, "parameters": params, "responses": ok}}
	}
	paths["/proposals"] = aiObject{"post": aiObject{"operationId": "propose", "requestBody": aiObject{"required": true, "content": aiObject{"application/json": aiObject{"schema": aiObject{"oneOf": proposals}}}}, "responses": aiObject{"202": aiObject{"description": "Pending review"}, "200": aiObject{"description": "Approved check"}}}}
	return aiObject{"openapi": "3.1.0", "info": aiObject{"title": "dpistack AI", "version": "1"}, "servers": []aiObject{{"url": "/api/ai/v1"}}, "components": aiObject{"securitySchemes": aiObject{"bearer": aiObject{"type": "http", "scheme": "bearer"}}}, "security": []aiObject{{"bearer": []string{}}}, "paths": paths}
}
