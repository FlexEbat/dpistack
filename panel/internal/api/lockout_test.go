package api

import (
	"encoding/json"
	"fmt"
	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"net/http"
	"strings"
	"testing"
	"time"
)

// wrongFrom sends one wrong sign-in for name from the n-th address, so the
// per-address limit (5 in 5 minutes) never gets in the way of the account one.
func (e *env) wrongFrom(name string, n int) int {
	e.t.Helper()
	w := e.do(req{
		method: "POST", path: "/api/login",
		body:   `{"username":"` + name + `","password":"wrong"}`,
		remote: fmt.Sprintf("192.168.1.%d:4000", 100+n),
	})
	return w.Code
}

func (e *env) rightFrom(name string, n int) *lockResult {
	e.t.Helper()
	w := e.do(req{
		method: "POST", path: "/api/login",
		body:   `{"username":"` + name + `","password":"correct horse"}`,
		remote: fmt.Sprintf("192.168.1.%d:4000", 100+n),
	})
	return &lockResult{Code: w.Code, Body: w.Body.String(), Retry: w.Header().Get("Retry-After")}
}

type lockResult struct {
	Code  int
	Body  string
	Retry string
}

func lockAccount(e *env, name string) {
	for i := 0; i < accountFailMax; i++ {
		if c := e.wrongFrom(name, i); c != http.StatusUnauthorized {
			e.t.Fatalf("wrong password %d: %d, want 401", i+1, c)
		}
	}
}

func TestAccountLocksAfterWrongPasswordsFromManyAddressesAndEndsOnItsOwn(t *testing.T) {
	e := securityEnv(t)
	lockAccount(e, "an")

	got := e.rightFrom("an", 50) // a fresh address, the right password
	if got.Code != http.StatusTooManyRequests {
		t.Fatalf("a locked account took the right password: %d %s", got.Code, got.Body)
	}
	if got.Retry == "" || !strings.Contains(got.Body, "unlock") {
		t.Errorf("the refusal gives a wait and says who can unlock: retry=%q body=%s", got.Retry, got.Body)
	}
	if c := e.rightFrom("vi", 51).Code; c != http.StatusOK {
		t.Errorf("the lock on an reached vi: %d", c)
	}
	if n := e.auditCount("account locked"); n < 2 {
		t.Errorf("the lock and the refusal are audited, got %d lines", n)
	}

	e.now = e.now.Add(accountLockWindow + time.Second)
	if c := e.rightFrom("an", 52).Code; c != http.StatusOK {
		t.Errorf("the lock did not end after %v: %d", accountLockWindow, c)
	}
}

func TestARightSignInClearsTheCountOfWrongOnes(t *testing.T) {
	e := securityEnv(t)
	for i := 0; i < accountFailMax-1; i++ {
		e.wrongFrom("an", i)
	}
	if c := e.rightFrom("an", 60).Code; c != http.StatusOK {
		t.Fatalf("right password after %d wrong ones: %d", accountFailMax-1, c)
	}
	for i := 0; i < accountFailMax-1; i++ {
		e.wrongFrom("an", 70+i)
	}
	if c := e.rightFrom("an", 61).Code; c != http.StatusOK {
		t.Errorf("the count was not cleared by the right sign-in: %d", c)
	}
}

func TestAnUnknownNameIsRefusedLikeAKnownOne(t *testing.T) {
	e := securityEnv(t)
	lockAccount(e, "an")
	lockAccount(e, "nobody")
	known := e.rightFrom("an", 80)
	unknown := e.rightFrom("nobody", 81)
	if known.Code != unknown.Code || known.Body != unknown.Body {
		t.Errorf("the answer tells a real account from a made-up one:\n%d %s\n%d %s", known.Code, known.Body, unknown.Code, unknown.Body)
	}
}

