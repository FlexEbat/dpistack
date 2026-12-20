package api

import (
	"strings"
	"testing"

	"github.com/FlexEbat/dpistack/panel/internal/monitor"
)

func TestNetworkContracts(t *testing.T) {
	e := setup(t, func(c *Config, _ string) { c.Monitors, _ = monitor.New("", nil) })
	for _, path := range []string{"?from=no", "?to=2025-02-01T00:00:00Z&from=2025-02-02T00:00:00Z", "?q=x", "?from=1&from=2"} {
		if w := e.as("admin", "GET", "/api/network"+path, ""); w.Code != 400 {
			t.Fatalf("%s %d", path, w.Code)
		}
	}
}
func TestNetworkMonitorRoundTrip(t *testing.T) {
	e := setup(t, func(c *Config, _ string) { c.Monitors, _ = monitor.New("", nil) })
	const url = "/api/network/monitors"
	if w := e.as("admin", "PUT", url, `{"Name":"router","Kind":"ping","Target":"192.0.2.1"}`); w.Code != 200 {
		t.Fatal(w.Code, w.Body)
	}
	if w := e.as("admin", "GET", url, ""); w.Code != 200 || !strings.Contains(w.Body.String(), `"Target":"192.0.2.1"`) {
		t.Fatal(w.Code, w.Body)
	}
	if w := e.as("admin", "DELETE", url, `{"Name":"router"}`); w.Code != 200 {
		t.Fatal(w.Code, w.Body)
	}
}
