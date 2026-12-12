package api

import (
	"encoding/json"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"

	"github.com/FlexEbat/dpistack/panel/internal/geoip"
)

// maxGeoIPs is how many addresses one request may ask about. The screens ask
// for what they show on a page, a few dozen at most.
const maxGeoIPs = 100

// geoipGet handles GET /api/geoip[?ip=a,b,c]: whether the databases are there,
// where they came from and how old they are, and for each address asked about
// where it is and who owns it. The addresses are looked up in files on this
// host; nothing is sent anywhere.
func (s *server) geoipGet(w http.ResponseWriter, r *http.Request) {
	res := map[string]any{"enabled": s.geo != nil}
	if s.geo == nil {
		writeJSON(w, http.StatusOK, res)
		return
	}
	country, city, asn := s.geo.Available()
	res["default_mode"] = s.geoShow()
	res["databases"] = map[string]bool{"country": country, "city": city, "asn": asn}
	var st struct {
		Updated int64             `json:"updated_epoch"`
		Sources map[string]string `json:"sources"`
		Error   string            `json:"last_error"`
	}
	if raw, err := os.ReadFile(filepath.Join(s.cfg.GeoIPDir, "geoip.json")); err == nil {
		_ = json.Unmarshal(raw, &st)
	}
	res["updated_epoch"] = st.Updated
	res["sources"] = st.Sources
	res["last_error"] = st.Error
	res["attributions"] = geoip.Attributions(st.Sources)

	results := map[string]geoip.Info{}
	if q := strings.TrimSpace(r.URL.Query().Get("ip")); q != "" {
		parts := strings.Split(q, ",")
		if len(parts) > maxGeoIPs {
			writeError(w, http.StatusBadRequest, "too many addresses: at most 100 in one request")
			return
		}
		for _, p := range parts {
			p = strings.TrimSpace(p)
			a, err := netip.ParseAddr(p)
			if err != nil {
				writeError(w, http.StatusBadRequest, "bad address in ip")
				return
			}
			results[p] = s.geo.Lookup(a)
		}
	}
	res["results"] = results
	writeJSON(w, http.StatusOK, res)
}

// geoipUpdate handles POST /api/geoip/update: the "Update now" of the
// Databases card. It runs the same verb as the timer (`dpistack geoip update`),
// which takes its own lock, so two clicks do not download twice; the panel
// opens the new files by itself within half a minute.
func (s *server) geoipUpdate(w http.ResponseWriter, r *http.Request) {
	if s.geo == nil {
		writeError(w, http.StatusNotFound, "GeoIP is off (GEOIP=off)")
		return
	}
	out, err := s.cfg.Ctl.GeoIPUpdate(r.Context())
	if err != nil {
		ctlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "output": out})
}

// geoShow is the mode the screens start with: GEOIP_SHOW, or full when the
// flag was not given or holds something else.
func (s *server) geoShow() string {
	switch s.cfg.GeoIPShow {
	case "country", "owner", "off":
		return s.cfg.GeoIPShow
	}
	return "full"
}
