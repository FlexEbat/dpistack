package monitor

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/ctl"
)

type fake struct {
	secret ctl.Credentials
	states []bool
}

func (f *fake) Credentials(_ context.Context, op, _ string, c ctl.Credentials) (ctl.Credentials, error) {
	if op == "set" {
		f.secret = c
	}
	return f.secret, nil
}
func (f *fake) Transition(_ context.Context, _, _ string, failed bool) error {
	f.states = append(f.states, failed)
	return nil
}

func TestSNMPSecretsStayInControl(t *testing.T) {
	f := new(fake)
	path := filepath.Join(t.TempDir(), "prefs.json")
	m, err := New(path, f)
	if err != nil {
		t.Fatal(err)
	}
	target := Target{Name: "switch", Kind: "snmp", Target: "192.0.2.2", Version: "2c"}
	c := ctl.Credentials{Community: "sample-community"}
	if err = m.Change(t.Context(), true, false, target, c); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(m.file)
	if err != nil {
		t.Fatal(err)
	}
	other, err := New(path, f)
	if err != nil {
		t.Fatal(err)
	}
	list := other.List(true)
	response, _ := json.Marshal(list)
	if len(list) != 1 || list[0].Every != 60 || list[0].Threshold != 3 || f.secret.Community != c.Community || strings.Contains(string(raw)+string(response), c.Community) {
		t.Fatal("device persistence or credential isolation")
	}
	if err = m.Change(t.Context(), true, true, target, ctl.Credentials{}); err != nil || len(m.List(true)) != 0 {
		t.Fatal("delete")
	}
}
func TestProbeThresholdAndRecovery(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/fail" {
			w.WriteHeader(504)
		}
	}))
	defer srv.Close()
	f := new(fake)
	m, _ := New("", f)
	e := &Entry{Target: Target{Name: "web", Kind: "http", Target: srv.URL + "/fail", Every: 60, Threshold: 2}}
	for range 3 {
		m.check(t.Context(), e)
	}
	if !e.Failing || len(f.states) != 1 || !f.states[0] || e.Samples[0].Status != "504" {
		t.Fatal(e)
	}
	e.Target.Target = srv.URL
	m.check(t.Context(), e)
	if e.Failing || len(f.states) != 2 || f.states[1] {
		t.Fatal(f.states)
	}
	e.record(Sample{At: time.Now().Unix() + 86401}, nil)
	if len(e.Samples) != 1 {
		t.Fatal("expired results")
	}
}
func TestTargetValidation(t *testing.T) {
	for _, test := range []struct {
		kind, value string
		valid       bool
	}{
		{"tcp", "host.example:443", true}, {"tcp", "host:65536", false}, {"ping", "-c8", false}, {"ping", "224.0.0.1", false}, {"http", "http://user:pw@example.org", false}, {"https", "https://example.org/", true}, {"https", "http://example.org/", false}} {
		target := Target{Name: "probe", Kind: test.kind, Target: test.value, Every: 30, Threshold: 1}
		if target.Valid(false, ctl.Credentials{}) != test.valid {
			t.Error(test)
		}
	}
}

func TestWriteFailureLeavesDeviceAndCredentialsUntouched(t *testing.T) {
	f := new(fake)
	m, _ := New("", f)
	target := Target{Name: "printer", Kind: "snmp", Target: "192.0.2.3", Version: "2c"}
	if err := m.Change(t.Context(), true, false, target, ctl.Credentials{Community: "first"}); err != nil {
		t.Fatal(err)
	}
	m.file = filepath.Join(t.TempDir(), "missing", "monitors.json")
	target.Target = "192.0.2.4"
	if err := m.Change(t.Context(), true, false, target, ctl.Credentials{Community: "second"}); err == nil {
		t.Fatal("missing directory accepted")
	}
	if f.secret.Community != "first" || m.List(true)[0].Target.Target != "192.0.2.3" {
		t.Fatal("failed edit changed device")
	}
}
