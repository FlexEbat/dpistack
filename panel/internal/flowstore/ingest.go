package flowstore

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/netip"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

type position struct {
	Offset   int64
	Size     int64
	Modified int64
	Prefix   [32]byte
}

func (s *Store) restore() {
	data, _ := os.ReadFile(filepath.Join(s.Dir, "offsets.json"))
	if json.Unmarshal(data, &s.offsets) != nil || s.offsets == nil {
		s.offsets = map[string]position{}
	}
}

var rotation = regexp.MustCompile(`^([.-][0-9]+)(\.gz)?$`)

// Poll also visits numbered and date-stamped rotations, including gzip
// archives. File identity survives rename. A unique event key protects
// against a crash between committing a day and replacing the checkpoint.
func (s *Store) Poll(ctx context.Context) error {
	s.writer.Lock()
	defer s.writer.Unlock()
	if err := s.retain(ctx); err != nil {
		return err
	}
	if s.Source == "" {
		return nil
	}
	paths, err := os.ReadDir(filepath.Dir(s.Source))
	if err != nil {
		return err
	}
	next := map[string]position{}
	var first error
	changed := false
	// Catch up on the active file before any large archive.
	files := []string{s.Source}
	for _, p := range paths {
		suffix, ok := strings.CutPrefix(p.Name(), filepath.Base(s.Source))
		if ok && rotation.MatchString(suffix) && p.Type().IsRegular() {
			files = append(files, s.Source+suffix)
		}
	}
	for _, path := range files {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		st, err := os.Lstat(path)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return err
		}
		if !st.Mode().IsRegular() {
			continue
		}
		stat := st.Sys().(*syscall.Stat_t)
		key := fmt.Sprintf("%d:%d", stat.Dev, stat.Ino)
		prev := s.offsets[key]
		pos := prev
		if pos.Offset < 0 {
			pos = position{}
		}
		if pos.Size != st.Size() || pos.Modified != st.ModTime().UnixNano() {
			changed = true
			if err = s.read(ctx, path, st, &pos); err != nil && first == nil {
				first = err
			}
		}
		next[key] = pos
	}
	if changed || len(next) != len(s.offsets) {
		data, err := json.Marshal(next)
		if err != nil {
			return err
		}
		dest := filepath.Join(s.Dir, "offsets.json")
		if err = os.WriteFile(dest+".new", data, 0600); err != nil {
			return err
		}
		if err = os.Rename(dest+".new", dest); err != nil {
			return err
		}
		s.offsets = next
	}
	return first
}

func (s *Store) retain(ctx context.Context) error {
	s.files.Lock()
	defer s.files.Unlock()
	return s.prune(ctx)
}

func (s *Store) read(ctx context.Context, path string, st os.FileInfo, pos *position) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	current, err := f.Stat()
	if err != nil {
		return err
	}
	if !os.SameFile(st, current) {
		return errors.New("EVE rotated during open")
	}
	var r io.Reader = f
	compressed := strings.HasSuffix(path, ".gz")
	if compressed {
		gz, err := gzip.NewReader(f)
		if err != nil {
			return err
		}
		defer gz.Close()
		r = gz
		*pos = position{}
	} else {
		var prefix [256]byte
		n, _ := f.ReadAt(prefix[:min(pos.Offset, 256)], 0)
		if st.Size() < pos.Offset || sha256.Sum256(prefix[:n]) != pos.Prefix {
			*pos = position{}
		}
		if _, err = f.Seek(pos.Offset, io.SeekStart); err != nil {
			return err
		}
		r = io.LimitReader(f, st.Size()-pos.Offset)
	}
	reader := bufio.NewReaderSize(r, eve.MaxLine+1)
	offset := pos.Offset
	var batch []record
	size := 0
	cutoff := s.Now().Add(-s.MaxAge)
	flush := func() error {
		if err := s.insert(ctx, batch); err != nil {
			return err
		}
		batch = nil
		size = 0
		pos.Offset = offset
		if !compressed {
			var prefix [256]byte
			n, _ := f.ReadAt(prefix[:min(offset, 256)], 0)
			pos.Prefix = sha256.Sum256(prefix[:n])
		}
		return nil
	}
	for {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		line, err := reader.ReadSlice('\n')
		if err == io.EOF {
			break
		}
		if err == bufio.ErrBufferFull {
			start := offset
			for err == bufio.ErrBufferFull {
				offset += int64(len(line))
				line, err = reader.ReadSlice('\n')
			}
			if err == io.EOF {
				offset = start
				break
			}
			if err != nil {
				return err
			}
			offset += int64(len(line))
			continue
		}
		if err != nil {
			return err
		}
		offset += int64(len(line))
		if rec, ok := s.decode(bytes.TrimSpace(line), offset, cutoff); ok {
			batch = append(batch, rec)
			size += len(line)
		}
		if len(batch) >= 2048 || size >= 4<<20 {
			if err := flush(); err != nil {
				return err
			}
		}
	}
	if err := flush(); err != nil {
		return err
	}
	pos.Size = st.Size()
	pos.Modified = st.ModTime().UnixNano()
	return nil
}

