package api

import (
	"encoding/json"
	"net/http"
	"strings"

	"github.com/FlexEbat/dpistack/panel/internal/auth"
)

const aiProtocol = "2026-07-28"
const metaPrefix = "io.modelcontextprotocol/"

var aiResources = map[string]string{"dpistack://status": "system_status", "dpistack://rules/local": "local_rules", "dpistack://exceptions": "exceptions"}
var aiPrompts = map[string]string{"triage_alert": "Triage the alert using get_alert. Separate observations from recommendations.", "summarise_day": "Summarise the last day using summary and list_alerts.", "review_exceptions": "Review active exceptions and identify expiring entries."}

type aiRPC struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Method  string          `json:"method"`
	Params  struct {
		Meta    aiObject `json:"_meta"`
		Version string   `json:"protocolVersion"`
		Client  aiObject `json:"clientInfo"`
		Caps    aiObject `json:"capabilities"`
		Name    string   `json:"name"`
		URI     string   `json:"uri"`
		Args    aiArgs   `json:"arguments"`
		Cursor  string   `json:"cursor"`
	} `json:"params"`
}

func (s *server) aiMCP(w http.ResponseWriter, r *http.Request, tk auth.Token) {
	if r.Method != "POST" {
		w.Header().Set("Allow", "POST")
		w.WriteHeader(405)
		return
	}
	var q aiRPC
	fail := func(status, code int, msg string) {
		if a := actorOf(r); a != nil && status == 200 && a.rpcStatus == 0 {
			a.rpcStatus = 400
		}
		obj := aiObject{"code": code, "message": msg}
		if code == -32022 {
			obj["data"] = aiObject{"supported": []string{aiProtocol, "2025-11-25", "2025-06-18"}, "requested": r.Header.Get("MCP-Protocol-Version")}
		}
		writeJSON(w, status, aiObject{"jsonrpc": "2.0", "id": q.ID, "error": obj})
	}
	if !aiBody(w, r, &q) || q.JSONRPC != "2.0" || q.Method == "" {
		fail(400, -32600, "Invalid request")
		return
	}
	if len(q.ID) > 256 || len(q.ID) > 0 && !strings.ContainsRune("\"-0123456789", rune(q.ID[0])) {
		q.ID = nil
		fail(400, -32600, "Invalid id")
		return
	}
	p := q.Params
	version := r.Header.Get("MCP-Protocol-Version")
	if q.Method == "initialize" && version == "" {
		version = p.Version
	}
	legacy := version == "2025-11-25" || version == "2025-06-18"
	if legacy && q.Method == "notifications/initialized" && len(q.ID) == 0 {
		w.WriteHeader(202)
		return
	}
	if len(q.ID) == 0 {
		fail(400, -32600, "Missing id")
		return
	}
	if !legacy {
		if version != aiProtocol {
			fail(400, -32022, "Unsupported protocol version")
			return
		}
		_, info := p.Meta[metaPrefix+"clientInfo"].(map[string]any)
		_, caps := p.Meta[metaPrefix+"clientCapabilities"].(map[string]any)
		if p.Meta[metaPrefix+"protocolVersion"] != version || !info || !caps || r.Header.Get("Mcp-Method") != q.Method {
			fail(400, -32600, "Invalid metadata or method header")
			return
		}
		named := ""
		switch q.Method {
		case "resources/read":
			named = p.URI
		case "tools/call", "prompts/get":
			named = p.Name
		}
		if r.Header.Get("Mcp-Name") != named {
			fail(400, -32600, "Invalid name header")
			return
		}
	} else if p.Meta[metaPrefix+"protocolVersion"] != nil {
		fail(400, -32600, "Conflicting protocol versions")
		return
	}
	auditDetail(r, aiPublic(q.Method))
	serverInfo := aiObject{"name": "dpistack", "version": s.cfg.Version}
	caps := aiObject{"tools": aiObject{}, "resources": aiObject{}, "prompts": aiObject{}}
	result := aiObject{}
	s.ai.mu.Lock()
	f, e := s.aiLoad()
	s.ai.mu.Unlock()
	if e != nil {
		fail(200, -32603, "Policy unavailable")
		return
	}
	switch q.Method {
	case "initialize":
		if !legacy || p.Version != version {
			fail(400, -32022, "Unsupported protocol version")
			return
		}
		result = aiObject{"protocolVersion": version, "capabilities": caps, "serverInfo": serverInfo}
	case "server/discover":
		result = aiObject{"supportedVersions": []string{aiProtocol, "2025-11-25", "2025-06-18"}, "capabilities": caps, "_meta": aiObject{metaPrefix + "serverInfo": serverInfo}}
	case "ping":
	case "tools/list":
		tools := []aiObject{}
		for _, t := range catalogue {
			if f.Enabled[t.Name] && (!t.Action || tk.Scope == "ai:propose") {
				tools = append(tools, aiObject{"name": t.Name, "description": t.Description + ". " + untrusted, "inputSchema": aiSchema(t), "annotations": aiObject{"readOnlyHint": !t.Action}})
			}
		}
		result["tools"] = tools
	case "resources/list":
		list := []aiObject{}
		for uri, name := range aiResources {
			if f.Enabled[name] {
				list = append(list, aiObject{"uri": uri, "name": name, "mimeType": "application/json", "description": untrusted})
			}
		}
		result["resources"] = list
	case "resources/read", "tools/call":
		name := p.Name
		if q.Method == "resources/read" {
			name = aiResources[p.URI]
		}
		if !f.Enabled[name] {
			if toolByName(name).Name != "" {
				auditDetail(r, name+" disabled")
			}
			if a := actorOf(r); a != nil {
				a.rpcStatus = 403
			}
			fail(200, -32602, "Unknown or disabled tool or resource")
			return
		}
		data, status := s.aiCall(w, r, tk, name, p.Args)
		if status >= 400 {
			if a := actorOf(r); a != nil {
				a.rpcStatus = status
			}
			fail(200, -32602, http.StatusText(status))
			return
		}
		wrapped := aiWrap(data)
		b, _ := json.Marshal(wrapped)
		if q.Method == "resources/read" {
			result["contents"] = []aiObject{{"uri": p.URI, "mimeType": "application/json", "text": string(b)}}
		} else {
			result["content"] = []aiObject{{"type": "text", "text": untrusted + "\n" + string(b)}}
			result["structuredContent"] = wrapped
		}
	case "prompts/list":
		list := []aiObject{}
		for name, desc := range aiPrompts {
			x := aiObject{"name": name, "description": desc}
			if name == "triage_alert" {
				x["arguments"] = []aiObject{{"name": "id", "required": true}}
			}
			list = append(list, x)
		}
		result["prompts"] = list
	case "prompts/get":
		prompt := aiPrompts[p.Name]
		if prompt == "" || p.Name == "triage_alert" && !alertKey.MatchString(p.Args["id"]) {
			fail(200, -32602, "Invalid prompt")
			return
		}
		if p.Name == "triage_alert" {
			prompt += " Alert key " + p.Args["id"]
		}
		result["messages"] = []aiObject{{"role": "user", "content": aiObject{"type": "text", "text": prompt + " " + untrusted}}}
	default:
		fail(200, -32601, "Method not found")
		return
	}
	if !legacy {
		result["resultType"] = "complete"
	}
	reply := aiObject{"jsonrpc": "2.0", "id": q.ID, "result": result}
	if b, _ := json.Marshal(reply); len(b) > 65536 {
		fail(200, -32603, "Narrow the request")
		return
	}
	aiJSON(w, 200, reply)
}
