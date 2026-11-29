package api

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/pquerna/otp/totp"

	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
)

// The policy that requires a second factor (PANEL_2FA_REQUIRED). requiredEnv is twoFactorEnv with the policy on:
// the account "an" has a second factor, "vi" and the others have none.
func requiredEnv(t *testing.T) *env {
	t.Helper()
	_, hashes, err := auth.NewRecoveryCodes()
	if err != nil {
		t.Fatal(err)
	}
	hj, _ := json.Marshal(hashes)
	users := usersJSON(false)
	for _, a := range [][2]string{{"an", "analyst"}, {"admin", "admin"}} {
		users = strings.Replace(users,
			`"name":"`+a[0]+`","role":"`+a[1]+`","hash":"`+hashOK+`"`,
			`"name":"`+a[0]+`","role":"`+a[1]+`","hash":"`+hashOK+`","totp":{"secret":"`+testTOTPSecret+`","recovery":`+string(hj)+`}`, 1)
	}
	return setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		if err := os.WriteFile(path, []byte(users), 0o640); err != nil {
			t.Fatal(err)
		}
		c.UsersFile = path
		script := filepath.Join(dir, "ctl")
		if err := os.WriteFile(script, []byte(recorder), 0o755); err != nil {
			t.Fatal(err)
		}
		c.Ctl = &ctl.Runner{Path: script}
		c.Require2FA = Require2FAAll
	})
}

// enrolStep is the first step of a sign-in that must set up a second factor.
func (e *env) enrolStep(name, remote string) (string, *httptest.ResponseRecorder) {
	e.t.Helper()
	w := e.do(req{method: "POST", path: "/api/login", remote: remote, body: `{"username":"` + name + `","password":"correct horse"}`})
	var b struct {
		Ticket string `json:"ticket"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &b)
	return b.Ticket, w
}

func (e *env) enrolPost(path, ticket, extra, remote string) *httptest.ResponseRecorder {
	e.t.Helper()
	return e.do(req{method: "POST", path: path, remote: remote, body: `{"ticket":"` + ticket + `"` + extra + `}`})
}

func TestRequiredPolicyGivesATicketToSetUpNotASession(t *testing.T) {
	e := requiredEnv(t)
	ticket, w := e.enrolStep("vi", "")
	if w.Code != 200 || ticket == "" || !strings.Contains(w.Body.String(), `"totp_enrol_required":true`) {
		t.Fatalf("want 200 with an enrolment ticket, got %d %s", w.Code, w.Body)
	}
	if len(w.Result().Cookies()) != 0 {
		t.Fatalf("no cookie before the second factor exists, got %v", w.Result().Cookies())
	}
	// An account that has one is asked for its code, as before.
	if _, w := e.passwordStep("an", ""); !strings.Contains(w.Body.String(), `"totp_required":true`) {
		t.Fatalf("an account with a second factor must be asked for its code: %s", w.Body)
	}
	// A wrong password gets the old answer and no ticket.
	w = e.do(req{method: "POST", path: "/api/login", body: `{"username":"vi","password":"nope nope nope"}`})
	if w.Code != 401 || strings.Contains(w.Body.String(), "ticket") {
		t.Fatalf("a wrong password must be 401 without a ticket: %d %s", w.Code, w.Body)
	}
}

func TestEnrolmentAtSignInMakesTheSecondFactorAndTheSession(t *testing.T) {
	e := requiredEnv(t)
	ticket, _ := e.enrolStep("vi", "")
	w := e.enrolPost("/api/login/totp/setup", ticket, "", "")
	if w.Code != 200 {
		t.Fatalf("setup: %d %s", w.Code, w.Body)
	}
	var s struct{ Secret, URI, QR string }
	if err := json.Unmarshal(w.Body.Bytes(), &s); err != nil {
		t.Fatal(err)
	}
	if len(s.Secret) < 16 || !strings.HasPrefix(s.URI, "otpauth://totp/dpistack:vi?") || !strings.HasPrefix(s.QR, "data:image/png;base64,") {
		t.Fatalf("setup must give a secret, an otpauth URI and a QR code: %+v", s)
	}
	if strings.Contains(e.calls(), "totp-set") {
		t.Fatal("nothing may be stored before the first code")
	}
	if w := e.enrolPost("/api/login/totp/enable", ticket, `,"code":"000000"`, ""); w.Code != 401 || !strings.Contains(w.Body.String(), "wrong code") || sessionOf(w) != nil {
		t.Fatalf("a wrong code must be 401 'wrong code' with no session: %d %s", w.Code, w.Body)
	}
	code, err := totp.GenerateCode(s.Secret, e.now)
	if err != nil {
		t.Fatal(err)
	}
	w = e.enrolPost("/api/login/totp/enable", ticket, `,"code":"`+code+`"`, "")
	if w.Code != 200 {
		t.Fatalf("enable: %d %s", w.Code, w.Body)
	}
	cookies := sessionOf(w)
	if cookies == nil {
		t.Fatal("the good first code must end the sign-in with a session")
	}
	var en struct {
		Recovery []string `json:"recovery"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &en)
	if len(en.Recovery) != auth.RecoveryCount {
		t.Fatalf("want %d recovery codes, got %v", auth.RecoveryCount, en.Recovery)
	}
	log := e.calls()
	if !strings.Contains(log, "ARGS users totp-set vi") || !strings.Contains(log, `"secret":"`+s.Secret+`"`) {
		t.Fatalf("the secret must go to dpistack on stdin:\n%s", log)
	}
	for _, c := range en.Recovery {
		if strings.Contains(log, c) {
			t.Errorf("the plain recovery code %q must never reach dpistack", c)
		}
	}
	if strings.Contains(strings.SplitN(log, "ARGS users totp-set vi", 2)[0], s.Secret) {
		t.Error("the secret must not be in an argument")
	}
	// The ticket is used up.
	if w := e.enrolPost("/api/login/totp/setup", ticket, "", ""); w.Code != 401 {
		t.Fatalf("a used ticket must be gone, got %d", w.Code)
	}
}

