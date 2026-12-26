package api

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/audit"
	"github.com/FlexEbat/dpistack/panel/internal/auth"
)

func aiEnv(t *testing.T, scope string) *env {
	return setup(t, func(c *Config, dir string) {
		c.TokensFile = filepath.Join(dir, "tokens.json")
		c.PrefsFile = filepath.Join(dir, "prefs.json")
		c.Audit = &audit.Log{Path: filepath.Join(dir, "audit.jsonl")}
		b, _ := json.Marshal(aiObject{"tokens": []auth.Token{{ID: "12345678", Kind: "ai", Name: "reader", User: "admin", Scope: scope, Hash: auth.HashToken(secRead), Expires: "2024-01-01T00:00:00Z", Addresses: []string{"192.168.1.0/25"}}}})
		if err := os.WriteFile(c.TokensFile, b, 0600); err != nil {
			t.Fatal(err)
		}
	})
}
func TestAIReadBoundary(t *testing.T) {
	e := aiEnv(t, "ai:read")
	for _, tc := range []struct {
		path string
		want int
	}{
		{"https://sensor/api/ai/v1/status", 200}, {"https://sensor/api/ai/v1/openapi.json", 200}, {"https://sensor/api/status", 401}, {"/api/ai/v1/status", 401}, {"https://sensor/api/ai/v1/events?limit=201", 400}, {"https://sensor/api/ai/v1/events?raw=1", 400},
	} {
		w := e.bearer(secRead, "GET", tc.path, "")
		if w.Code != tc.want {
			t.Fatalf("%s: %d %s", tc.path, w.Code, w.Body)
		}
	}
	for _, r := range []req{{remote: "192.168.1.199:90"}, {headers: map[string]string{"Origin": "https://other"}}} {
		r.method = "GET"
		r.path = "https://sensor/api/ai/v1/status"
		if r.headers == nil {
			r.headers = map[string]string{}
		}
		r.headers["Authorization"] = "Bearer " + secRead
		if w := e.do(r); w.Code != 403 {
			t.Fatalf("boundary: %d", w.Code)
		}
	}
	b, _ := os.ReadFile(filepath.Join(e.dir, "audit.jsonl"))
	if !strings.Contains(string(b), "system_status") || strings.Contains(string(b), secRead) {
		t.Fatal("audit")
	}
}
func TestAIProposalReview(t *testing.T) {
	e := aiEnv(t, "ai:propose")
	w := e.bearer(secRead, "POST", "https://sensor/api/ai/v1/proposals", `{"tool":"propose_exception","args":{"ip":"192.0.2.1","sid":"1","note":"scanner","days":"7"}}`)
	if w.Code != 202 {
		t.Fatalf("proposal: %d %s", w.Code, w.Body)
	}
	id := jsonOf(t, w)["data"].(map[string]any)["id"].(string)
	cookies, csrf := e.login()
	r := req{method: "POST", path: "https://sensor/api/ai/proposals/" + id + "/reject", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf}, body: `{"revision":1}`}
	for _, want := range []int{200, 409} {
		if got := e.do(r); got.Code != want {
			t.Fatalf("review: %d %s", got.Code, got.Body)
		}
	}
}
func TestAIProtocolAndRate(t *testing.T) {
	e := aiEnv(t, "ai:read")
	r := req{method: "POST", path: "https://sensor/mcp", headers: map[string]string{"Authorization": "Bearer " + secRead, "Mcp-Method": "tools/list", "MCP-Protocol-Version": aiProtocol}, body: `{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"test","version":"1"},"io.modelcontextprotocol/clientCapabilities":{}}}}`}
	w := e.do(r)
	if w.Code != 200 || !strings.Contains(w.Body.String(), "system_status") || strings.Contains(w.Body.String(), "propose_exception") {
		t.Fatal(w.Body)
	}
	r.headers["Mcp-Method"] = "bad"
	if w = e.do(r); w.Code != 400 {
		t.Fatal(w.Body)
	}
	r.headers["MCP-Protocol-Version"] = "2025-11-25"
	r.body = `{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}`
	if w = e.do(r); w.Code != 200 || !strings.Contains(w.Body.String(), "serverInfo") {
		t.Fatal(w.Body)
	}
	for i := 3; i < 60; i++ {
		if e.do(r).Code != 200 {
			t.Fatal(i)
		}
	}
	if e.do(r).Code != 429 {
		t.Fatal("limit")
	}
	e.now = e.now.Add(time.Minute)
	if e.do(r).Code != 200 {
		t.Fatal("reset")
	}
}

