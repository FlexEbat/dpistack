package ctl

import (
	"context"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// Allow time for bounded live probes and offline replays.
const TestTimeout = 5 * time.Minute

// IfaceTimeout bounds `iface add|remove`, which runs reconfigure.
const IfaceTimeout = 3 * time.Minute

var customID = regexp.MustCompile(`^custom-[0-9a-f]{16}$`)

func IsTest(name string) bool {
	switch name {
	case "bittorrent", "https", "capture", "all", "packets", "fresh", "local", "known", "dns", "http", "icmp", "ndpi", "geoip", "ips", "disk", "clock", "cert", "backup", "delivery-log", "delivery-tg", "delivery-mail", "delivery-webhook", "delivery-syslog", "once":
		return true
	}
	return customID.MatchString(name)
}

// TestRun passes a one-time check on stdin only. A failed check still
// returns the result array, with exit code 1.
func (r *Runner) TestRun(ctx context.Context, which string, body []byte) ([]byte, error) {
	if !IsTest(which) {
		return nil, fmt.Errorf("ctl: invalid test")
	}
	return r.runWith(ctx, maxOutput, TestTimeout, body, "test", which, "--json")
}

func (r *Runner) TestData(ctx context.Context, action, id string, body []byte) ([]byte, error) {
	switch action {
	case "list", "history", "add":
		return r.runWith(ctx, 16*maxOutput, callTimeout, body, "test", action, "--json")
	case "remove":
		if customID.MatchString(id) {
			return r.runWith(ctx, maxOutput, callTimeout, nil, "test", "remove", id)
		}
	}
	return nil, fmt.Errorf("ctl: invalid test action")
}

// IfaceList runs `iface list`: the interfaces in IFACES, one per line.
func (r *Runner) IfaceList(ctx context.Context) ([]string, error) {
	out, err := r.runWith(ctx, maxOutput, rulesTimeout, nil, "iface", "list")
	if err != nil {
		return nil, err
	}
	names := []string{}
	for _, line := range strings.Split(string(out), "\n") {
		if line = strings.TrimSpace(line); line != "" {
			names = append(names, line)
		}
	}
	return names, nil
}

// IfaceChange runs `iface add|remove <name>`.
func (r *Runner) IfaceChange(ctx context.Context, verb, name string) (string, error) {
	if verb != "add" && verb != "remove" {
		return "", fmt.Errorf("ctl: iface verb %q is not allowed", verb)
	}
	out, err := r.runWith(ctx, maxOutput, IfaceTimeout, nil, "iface", verb, name)
	return strings.TrimSpace(string(out)), err
}

// ModeTimeout bounds `mode ids|ips`: it runs reconfigure, which restarts
// Suricata, and then the iptables rules.
const ModeTimeout = 3 * time.Minute

// Bounds of --confirm-timeout, the same as dpistack enforces.
const (
	ModeConfirmMin = 10
	ModeConfirmMax = 3600
)

// ModeState is `mode status --json`: the current mode, the IPS method and,
// while a switch to ips waits for its confirmation, the seconds left before
// ctl takes it back.
type ModeState struct {
	Mode         string `json:"mode"`
	Method       string `json:"method"`
	Pending      bool   `json:"pending"`
	RemainingSec int    `json:"remaining_sec"`
}

// ModeStatus runs `mode status --json`.
func (r *Runner) ModeStatus(ctx context.Context) (ModeState, error) {
	out, err := r.runWith(ctx, maxOutput, callTimeout, nil, "mode", "status", "--json")
	if err != nil {
		return ModeState{}, err
	}
	var st ModeState
	if err := json.Unmarshal(out, &st); err != nil || (st.Mode != "ids" && st.Mode != "ips") {
		return ModeState{}, fmt.Errorf("%w: mode status: %q", ErrUnavailable, strings.TrimSpace(string(out)))
	}
	return st, nil
}

// ModeSet runs `mode ids|ips [--confirm-timeout N]`; confirmTimeout 0 leaves
// the default of ctl.
func (r *Runner) ModeSet(ctx context.Context, mode string, confirmTimeout int) (string, error) {
	if mode != "ids" && mode != "ips" {
		return "", fmt.Errorf("ctl: mode %q is not allowed", mode)
	}
	args := []string{"mode", mode}
	if mode == "ips" && confirmTimeout != 0 {
		if confirmTimeout < ModeConfirmMin || confirmTimeout > ModeConfirmMax {
			return "", fmt.Errorf("ctl: confirm timeout %d is out of range", confirmTimeout)
		}
		args = append(args, "--confirm-timeout", strconv.Itoa(confirmTimeout))
	}
	out, err := r.runWith(ctx, maxOutput, ModeTimeout, nil, args...)
	return strings.TrimSpace(string(out)), err
}

// ModeConfirm runs `mode-confirm`.
func (r *Runner) ModeConfirm(ctx context.Context) (string, error) {
	out, err := r.runWith(ctx, maxOutput, callTimeout, nil, "mode-confirm")
	return strings.TrimSpace(string(out)), err
}
