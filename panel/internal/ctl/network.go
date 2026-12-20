package ctl

import (
	"context"
	"encoding/json"
)

func (r *Runner) network(ctx context.Context, v any, cmd, action string) ([]byte, error) {
	input, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	return r.runWith(ctx, maxOutput, writeTimeout, input, cmd, action)
}
func (r *Runner) Tag(ctx context.Context, ip string, tags []string) error {
	_, err := r.network(ctx, map[string]any{"address": ip, "tags": tags}, "assets", "tag")
	return err
}
func (r *Runner) Transition(ctx context.Context, name, kind string, failed bool) error {
	_, err := r.network(ctx, map[string]any{"name": name, "kind": kind, "failing": failed}, "alerts", "monitor")
	return err
}

type Credentials struct{ Community, User, Auth, Privacy, Bound string }

func (r *Runner) Credentials(ctx context.Context, action, name string, c Credentials) (Credentials, error) {
	data, err := r.network(ctx, map[string]any{"name": name, "credentials": c}, "snmp", action)
	if err == nil && action == "get" {
		err = json.Unmarshal(data, &c)
	}
	return c, err
}
