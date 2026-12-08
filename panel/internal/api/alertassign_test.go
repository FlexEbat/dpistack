package api

import (
	"net/http"
	"strings"
	"testing"
)

func TestAlertCenterAssignRunsTheVerbAsThePanelUser(t *testing.T) {
	e := alertEnv(t)
	if w := e.as("an", "POST", "/api/alert-center", `{"action":"assign","key":"watch:disk.free","to":"admin","note":"disk"}`); w.Code != 200 {
		t.Fatalf("assign: %d %s", w.Code, w.Body)
	}
	if !strings.Contains(e.calls(), "alerts assign watch:disk.free --to admin --note disk --by an\n") {
		t.Errorf("assign arguments: %q", e.calls())
	}
	// "me" is the user who asks, so a screen needs not know its own name.
	if w := e.as("an", "POST", "/api/alert-center", `{"action":"assign","key":"sid:5","to":"me"}`); w.Code != 200 {
		t.Fatalf("assign to me: %d %s", w.Code, w.Body)
	}
	if !strings.Contains(e.calls(), "alerts assign sid:5 --to an --by an\n") {
		t.Errorf("me is not the asking user: %q", e.calls())
	}
	if w := e.as("an", "POST", "/api/alert-center", `{"action":"unassign","key":"sid:5"}`); w.Code != 200 {
		t.Fatalf("unassign: %d %s", w.Code, w.Body)
	}
	if !strings.Contains(e.calls(), "alerts unassign sid:5 --by an\n") {
		t.Errorf("unassign arguments: %q", e.calls())
	}
}

func TestAlertCenterAssignRefusesBadInputBeforeCtl(t *testing.T) {
	e := alertEnv(t)
	for name, c := range map[string]struct {
		body string
		code int
	}{
		"no to":           {`{"action":"assign","key":"sid:1"}`, http.StatusBadRequest},
		"bad to":          {`{"action":"assign","key":"sid:1","to":"a b"}`, http.StatusBadRequest},
		"injection in to": {`{"action":"assign","key":"sid:1","to":"an;rm"}`, http.StatusBadRequest},
		"to on ack":       {`{"action":"ack","key":"sid:1","to":"an"}`, http.StatusBadRequest},
		"to on unassign":  {`{"action":"unassign","key":"sid:1","to":"an"}`, http.StatusBadRequest},
		"for on assign":   {`{"action":"assign","key":"sid:1","to":"an","for":"1h"}`, http.StatusBadRequest},
		"nobody":          {`{"action":"assign","key":"sid:1","to":"nobody"}`, http.StatusNotFound},
		"a disabled user": {`{"action":"assign","key":"sid:1","to":"off"}`, http.StatusNotFound},
		"bad key":         {`{"action":"assign","key":"../x","to":"an"}`, http.StatusBadRequest},
	} {
		if w := e.as("an", "POST", "/api/alert-center", c.body); w.Code != c.code {
			t.Errorf("%s: %d %s, want %d", name, w.Code, w.Body, c.code)
		}
	}
	if strings.Contains(e.calls(), "alerts assign") || strings.Contains(e.calls(), "alerts unassign") {
		t.Errorf("a refused request reached the verb: %q", e.calls())
	}
	// A viewer may read the list but not assign.
	if w := e.as("vi", "POST", "/api/alert-center", `{"action":"assign","key":"sid:1","to":"an"}`); w.Code != http.StatusForbidden {
		t.Errorf("viewer assigning: %d", w.Code)
	}
}

func TestAlertCenterListFiltersByAssignee(t *testing.T) {
	e := alertEnv(t)
	if w := e.as("an", "GET", "/api/alert-center?assignee=mine", ""); w.Code != 200 {
		t.Fatalf("mine: %d %s", w.Code, w.Body)
	}
	if !strings.Contains(e.calls(), "alerts list --json --assignee an\n") {
		t.Errorf("mine is the asking user: %q", e.calls())
	}
	if w := e.as("vi", "GET", "/api/alert-center?assignee=none", ""); w.Code != 200 {
		t.Fatalf("none: %d", w.Code)
	}
	if !strings.Contains(e.calls(), "alerts list --json --assignee none\n") {
		t.Errorf("none: %q", e.calls())
	}
	if w := e.as("vi", "GET", "/api/alert-center?assignee=admin&state=new", ""); w.Code != 200 {
		t.Fatalf("a name: %d", w.Code)
	}
	if !strings.Contains(e.calls(), "alerts list --json --state new --assignee admin\n") {
		t.Errorf("a name: %q", e.calls())
	}
	before := len(e.calls())
	for _, q := range []string{"assignee=a%20b", "assignee=an;rm", "assignee=../x"} {
		if w := e.as("vi", "GET", "/api/alert-center?"+q, ""); w.Code != http.StatusBadRequest {
			t.Errorf("%s: %d", q, w.Code)
		}
	}
	if len(e.calls()) != before {
		t.Errorf("a refused filter reached the verb")
	}
}
