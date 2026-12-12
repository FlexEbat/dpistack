// Package geoiptest writes small MaxMind DB files for tests: an IPv6 tree
// (IPv4 prefixes sit under ::/96 as in the real files), 24-bit records, and the
// value types the GeoLite2 layout uses. It is test support and is imported only
// by tests.
package geoiptest

import (
	"net/netip"
	"os"
	"path/filepath"
	"testing"
)

// Entry is one prefix and its record. The prefixes of one file must not overlap.
type Entry struct {
	Prefix string
	Value  map[string]any
}

type node struct {
	child [2]*node
	leaf  bool
	off   int
}

func enc(v any) []byte {
	switch x := v.(type) {
	case string:
		return encSized(0x40, len(x), []byte(x))
	case uint32:
		return encUint(0xC0, uint64(x))
	case uint16:
		return encUint(0xA0, uint64(x))
	case map[string]any:
		out := encSized(0xE0, len(x), nil)
		// keys in a fixed order keep the file the same from run to run
		keys := make([]string, 0, len(x))
		for k := range x {
			keys = append(keys, k)
		}
		for i := 0; i < len(keys); i++ {
			for j := i + 1; j < len(keys); j++ {
				if keys[j] < keys[i] {
					keys[i], keys[j] = keys[j], keys[i]
				}
			}
		}
		for _, k := range keys {
			out = append(out, enc(k)...)
			out = append(out, enc(x[k])...)
		}
		return out
	case []any:
		out := encSized(0x00, len(x), nil)
		out = append(out[:1], append([]byte{4}, out[1:]...)...) // extended type 11 = 7 + 4
		for _, e := range x {
			out = append(out, enc(e)...)
		}
		return out
	}
	panic("unsupported value")
}

// encSized writes a control byte with a size: inline up to 28, then one or two
// extra bytes.
func encSized(ctrl byte, size int, payload []byte) []byte {
	switch {
	case size < 29:
		return append([]byte{ctrl | byte(size)}, append([]byte(nil), payload...)...)
	case size < 285:
		return append([]byte{ctrl | 29, byte(size - 29)}, payload...)
	default:
		n := size - 285
		return append([]byte{ctrl | 30, byte(n >> 8), byte(n)}, payload...)
	}
}

func encUint(ctrl byte, n uint64) []byte {
	var b []byte
	for n > 0 {
		b = append([]byte{byte(n)}, b...)
		n >>= 8
	}
	return append([]byte{ctrl | byte(len(b))}, b...)
}

func uint64Value(n uint64) []byte {
	var b []byte
	for n > 0 {
		b = append([]byte{byte(n)}, b...)
		n >>= 8
	}
	return append([]byte{byte(len(b)), 2}, b...) // extended type 9 = 7 + 2
}

// Write makes the file at path, with the parent directories.
func Write(t testing.TB, path, dbType string, entries []Entry) {
	t.Helper()
	var data []byte
	root := &node{}
	for _, e := range entries {
		p := netip.MustParsePrefix(e.Prefix)
		addr, bits := p.Addr(), p.Bits()
		var raw [16]byte
		if addr.Is4() {
			a4 := addr.As4()
			copy(raw[12:], a4[:])
			bits += 96
		} else {
			raw = addr.As16()
		}
		off := len(data)
		data = append(data, enc(e.Value)...)
		n := root
		for d := 0; d < bits; d++ {
			bit := (raw[d/8] >> (7 - d%8)) & 1
			if d == bits-1 {
				n.child[bit] = &node{leaf: true, off: off}
				break
			}
			if n.child[bit] == nil {
				n.child[bit] = &node{}
			}
			n = n.child[bit]
		}
	}
	// number the inner nodes breadth first
	var order []*node
	index := map[*node]int{}
	queue := []*node{root}
	for len(queue) > 0 {
		n := queue[0]
		queue = queue[1:]
		index[n] = len(order)
		order = append(order, n)
		for _, c := range n.child {
			if c != nil && !c.leaf {
				queue = append(queue, c)
			}
		}
	}
	count := len(order)
	rec := func(c *node) uint32 {
		switch {
		case c == nil:
			return uint32(count)
		case c.leaf:
			return uint32(count + 16 + c.off)
		}
		return uint32(index[c])
	}
	var out []byte
	for _, n := range order {
		l, r := rec(n.child[0]), rec(n.child[1])
		out = append(out, byte(l>>16), byte(l>>8), byte(l), byte(r>>16), byte(r>>8), byte(r))
	}
	out = append(out, make([]byte, 16)...)
	out = append(out, data...)
	out = append(out, []byte("\xab\xcd\xefMaxMind.com")...)
	meta := map[string]any{
		"binary_format_major_version": uint16(2),
		"binary_format_minor_version": uint16(0),
		"database_type":               dbType,
		"ip_version":                  uint16(6),
		"languages":                   []any{"en"},
		"node_count":                  uint32(count),
		"record_size":                 uint16(24),
		"description":                 map[string]any{"en": "test"},
	}
	m := enc(meta)
	// build_epoch is a uint64: add it by hand as one more pair of the map
	m[0]++ // one more pair
	m = append(m, enc("build_epoch")...)
	m = append(m, uint64Value(1767225600)...)
	out = append(out, m...)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, out, 0o644); err != nil {
		t.Fatal(err)
	}
}