func TestEnrolTicketAndSecondStepTicketAreNotInterchangeable(t *testing.T) {
	e := requiredEnv(t)
	enrol, _ := e.enrolStep("vi", "")
	second, _ := e.passwordStep("an", "")
	// The ticket of the code step opens nothing of the enrolment ...
	if w := e.enrolPost("/api/login/totp/setup", second, "", ""); w.Code != 401 {
		t.Fatalf("a second-step ticket must not start a setup, got %d", w.Code)
	}
	// ... and the ticket of the enrolment is no second step.
	if w := e.secondStep(enrol, "code", e.code(), ""); w.Code != 401 || sessionOf(w) != nil {
		t.Fatalf("an enrolment ticket must not sign anyone in, got %d %s", w.Code, w.Body)
	}
}

func TestEnrolTicketIsForTheAddressAndFiveWrongCodesKillIt(t *testing.T) {
	e := requiredEnv(t)
	ticket, _ := e.enrolStep("vi", "192.168.1.10:5000")
	if w := e.enrolPost("/api/login/totp/setup", ticket, "", "192.168.1.11:5000"); w.Code != 401 {
		t.Fatalf("a ticket from another address must be 401, got %d", w.Code)
	}
	if w := e.enrolPost("/api/login/totp/setup", ticket, "", "192.168.1.10:5000"); w.Code != 200 {
		t.Fatalf("the right address must work: %d %s", w.Code, w.Body)
	}
	for i := 0; i < auth.TicketTries; i++ {
		e.enrolPost("/api/login/totp/enable", ticket, `,"code":"000000"`, "192.168.1.10:5000")
	}
	if w := e.enrolPost("/api/login/totp/setup", ticket, "", "192.168.1.10:5000"); w.Code != 401 {
		t.Fatalf("the ticket must be gone after %d wrong codes, got %d", auth.TicketTries, w.Code)
	}
}

