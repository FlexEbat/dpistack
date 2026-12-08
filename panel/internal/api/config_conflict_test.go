package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

func putIfMatch(e *env, path, body, version string, cookies []*http.Cookie, csrf string) *httptest.ResponseRecorder {
	h := map[string]string{"X-CSRF-Token": csrf, "Content-Type": "text/plain"}
	if version != "" {
		h["If-Match"] = `"` + version + `"`
	}
	return e.do(req{method: "PUT", path: path, body: body, cookies: cookies, headers: h})
}

func versionOf(t *testing.T, e *env, name string, cookies []*http.Cookie) string {
	t.Helper()
	w := e.do(req{method: "GET", path: "/api/config/" + name, cookies: cookies})
	var a struct{ Version string }
	if err := json.Unmarshal(w.Body.Bytes(), &a); err != nil || a.Version == "" {
		t.Fatalf("no version: %d %s", w.Code, w.Body)
	}
	if got := strings.Trim(w.Header().Get("ETag"), `"`); got != a.Version {
		t.Fatalf("ETag %q does not match version %q", got, a.Version)
	}
	return a.Version
}

// Two people open the same file; the second save is refused instead of
// silently replacing the first one's change.
func TestSaveOverAFileThatChangedIsRefused(t *testing.T) {
	c := newConfigCtl(t)
	e := setup(t, withConfigCtl(c))
	cookies, csrf := e.login()

	v1 := versionOf(t, e, "suricata.yaml", cookies) // both open it
	w := putIfMatch(e, "/api/config/suricata.yaml", "first: change\n", v1, cookies, csrf)
	var saved struct{ Version string }
	if err := json.Unmarshal(w.Body.Bytes(), &saved); w.Code != 200 || err != nil || saved.Version == "" || saved.Version == v1 {
		t.Fatalf("first save: %d %s", w.Code, w.Body)
	}
	if saved.Version != versionOf(t, e, "suricata.yaml", cookies) {
		t.Errorf("the version a save returns is not the version of a read")
	}

	w = putIfMatch(e, "/api/config/suricata.yaml", "second: change\n", v1, cookies, csrf)
	var refused struct {
		Error          string
		CurrentVersion string `json:"current_version"`
	}
	json.Unmarshal(w.Body.Bytes(), &refused)
	if w.Code != http.StatusConflict || !strings.Contains(refused.Error, "changed since you opened it") || refused.CurrentVersion != saved.Version {
		t.Fatalf("stale save: %d %s", w.Code, w.Body)
	}
	w = e.do(req{method: "GET", path: "/api/config/suricata.yaml", cookies: cookies})
	if got := decode(t, w); got.Content != "first: change\n" {
		t.Errorf("a refused save changed the file: %q", got.Content)
	}

	// Reloading gives the current version, and a save against it works.
	if w := putIfMatch(e, "/api/config/suricata.yaml", "second: change\n", saved.Version, cookies, csrf); w.Code != 200 {
		t.Errorf("save after reload: %d %s", w.Code, w.Body)
	}
}

// A save without If-Match keeps working for tokens and scripts; a check
// is never refused for a stale version because it saves nothing.
func TestSaveWithoutIfMatchAndCheckIgnoreTheVersion(t *testing.T) {
	c := newConfigCtl(t)
	e := setup(t, withConfigCtl(c))
	cookies, csrf := e.login()
	if w := putIfMatch(e, "/api/config/suricata.yaml", "a: b\n", "", cookies, csrf); w.Code != 200 {
		t.Fatalf("save without If-Match: %d %s", w.Code, w.Body)
	}
	w := e.do(req{method: "POST", path: "/api/config/suricata.yaml/check", body: "c: d\n", cookies: cookies,
		headers: map[string]string{"X-CSRF-Token": csrf, "If-Match": `"0000000000000000"`, "Content-Type": "text/plain"}})
	if w.Code != 200 {
		t.Errorf("a check with an old version: %d %s", w.Code, w.Body)
	}
	// W/ and no quotes are accepted too.
	v := versionOf(t, e, "suricata.yaml", cookies)
	w = e.do(req{method: "PUT", path: "/api/config/suricata.yaml", body: "e: f\n", cookies: cookies,
		headers: map[string]string{"X-CSRF-Token": csrf, "If-Match": "W/" + v, "Content-Type": "text/plain"}})
	if w.Code != 200 {
		t.Errorf("weak unquoted If-Match: %d %s", w.Code, w.Body)
	}
}

// Many saves against the same version: exactly one wins.
func TestConcurrentSavesAgainstOneVersionHaveOneWinner(t *testing.T) {
	c := newConfigCtl(t)
	e := setup(t, withConfigCtl(c))
	cookies, csrf := e.login()
	v := versionOf(t, e, "suricata.yaml", cookies)

	var wg sync.WaitGroup
	codes := make([]int, 8)
	for i := range codes {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			codes[i] = putIfMatch(e, "/api/config/suricata.yaml", "n: "+string(rune('a'+i))+"\n", v, cookies, csrf).Code
		}(i)
	}
	wg.Wait()
	ok, conflict := 0, 0
	for _, c := range codes {
		switch c {
		case 200:
			ok++
		case http.StatusConflict:
			conflict++
		}
	}
	if ok != 1 || conflict != len(codes)-1 {
		t.Errorf("codes %v: want one 200 and the rest 409", codes)
	}
}