func TestManagerUnlocksAnAccountAndSeesTheLock(t *testing.T) {
	e := securityEnv(t)
	lockAccount(e, "an")

	list := e.as("admin", "GET", "/api/users", "")
	if list.Code != 200 {
		t.Fatalf("users: %d %s", list.Code, list.Body)
	}
	var users struct {
		Users []struct {
			Name        string `json:"name"`
			LockedUntil string `json:"locked_until"`
		}
	}
	if err := json.Unmarshal(list.Body.Bytes(), &users); err != nil {
		t.Fatalf("not JSON: %s", list.Body)
	}
	seen := map[string]string{}
	for _, u := range users.Users {
		seen[u.Name] = u.LockedUntil
	}
	if want := e.now.Add(accountLockWindow).UTC().Format(time.RFC3339); seen["an"] != want {
		t.Errorf("an: locked_until=%q, want %q (when the first failure leaves the window)", seen["an"], want)
	}
	if seen["vi"] != "" || len(seen) < 5 {
		t.Errorf("an account that is not locked has locked_until: %v", seen)
	}

	if c := e.rightFrom("an", 89).Code; c != http.StatusTooManyRequests {
		t.Errorf("a locked account signing in to unlock itself: %d", c)
	}
	if w := e.as("vi", "POST", "/api/users/an/unlock", ""); w.Code != http.StatusForbidden {
		t.Errorf("a viewer unlocking: %d", w.Code)
	}
	if w := e.as("admin", "POST", "/api/users/vi/unlock", ""); w.Code != http.StatusConflict {
		t.Errorf("unlocking an account that is not locked: %d", w.Code)
	}
	if w := e.as("admin", "POST", "/api/users/bad%20name/unlock", ""); w.Code != http.StatusBadRequest {
		t.Errorf("a bad name: %d", w.Code)
	}
	if w := e.as("admin", "POST", "/api/users/an/unlock", ""); w.Code != 200 {
		t.Fatalf("unlock: %d %s", w.Code, w.Body)
	}
	if e.auditCount("user=an unlocked") != 1 {
		t.Errorf("the unlock is audited under the manager")
	}
	if c := e.rightFrom("an", 90).Code; c != http.StatusOK {
		t.Errorf("an cannot sign in after the unlock: %d", c)
	}
}

func TestWrongCurrentPasswordsInAccountCountLikeWrongSignIns(t *testing.T) {
	e := securityEnv(t)
	cookies, csrf := e.loginAs("an")
	change := func(current string) *lockResult {
		w := e.do(req{method: "POST", path: "/api/me/password", cookies: cookies, headers: map[string]string{"X-CSRF-Token": csrf},
			body: `{"current":"` + current + `","new":"a long enough new password"}`})
		return &lockResult{Code: w.Code, Body: w.Body.String()}
	}
	for i := 0; i < accountFailMax; i++ {
		if c := change("wrong").Code; c != http.StatusForbidden {
			t.Fatalf("wrong current password %d: %d", i+1, c)
		}
	}
	if got := change("correct horse"); got.Code != http.StatusTooManyRequests {
		t.Errorf("a stolen session kept guessing: the right password was taken: %d %s", got.Code, got.Body)
	}
}

func TestManagerEndsASessionOfAnotherAccount(t *testing.T) {
	e := securityEnv(t)
	ca, csrfa := e.loginAs("admin")
	cv, csrfv := e.loginAs("vi")
	cn, csrfn := e.loginAs("an")
	hv := auth.Handle(cv[0].Value)
	call := func(c []*http.Cookie, csrf, path string) int {
		return e.do(req{method: "DELETE", path: path, cookies: c, headers: map[string]string{"X-CSRF-Token": csrf}}).Code
	}
	if c := call(cn, csrfn, "/api/security/sessions/"+hv+"?all=1"); c != http.StatusForbidden {
		t.Errorf("an analyst ending vi's session: %d", c)
	}
	if c := call(cn, csrfn, "/api/security/sessions/"+hv); c != http.StatusNotFound {
		t.Errorf("without all=1 only one's own: %d", c)
	}
	if c := e.do(req{method: "GET", path: "/api/me", cookies: cv, headers: map[string]string{"X-CSRF-Token": csrfv}}).Code; c != 200 {
		t.Fatalf("vi's session was touched: %d", c)
	}
	if c := call(ca, csrfa, "/api/security/sessions/"+hv+"?all=1"); c != 200 {
		t.Fatalf("manager ending vi's session: %d", c)
	}
	if c := e.do(req{method: "GET", path: "/api/me", cookies: cv, headers: map[string]string{"X-CSRF-Token": csrfv}}).Code; c != http.StatusUnauthorized {
		t.Errorf("vi's ended session still works: %d", c)
	}
	if e.auditCount("end session "+hv+" of vi") != 1 {
		t.Errorf("the audit does not name whose session ended")
	}
	if c := call(ca, csrfa, "/api/security/sessions/"+hv+"?all=1"); c != http.StatusNotFound {
		t.Errorf("twice: %d", c)
	}
}
