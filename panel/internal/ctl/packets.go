package ctl

import (
	"context"
	"encoding/json"
	"errors"
	"time"
)

// PacketFilter comes from EVE, never from a browser filter expression.
type PacketFilter struct {
	Src   string `json:"src"`
	Dst   string `json:"dst"`
	Sport int    `json:"sport"`
	Dport int    `json:"dport"`
	Proto string `json:"proto"`
	Start int64  `json:"start"`
	End   int64  `json:"end"`
}
type PacketRing struct {
	Mode     string `json:"mode"`
	Capacity int64  `json:"capacity"`
	Files    int    `json:"files"`
	Used     int64  `json:"used"`
	Oldest   *int64 `json:"oldest"`
}

func (r *Runner) PacketRing(ctx context.Context) (PacketRing, error) {
	var ring PacketRing
	raw, err := r.run(ctx, maxOutput, "pcap", "status", "--json")
	if err != nil || json.Unmarshal(raw, &ring) != nil || (ring.Mode != "off" && ring.Mode != "alerts" && ring.Mode != "all") {
		return ring, ErrUnavailable
	}
	return ring, nil
}

var ErrNoPackets = errors.New("no packets")
var ErrPacketLimit = errors.New("packet limit")

func (r *Runner) ExportPackets(ctx context.Context, f PacketFilter) ([]byte, error) {
	input, err := json.Marshal(f)
	if err != nil {
		return nil, err
	}
	data, err := r.runWith(ctx, 64<<20, 22*time.Second, input, "pcap", "export")
	var exit *ExitError
	if errors.As(err, &exit) {
		switch exit.Code {
		case 4:
			return nil, ErrNoPackets
		case 6:
			return nil, ErrPacketLimit
		}
	}
	if err != nil || len(data) < 40 {
		return nil, ErrUnavailable
	}
	switch string(data[:4]) {
	case "\xd4\xc3\xb2\xa1", "\xa1\xb2\xc3\xd4", "\x4d\x3c\xb2\xa1", "\xa1\xb2\x3c\x4d":
		return data, nil
	}
	return nil, ErrUnavailable
}
