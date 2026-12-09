package api

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func prefsEnv(t *testing.T) (*env, string) {
	t.Helper()
	file := filepath.Join(t.TempDir(), "prefs", "prefs.json")
	return securityEnvWith(t, usersJSON(false), func(c *Config) { c.PrefsFile = file }), file
}

func prefsOf(t *testing.T, e *env, user string) map[string]string {
	t.Helper()
	w := e.as(user, "GET", "/api/me/prefs", "")
	var a struct{ Prefs map[string]string }
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &a) != nil || a.Prefs == nil {
		t.Fatalf("GET prefs as %s: %d %s", user, w.Code, w.Body)
	}
	return a.Prefs
}

func TestPrefsFollowTheUserAndOnlyTheUser(t *testing.T) {
	e, file := prefsEnv(t)
	if got := prefsOf(t, e, "an"); len(got) != 0 {
		t.Fatalf("new user: %v", got)
	}
	if w := e.as("an", "PUT", "/api/me/prefs", `{"theme":"dark","lang":"ru"}`); w.Code != 200 {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	if w := e.as("an", "PUT", "/api/me/prefs", `{"theme":""}`); w.Code != 200 {
		t.Fatalf("remove: %d %s", w.Code, w.Body)
	}
	got := prefsOf(t, e, "an")
	if len(got) != 1 || got["lang"] != "ru" {
		t.Errorf("an: %v, want only lang=ru", got)
	}
	if len(prefsOf(t, e, "vi")) != 0 {
		t.Errorf("a preference of an reached vi")
	}
	raw, err := os.ReadFile(file)
	if err != nil || !strings.Contains(string(raw), `"lang":"ru"`) {
		t.Errorf("not on disk: %v %s", err, raw)
	}
}

func TestPrefsRefuseWhatTheyDoNotKnow(t *testing.T) {
	e, file := prefsEnv(t)
	for name, body := range map[string]string{
		"unknown key": `{"colour":"red"}`,
		"bad value":   `{"theme":"purple"}`,
		"empty":       `{}`,
		"not json":    `theme=dark`,
		"an array":    `["theme"]`,
		"a number":    `{"theme":1}`,
	} {
		if w := e.as("an", "PUT", "/api/me/prefs", body); w.Code != 400 {
			t.Errorf("%s: %d %s", name, w.Code, w.Body)
		}
	}
	if _, err := os.Stat(file); err == nil {
		t.Errorf("a refused request wrote the file")
	}
}

func TestPrefsNeedASignedInUserAndASession(t *testing.T) {
	e, _ := prefsEnv(t)
	if w := e.do(req{method: "GET", path: "/api/me/prefs"}); w.Code != 401 {
		t.Errorf("without a session: %d", w.Code)
	}
}

func TestDeletingAUserForgetsTheirPrefs(t *testing.T) {
	e, file := prefsEnv(t)
	e.as("vi", "PUT", "/api/me/prefs", `{"lang":"ru"}`)
	e.as("an", "PUT", "/api/me/prefs", `{"lang":"en"}`)
	if w := e.as("admin", "DELETE", "/api/users/vi", ""); w.Code != 200 {
		t.Fatalf("delete: %d %s", w.Code, w.Body)
	}
	raw, _ := os.ReadFile(file)
	if strings.Contains(string(raw), `"vi"`) || !strings.Contains(string(raw), `"an"`) {
		t.Errorf("after deleting vi: %s", raw)
	}
}