func TestEnrolmentRoutesDoNothingWithoutThePolicyOrATicket(t *testing.T) {
	e := usersEnv(t) // the policy is off
	if w := e.enrolPost("/api/login/totp/setup", "no-such-ticket", "", ""); w.Code != 401 {
		t.Fatalf("setup without a ticket must be 401, got %d", w.Code)
	}
	if w := e.enrolPost("/api/login/totp/enable", "no-such-ticket", `,"code":"123456"`, ""); w.Code != 401 {
		t.Fatalf("enable without a ticket must be 401, got %d", w.Code)
	}
	// Without the policy a password alone still gives the session.
	if _, w := e.passwordStep("vi", ""); sessionOf(w) == nil {
		t.Fatalf("with the policy off the old sign-in must stay: %s", w.Body)
	}
}

func TestSessionOfAnAccountThatLostItsSecondFactorEndsUnderThePolicy(t *testing.T) {
	e := requiredEnv(t)
	cookies, _ := e.signIn(t)
	if w := e.do(req{method: "GET", path: "/api/me", cookies: cookies}); w.Code != 200 || !strings.Contains(w.Body.String(), `"two_factor_required":true`) {
		t.Fatalf("a session with a second factor must work and /api/me must say it is required: %d %s", w.Code, w.Body)
	}
	// `dpistack users totp-reset` was run on the host.
	path := filepath.Join(e.dir, "users.json")
	if err := os.WriteFile(path, []byte(usersJSON(false)), 0o640); err != nil {
		t.Fatal(err)
	}
	if w := e.do(req{method: "GET", path: "/api/me", cookies: cookies}); w.Code != 401 {
		t.Fatalf("the session of an account without a second factor must end, got %d %s", w.Code, w.Body)
	}
	if w := e.do(req{method: "GET", path: "/api/me", cookies: cookies}); w.Code != 401 {
		t.Fatalf("and stay ended, got %d", w.Code)
	}
}

func TestTheSecondFactorCannotBeTurnedOffByThePersonUnderThePolicy(t *testing.T) {
	e := requiredEnv(t)
	cookies, csrf := e.signIn(t)
	h := map[string]string{"X-CSRF-Token": csrf}
	w := e.do(req{method: "POST", path: "/api/me/totp/disable", body: `{"password":"correct horse","code":"` + e.code() + `"}`, cookies: cookies, headers: h})
	if w.Code != 409 || !strings.Contains(w.Body.String(), "PANEL_2FA_REQUIRED") {
		t.Fatalf("turning it off must be 409 and name the setting: %d %s", w.Code, w.Body)
	}
	if strings.Contains(e.calls(), "totp-reset") {
		t.Fatal("nothing may be reset")
	}
}

func TestAManagerCanStillResetALostDeviceUnderThePolicy(t *testing.T) {
	e := requiredEnv(t)
	ticket, _ := e.passwordStep("admin", "")
	signed := e.secondStep(ticket, "code", e.code(), "")
	cookies, csrf := sessionOf(signed), ""
	for _, c := range signed.Result().Cookies() {
		if c.Name == csrfCookie {
			csrf = c.Value
		}
	}
	if cookies == nil {
		t.Fatalf("the manager must sign in with a code: %d %s", signed.Code, signed.Body)
	}
	w := e.do(req{method: "POST", path: "/api/users/an/totp/reset", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf}})
	if w.Code != 200 || !strings.Contains(e.calls(), "ARGS users totp-reset an") {
		t.Fatalf("a manager must be able to reset it: %d %s\n%s", w.Code, w.Body, e.calls())
	}
}

// usersWithFactor is the test users with a second factor on the account an.
func usersWithFactor(t *testing.T) string {
	t.Helper()
	_, hashes, err := auth.NewRecoveryCodes()
	if err != nil {
		t.Fatal(err)
	}
	hj, _ := json.Marshal(hashes)
	return strings.Replace(usersJSON(false),
		`"name":"an","role":"analyst","hash":"`+hashOK+`"`,
		`"name":"an","role":"analyst","hash":"`+hashOK+`","totp":{"secret":"`+testTOTPSecret+`","recovery":`+string(hj)+`}`, 1)
}

