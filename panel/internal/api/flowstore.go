package api

import (
	"context"
	"net/http"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
)

func (s *server) storeInfo(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Store == nil {
		writeJSON(w, 200, map[string]bool{"available": false})
		return
	}
	info, err := s.cfg.Store.Info(r.Context())
	if err != nil {
		writeError(w, 503, "event history unavailable")
		return
	}
	writeJSON(w, 200, info)
}

func (s *server) storedEvents(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Store == nil {
		writeJSON(w, 200, map[string]any{"available": false, "events": []eveEvent{}})
		return
	}
	v := r.URL.Query()
	if r.URL.Path == "/api/eve" {
		if since := v.Get("since"); since != "" {
			v.Set("from", since)
		}
		v.Del("since")
		// The extra inspection fields belong to the history endpoint.
		for _, name := range []string{"flow_id", "category", "raw"} {
			if v.Has(name) {
				writeError(w, 400, "invalid flow store filter: "+name)
				return
			}
		}
	}
	q, err := flowstore.ParseQuery(v)
	if err != nil {
		writeError(w, 400, err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	page, err := s.cfg.Store.Search(ctx, q)
	if err != nil {
		writeError(w, 503, "event history unavailable")
		return
	}
	present := true
	if s.cfg.Eve != nil {
		page.Types = append(page.Types, s.cfg.Eve.Types()...)
		present = s.cfg.Eve.Present() || len(page.Events) > 0
	}
	writeJSON(w, 200, map[string]any{"available": true, "events": page.Events, "types": page.Types, "next_cursor": page.Cursor, "file_present": present})
}
