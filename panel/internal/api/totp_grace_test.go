package api

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// The grace period of the policy (PANEL_2FA_GRACE_DAYS): an account that has to
// have a second factor and has none signs in with its password alone until
// that many days after it was created. graceEnv is requiredEnv with the grace
// on; "vi" was created a day before the clock of the tests, "cu" has no date.
func graceEnv(t *testing.T, days int, policy string) *env {
	t.Helper()
	created := time.Unix(1_700_000_000, 0).Add(-24 * time.Hour).UTC().Format("2006-01-02T15:04:05Z")
	users := strings.Replace(usersJSON(false), `"name":"vi","role":"viewer"`, `"name":"vi","created":"`+created+`","role":"viewer"`, 1)
	return setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		if err := os.WriteFile(path, []byte(users), 0o640); err != nil {
			t.Fatal(err)
		}
		c.UsersFile = path
		c.Require2FA = policy
		c.Grace2FADays = days
	})
}

func TestGraceLetsAnAccountWithoutASecondFactorSignInWithAPassword(t *testing.T) {
	e := graceEnv(t, 3, Require2FAAll)
	w := e.do(req{method: "POST", path: "/api/login", body: `{"username":"vi","password":"correct horse"}`})
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"ok":true`) || len(w.Result().Cookies()) == 0 {
		t.Fatalf("inside the grace period a password alone must give a session, got %d %s", w.Code, w.Body)
	}
	cookies, _ := e.loginAs("vi")
	me := e.do(req{method: "GET", path: "/api/me", cookies: cookies})
	var v struct {
		GraceUntil string `json:"two_factor_grace_until"`
		Required   bool   `json:"two_factor_required"`
	}
	if err := json.Unmarshal(me.Body.Bytes(), &v); err != nil || me.Code != 200 {
		t.Fatalf("/api/me: %d %s", me.Code, me.Body)
	}
	want := e.now.Add(-24 * time.Hour).Add(3 * 24 * time.Hour).UTC().Format(time.RFC3339)
	if v.GraceUntil != want || !v.Required {
		t.Fatalf("want the grace to end %s and the factor still required, got %+v", want, v)
	}
}

func TestGraceEndsAndTheAccountIsAskedToSetUpAFactor(t *testing.T) {
	e := graceEnv(t, 3, Require2FAAll)
	cookies, _ := e.loginAs("vi")
	e.now = e.now.Add(2*24*time.Hour + time.Hour) // 3 days after "created"
	if me := e.do(req{method: "GET", path: "/api/me", cookies: cookies}); me.Code != 401 {
		t.Fatalf("a session without a factor must end with the grace period, got %d", me.Code)
	}
	if _, w := e.enrolStep("vi", ""); !strings.Contains(w.Body.String(), `"totp_enrol_required":true`) {
		t.Fatalf("after the grace period the sign-in asks for a factor: %s", w.Body)
	}
}

func TestGraceDoesNotCoverAnAccountWithoutADate(t *testing.T) {
	e := graceEnv(t, 90, Require2FAAll)
	if _, w := e.enrolStep("cu", ""); !strings.Contains(w.Body.String(), `"totp_enrol_required":true`) {
		t.Fatalf("an account with no creation date has no grace: %s", w.Body)
	}
}

func TestGraceOffIsTheStrictPolicy(t *testing.T) {
	e := graceEnv(t, 0, Require2FAAll)
	if _, w := e.enrolStep("vi", ""); !strings.Contains(w.Body.String(), `"totp_enrol_required":true`) {
		t.Fatalf("with no grace days the policy is strict: %s", w.Body)
	}
}

func TestGraceDoesNotReachAnAccountThePolicyDoesNotCover(t *testing.T) {
	e := graceEnv(t, 3, Require2FAPrivileged) // "vi" is a viewer: not covered, so no grace is reported
	cookies, _ := e.loginAs("vi")
	me := e.do(req{method: "GET", path: "/api/me", cookies: cookies})
	if strings.Contains(me.Body.String(), "two_factor_grace_until") {
		t.Fatalf("an account the policy does not cover has no grace date: %s", me.Body)
	}
}