func TestATokenDoesNotWorkWhileItsOwnerHasNoSecondFactorUnderThePolicy(t *testing.T) {
	e := securityEnvWith(t, usersWithFactor(t), func(c *Config) { c.Require2FA = Require2FAAll })
	// secRead belongs to an, who has a factor; secViewer to admin, who has none.
	if w := e.bearer(secRead, "GET", "/api/me", ""); w.Code != 200 {
		t.Fatalf("the token of an account with a second factor must work: %d %s", w.Code, w.Body)
	}
	w := e.bearer(secViewer, "GET", "/api/me", "")
	if w.Code != 401 || !strings.Contains(w.Body.String(), "second factor") {
		t.Fatalf("the token of an account without one must be 401 and say why: %d %s", w.Code, w.Body)
	}
	// With the policy off nothing changes.
	off := securityEnvWith(t, usersWithFactor(t), nil)
	if w := off.bearer(secViewer, "GET", "/api/me", ""); w.Code != 200 {
		t.Fatalf("with the policy off the token must work: %d", w.Code)
	}
}

func TestNewTokensLiveAtMostNinetyDaysUnderThePolicy(t *testing.T) {
	e := securityEnvWith(t, usersWithFactor(t), func(c *Config) { c.Require2FA = Require2FAAll })
	cookies, csrf := e.signIn(t)
	post := func(days string) int {
		return e.do(req{method: "POST", path: "/api/security/tokens", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf},
			body: `{"name":"ci","scope":"read","days":` + days + `}`}).Code
	}
	if c := post("91"); c != 400 {
		t.Fatalf("91 days must be refused under the policy, got %d", c)
	}
	if c := post("90"); c != 200 {
		t.Fatalf("90 days must be allowed, got %d", c)
	}
	off := securityEnvWith(t, usersWithFactor(t), nil)
	cookies, csrf = off.signIn(t)
	if c := off.do(req{method: "POST", path: "/api/security/tokens", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf},
		body: `{"name":"ci","scope":"read","days":365}`}).Code; c != 200 {
		t.Fatalf("365 days stays allowed with the policy off, got %d", c)
	}
}

// In the next tests vi is a viewer, an an analyst and admin an admin.
func TestPrivilegedPolicyAsksOnlyThoseWhoMayChangeTheSystem(t *testing.T) {
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		if err := os.WriteFile(path, []byte(usersJSON(false)), 0o640); err != nil {
			t.Fatal(err)
		}
		c.UsersFile = path
		c.Require2FA = Require2FAPrivileged
	})
	// The admin has no second factor: a ticket to set one up, no session.
	if ticket, w := e.enrolStep("admin", ""); ticket == "" || sessionOf(w) != nil {
		t.Fatalf("an admin must be asked to set up a second factor: %d %s", w.Code, w.Body)
	}
	// The viewer and the analyst sign in with the password alone, as before.
	for _, name := range []string{"vi", "an"} {
		if _, w := e.passwordStep(name, ""); sessionOf(w) == nil {
			t.Fatalf("%s is not privileged and must get a session: %s", name, w.Body)
		}
	}
	// The setup of the second factor is for the accounts the policy covers: a
	// viewer cannot start one with a ticket (it never gets a ticket at all).
	if ticket, _ := e.enrolStep("vi", ""); ticket != "" {
		t.Fatalf("an account the policy does not cover must not get an enrolment ticket")
	}
}

func TestPrivilegedPolicySaysItInMeAndKeepsTurnOffForOthers(t *testing.T) {
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		if err := os.WriteFile(path, []byte(usersWithFactor(t)), 0o640); err != nil {
			t.Fatal(err)
		}
		c.UsersFile = path
		c.Require2FA = Require2FAPrivileged
	})
	// vi has no factor and is not covered: /api/me must not say it is required.
	_, w := e.passwordStep("vi", "")
	cookies := sessionOf(w)
	if cookies == nil {
		t.Fatalf("vi must sign in: %s", w.Body)
	}
	if m := e.do(req{method: "GET", path: "/api/me", cookies: cookies}); strings.Contains(m.Body.String(), "two_factor_required") {
		t.Fatalf("a viewer must not be told it is required: %s", m.Body)
	}
}
