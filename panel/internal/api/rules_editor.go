package api

import (
	"context"
	"encoding/json"
	"io/fs"
	"net/http"
	"net/url"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

// Read fixed metadata from the local binary without running a privileged verb.
type ruleKeyword struct {
	Name          string `json:"name"`
	Description   string `json:"description"`
	Documentation string `json:"documentation"`
}

var keywordName = regexp.MustCompile(`^[a-zA-Z0-9._-]+$`)

func keywordRows(csv string) []ruleKeyword {
	rows := []ruleKeyword{}
	for _, line := range strings.Split(csv, "\n") {
		fields := strings.Split(strings.TrimSuffix(strings.TrimSpace(line), ";"), ";")
		if len(fields) < 5 || fields[0] == "name" || !keywordName.MatchString(fields[0]) {
			continue
		}
		link := fields[len(fields)-1]
		if u, err := url.Parse(link); err != nil || u.Scheme != "https" || u.Host != "docs.suricata.io" || u.User != nil {
			link = ""
		}
		rows = append(rows, ruleKeyword{fields[0], strings.Join(fields[1:len(fields)-3], ";"), link})
	}
	return rows
}

func (s *server) rulesKeywords(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()
	version := ""
	rows := []ruleKeyword{}
	if path, err := exec.LookPath("suricata"); err == nil {
		if out, err := exec.CommandContext(ctx, path, "-V").Output(); err == nil {
			version = strings.TrimSpace(strings.TrimPrefix(string(out), "This is Suricata version "))
		}
		if out, err := exec.CommandContext(ctx, path, "--list-keywords=csv").Output(); err == nil {
			rows = keywordRows(string(out))
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"version": version, "keywords": rows})
}

// Build the static catalogue from the embedded files. No manifest to update.
func (s *server) ruleTemplates(w http.ResponseWriter, r *http.Request) {
	names, _ := fs.Glob(s.cfg.Web, "rules/templates/*.json")
	rules := []json.RawMessage{}
	for _, name := range names {
		data, err := fs.ReadFile(s.cfg.Web, name)
		if err != nil || !json.Valid(data) {
			http.Error(w, "invalid template", http.StatusInternalServerError)
			return
		}
		rules = append(rules, data)
	}
	writeJSON(w, http.StatusOK, rules)
}
