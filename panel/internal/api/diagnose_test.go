package api

import (
	"net/http"
	"strings"
	"testing"
)

// The Components screen asks why a part does not run: GET /api/diagnose/{id}
// gives what `dpistack diagnose <id>` prints (state, exit status, last log
// lines). It needs no more than the Logs screen does, which shows the same lines.
func TestDiagnoseGivesTheReasonOfAPartThatDoesNotRun(t *testing.T) {
	f := newFakeCtl(t)
	e := setup(t, withCtl(f))
	cookies, _ := e.login()

	w := e.do(req{method: "GET", path: "/api/diagnose/rules", cookies: cookies})
	if w.Code != http.StatusOK {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	body := w.Body.String()
	if !strings.Contains(body, `"id":"rules"`) || !strings.Contains(body, "no connection to the rule server") {
		t.Fatalf("the answer must carry the id and the text: %s", body)
	}
	if !f.called(t, "diagnose rules") {
		t.Fatalf("ctl was not asked: %q", f.calls(t))
	}
}

func TestDiagnoseOfARunningPartSaysSo(t *testing.T) {
	e := setup(t, withCtl(newFakeCtl(t)))
	cookies, _ := e.login()
	w := e.do(req{method: "GET", path: "/api/diagnose/suricata", cookies: cookies})
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "every selected part is running") {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
}

func TestDiagnoseRefusesWhatIsNotAComponentBeforeCallingCtl(t *testing.T) {
	f := newFakeCtl(t)
	e := setup(t, withCtl(f))
	cookies, _ := e.login()
	for _, id := range []string{"..%2Fetc", "Rules", "a%20b", "x%3Bid"} {
		w := e.do(req{method: "GET", path: "/api/diagnose/" + id, cookies: cookies})
		if w.Code != http.StatusNotFound && w.Code != http.StatusBadRequest {
			t.Errorf("%q: %d, want 404 or 400", id, w.Code)
		}
	}
	if n := f.callsStarting(t, "diagnose"); n != 0 {
		t.Fatalf("ctl was called for a bad id: %q", f.calls(t))
	}
	// A well-formed name that ctl does not know is the answer of ctl.
	w := e.do(req{method: "GET", path: "/api/diagnose/nosuch", cookies: cookies})
	if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "unknown part") {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
}

func TestDiagnoseNeedsASession(t *testing.T) {
	e := setup(t, withCtl(newFakeCtl(t)))
	if w := e.do(req{method: "GET", path: "/api/diagnose/rules"}); w.Code != http.StatusUnauthorized {
		t.Fatalf("%d, want 401", w.Code)
	}
}
