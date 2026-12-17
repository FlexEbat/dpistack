package api

import (
	"context"
	"net/http"
	"os/exec"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/apphist"
)

// systemGet handles GET /api/system: the state of the host and its
// interfaces. The capture flag of an interface comes from `ctl iface list`
// (the IFACES of the config); when that fails the flag is left out rather
// than guessed.
func (s *server) systemGet(w http.ResponseWriter, r *http.Request) {
	if s.cfg.System == nil {
		writeError(w, http.StatusNotFound, "the system page is switched off")
		return
	}
	info := s.cfg.System.Read()
	if s.cfg.Ctl != nil {
		if names, err := s.cfg.Ctl.IfaceList(r.Context()); err == nil {
			capturing := map[string]bool{}
			for _, n := range names {
				capturing[n] = true
			}
			ctx, cancel := context.WithTimeout(r.Context(), time.Second)
			defer cancel()
			for i := range info.Interfaces {
				v := capturing[info.Interfaces[i].Name]
				info.Interfaces[i].Capture = &v
				if v && !strings.HasPrefix(info.Interfaces[i].Name, "-") && ctx.Err() == nil {
					if out, err := exec.CommandContext(ctx, "ethtool", "-k", info.Interfaces[i].Name).Output(); err == nil {
						info.Interfaces[i].Offloads = offloadFlags(string(out))
					}
				}
			}
		}
	}
	writeJSON(w, http.StatusOK, info)
}

// ifaceHistory handles GET /api/system/interfaces/history: the byte rate of
// each interface over the last hour, for the sparklines of the Network
// screen. It is kept in memory, so a panel that just started answers with
// few or no points.
func (s *server) ifaceHistory(w http.ResponseWriter, r *http.Request) {
	if s.cfg.IfHist == nil {
		writeError(w, http.StatusNotFound, "the interface history is switched off")
		return
	}
	switch r.URL.Query().Get("range") {
	case "", "1h":
		writeJSON(w, http.StatusOK, s.cfg.IfHist.Query())
	case "24h":
		writeJSON(w, http.StatusOK, s.cfg.IfHist.Day())
	default:
		writeError(w, http.StatusBadRequest, "range must be 1h or 24h")
	}
}

// trafficHistory handles GET /api/traffic/history?range=24h[&by=device|&device=ADDR]:
// the bytes of each application (or of each device with by=device, or of the
// applications of one device with device=ADDR) over 1h, 6h, 24h or 7d, from
// the flows the panel has counted.
func (s *server) trafficHistory(w http.ResponseWriter, r *http.Request) {
	if s.cfg.AppHistory == nil {
		writeError(w, http.StatusNotFound, "the traffic history is switched off: there is no eve.json to count flows from")
		return
	}
	rng := r.URL.Query().Get("range")
	if rng == "" {
		rng = "24h"
	}
	// five applications and the rest as Other: the chart has five colours for
	// applications and one grey for Other
	by := r.URL.Query().Get("by")
	if by == "" {
		by = "app"
	}
	device := r.URL.Query().Get("device")
	switch {
	case by != "app" && by != "device":
		writeError(w, http.StatusBadRequest, "by: app or device")
		return
	case device != "" && by != "app":
		writeError(w, http.StatusBadRequest, "device: only with by=app, it names the device whose applications are wanted")
		return
	case device != "" && !apphist.IsLocal(device):
		writeError(w, http.StatusBadRequest, "device: a private, link local or loopback address")
		return
	}
	res, ok := s.cfg.AppHistory.QueryBy(rng, 5, by, device)
	if !ok {
		writeError(w, http.StatusBadRequest, "range: one of "+strings.Join(apphist.Ranges(), ", "))
		return
	}
	writeJSON(w, http.StatusOK, res)
}

// Keep only the four features controlled by NIC_OFFLOADS_OFF.
func offloadFlags(out string) map[string]bool {
	names := map[string]string{"generic-receive-offload": "gro", "large-receive-offload": "lro", "generic-segmentation-offload": "gso", "tcp-segmentation-offload": "tso"}
	flags := map[string]bool{}
	for _, line := range strings.Split(out, "\n") {
		key, val, _ := strings.Cut(line, ":")
		f := strings.Fields(val)
		if n := names[key]; n != "" && len(f) > 0 && (f[0] == "on" || f[0] == "off") {
			flags[n] = f[0] == "on"
		}
	}
	return flags
}
