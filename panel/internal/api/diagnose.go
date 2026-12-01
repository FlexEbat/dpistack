package api

import "net/http"

// diagnose handles GET /api/diagnose/{id}: what `dpistack diagnose <id>` says
// about a part, so that the Components screen can show why one does not run.
// It is the state and the last lines of the log that the Logs screen already
// shows, so it asks for the same permission.
func (s *server) diagnose(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !componentID.MatchString(id) {
		writeError(w, http.StatusNotFound, "no such component")
		return
	}
	text, err := s.cfg.Ctl.Diagnose(r.Context(), id)
	if err != nil {
		ctlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "text": text})
}