type record struct {
	Timestamp string
	Type      string `json:"event_type"`
	Src       string `json:"src_ip"`
	Dst       string `json:"dest_ip"`
	Sport     int    `json:"src_port"`
	Dport     int    `json:"dest_port"`
	App       string `json:"app_proto"`
	Proto     string
	NDPI      struct {
		App   string `json:"app_protocol"`
		Proto string
	}
	TLS struct{ SNI string }
	DNS struct {
		RRName  string
		Queries []struct{ RRName string }
	}
	HTTP  struct{ Hostname string }
	Host  any
	Alert *struct {
		SID      int64 `json:"signature_id"`
		Severity int
	}
	ts                         time.Time
	raw, mark, country, domain string
	offset                     int64
}

func (s *Store) decode(line []byte, offset int64, cutoff time.Time) (record, bool) {
	var e record
	if json.Unmarshal(line, &e) != nil || e.Type == "" || len(e.Type) > 32 {
		return e, false
	}
	t, err := time.Parse(time.RFC3339Nano, e.Timestamp)
	if err != nil {
		t, err = time.Parse("2006-01-02T15:04:05-0700", e.Timestamp)
	}
	if err != nil || t.Before(cutoff) || t.After(s.Now().Add(5*time.Minute)) {
		return e, false
	}
	if e.Type == "alert" && e.Alert == nil {
		return e, false
	}
	e.ts = t.UTC()
	for _, addr := range []*string{&e.Src, &e.Dst} {
		if a, err := netip.ParseAddr(*addr); err == nil {
			*addr = a.String()
		}
	}
	e.raw = string(line)
	e.offset = offset
	if e.NDPI.Proto != "" && !strings.EqualFold(e.NDPI.Proto, "unknown") {
		e.NDPI.App = e.NDPI.Proto
	}
	e.domain = e.DNS.RRName
	if e.domain == "" && len(e.DNS.Queries) > 0 {
		e.domain = e.DNS.Queries[0].RRName
	}
	if e.domain == "" {
		e.domain = e.HTTP.Hostname
	}
	if e.domain == "" {
		e.domain = e.TLS.SNI
	}
	if h, ok := e.Host.(string); !ok || h == "" {
		e.Host = e.HTTP.Hostname
	}
	if s.Geo != nil {
		for _, ip := range []string{e.Dst, e.Src} {
			if a, err := netip.ParseAddr(ip); err == nil {
				if c := s.Geo.Lookup(a).Country; c != "" {
					e.country = c
					break
				}
			}
		}
	}
	return e, true
}

const schema = `PRAGMA auto_vacuum=FULL;
 CREATE TABLE IF NOT EXISTS events(
 id INTEGER PRIMARY KEY, ts INTEGER NOT NULL, fingerprint BLOB NOT NULL,
 kind TEXT, src TEXT, dst TEXT, sport INTEGER, dport INTEGER,
 app TEXT, proto TEXT, ndpi TEXT, sni TEXT, domain TEXT, host TEXT, country TEXT,
 sid INTEGER, sev INTEGER, mark TEXT, raw TEXT NOT NULL, UNIQUE(ts,fingerprint));
 CREATE INDEX IF NOT EXISTS by_kind ON events(kind,ts);
 CREATE INDEX IF NOT EXISTS by_src ON events(src,ts);
 CREATE INDEX IF NOT EXISTS by_dst ON events(dst,ts);
 CREATE INDEX IF NOT EXISTS by_sid ON events(sid,ts);
 CREATE INDEX IF NOT EXISTS by_flow ON events(` + flowIDExpr + `,ts);`

func (s *Store) insert(ctx context.Context, batch []record) error {
	if len(batch) == 0 {
		return nil
	}
	var alerts []*record
	var lines strings.Builder
	days := map[string][]*record{}
	for i := range batch {
		e := &batch[i]
		day := e.ts.Format(dayFormat)
		days[day] = append(days[day], e)
		if e.Type == "alert" && s.Mark != nil {
			alerts = append(alerts, e)
			lines.WriteString(e.raw)
			lines.WriteByte('\n')
		}
	}
	if len(alerts) > 0 {
		marks, err := s.Mark(ctx, []byte(lines.String()))
		if err != nil {
			return err
		}
		if len(marks) != 0 && len(marks) != len(alerts) {
			return errors.New("wrong number of exception marks")
		}
		for i, m := range marks {
			alerts[i].mark = m
		}
	}
	s.files.Lock()
	defer s.files.Unlock()
	for day, rows := range days {
		if err := s.writeDay(ctx, day, rows); err != nil {
			return err
		}
	}
	return s.prune(ctx)
}

func (s *Store) writeDay(ctx context.Context, day string, rows []*record) error {
	db, err := s.open(day, true)
	if err != nil {
		return err
	}
	defer db.Close()
	if _, err = db.ExecContext(ctx, schema); err != nil {
		return err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stmt, err := tx.PrepareContext(ctx, `INSERT OR IGNORE INTO events VALUES(NULL,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, e := range rows {
		var sid int64
		var sev int
		if e.Alert != nil {
			sid, sev = e.Alert.SID, e.Alert.Severity
		}
		hash := sha256.Sum256([]byte(fmt.Sprintf("%d:%s", e.offset, e.raw)))
		if _, err = stmt.ExecContext(ctx, e.ts.UnixNano(), hash[:16], e.Type, e.Src, e.Dst, e.Sport, e.Dport, e.App, e.Proto, e.NDPI.App, e.TLS.SNI, e.domain, e.Host, e.country, sid, sev, e.mark, e.raw); err != nil {
			return err
		}
	}
	return tx.Commit()
}
