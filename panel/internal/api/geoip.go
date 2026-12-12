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

// geoShow is the mode the screens start with: GEOIP_SHOW, or full when the
// flag was not given or holds something else.
func (s *server) geoShow() string {
	switch s.cfg.GeoIPShow {
	case "country", "owner", "off":
		return s.cfg.GeoIPShow
	}
	return "full"
}
