package main

import "testing"

func TestRequire2FAFlagValues(t *testing.T) {
	for in, want := range map[string]string{
		"yes": "yes", "true": "yes", "privileged": "privileged", "no": "no", "false": "no",
	} {
		p := policyFlag{value: "no"}
		if err := p.Set(in); err != nil || p.value != want {
			t.Errorf("Set(%q) = %v, value %q, want %q", in, err, p.value, want)
		}
	}
	p := policyFlag{value: "no"}
	if err := p.Set("maybe"); err == nil || p.value != "no" {
		t.Errorf("a bad value must be refused and change nothing: %v %q", err, p.value)
	}
	if !p.IsBoolFlag() {
		t.Error("the bare flag must still mean yes")
	}
}