func TestAIPolicyAndRevocation(t *testing.T) {
	e := aiEnv(t, "ai:propose")
	cookies, csrf := e.login()
	r := req{method: "PUT", path: "https://sensor/api/ai/tools", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf}, body: `{"name":"propose_exception","enabled":true,"auto":true}`}
	if w := e.do(r); w.Code != 400 {
		t.Fatalf("automatic exception: %d", w.Code)
	}
	r.body = `{"name":"list_alerts","enabled":false}`
	if w := e.do(r); w.Code != 200 {
		t.Fatal(w.Body)
	}
	if w := e.bearer(secRead, "GET", "https://sensor/api/ai/v1/alerts", ""); w.Code != 403 {
		t.Fatal(w.Code)
	}
	w := e.bearer(secRead, "POST", "https://sensor/api/ai/v1/proposals", `{"tool":"propose_exception","args":{"ip":"192.0.2.1","sid":"1","note":"scanner","days":"7"}}`)
	if w.Code != 202 {
		t.Fatal(w.Body)
	}
	id := jsonOf(t, w)["data"].(map[string]any)["id"].(string)
	r.method = "POST"
	r.path = "https://sensor/api/ai/proposals/" + id + "/approve"
	r.body = `{"revision":1}`
	if err := os.WriteFile(filepath.Join(e.dir, "tokens.json"), []byte(`{"tokens":[]}`), 0600); err != nil {
		t.Fatal(err)
	}
	if w := e.do(r); w.Code != 403 {
		t.Fatalf("revoked: %d", w.Code)
	}
}
func TestAIRuleMetadata(t *testing.T) {
	rows := aiLocalRules("# private\nalert tcp any any -> any any (msg:\"public\"; content:\"private\"; sid:12;)\nalert ip any any -> any any (msg:\"secret\"; sid:13;)")
	if len(rows) != 2 || rows[0]["msg"] != "public" || rows[1]["msg"] != "[redacted]" || len(rows[0]) != 4 {
		t.Fatal(rows)
	}
}
func TestAIDisabled(t *testing.T) {
	e := setup(t, func(c *Config, _ string) { c.DisableAI = true })
	for _, path := range []string{"/mcp", "/api/ai/v1/status", "/api/ai/tools"} {
		if w := e.do(req{method: "GET", path: path}); w.Code != 404 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
}

func TestAIMCPDenialIsAuditedEvenWithHTTP200(t *testing.T) {
	e := aiEnv(t, "ai:read")
	w := e.do(req{method: "POST", path: "https://sensor/mcp", headers: map[string]string{"Authorization": "Bearer " + secRead, "MCP-Protocol-Version": "2025-11-25"}, body: `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"propose_exception","arguments":{"ip":"192.0.2.1","sid":"1","note":"not-for-audit","days":"7"}}}`})
	if w.Code != 200 || jsonOf(t, w)["error"] == nil {
		t.Fatal(w.Body)
	}
	data, err := os.ReadFile(filepath.Join(e.dir, "audit.jsonl"))
	if err != nil || !strings.Contains(string(data), `"result":"denied"`) || strings.Contains(string(data), "not-for-audit") {
		t.Fatalf("incorrect audit result: %v", err)
	}
}
