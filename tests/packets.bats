#!/usr/bin/env bats

setup() {
	ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$ROOT/tests/helpers/verbs"
	export DPISTACK_ROOT="$BATS_TEST_TMPDIR"
	export DPISTACK_CALLER=panel
	mkdir -p "$DPISTACK_ROOT/etc/dpistack" "$DPISTACK_ROOT/var/lib/dpistack"
}

@test "packet ring defaults to off and validates the export" {
	"$CTL" pcap status --json | jq -e '.mode=="off" and .files==0 and .capacity==1073741824'
	run "$CTL" pcap export <<<'{}'
	[ "$status" -eq 4 ]
	echo 'PCAP_MODE=alerts' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" pcap export <<<'{"filter":"tcp"}'
	[ "$status" -eq 5 ]
}

@test "packet ring clips inclusive timestamps and skips links" {
	ring="$DPISTACK_ROOT/var/log/suricata/pcap"
	mkdir -p "$ring" "$DPISTACK_ROOT/bin"
	printf 'PCAP_MODE=all\nPCAP_RING_FILES=2\nPCAP_RING_SIZE=4MiB\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	python3 - "$ring" <<'PY'
import sys,struct,pathlib
p=pathlib.Path(sys.argv[1])
head=struct.pack('<IHHIIII',0xa1b2c3d4,2,4,0,0,65535,1)
for i in [1,3]:
    (p/f'flow.pcap.{i}.0').write_bytes(head+b''.join(struct.pack('<IIII',s,0,1,1)+bytes([s]) for s in [i,i+1]))
PY
	ln -s flow.pcap.1.0 "$ring/flow.pcap.2.0"
	"$CTL" pcap status --json | jq -e '.files==2 and .oldest==1 and .capacity==8388608'
	printf '#!/bin/sh\ncat\n' >"$DPISTACK_ROOT/bin/tcpdump"
	chmod +x "$DPISTACK_ROOT/bin/tcpdump"
	export PATH="$DPISTACK_ROOT/bin:$PATH"
	"$CTL" pcap export <<<'{"src":"::1","dst":"::2","proto":"UDP","sport":53,"dport":9999,"start":2000000000,"end":3000000000}' >"$ring/out"
	[ "$(wc -c <"$ring/out")" -eq 58 ]
}

@test "a short trailing packet is tolerated only on the active ring file" {
	ring="$DPISTACK_ROOT/var/log/suricata/pcap"
	mkdir -p "$ring" "$DPISTACK_ROOT/bin"
	echo PCAP_MODE=all >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	python3 - "$ring/flow.pcap.1.0" <<'PY'
import sys,struct,pathlib
pathlib.Path(sys.argv[1]).write_bytes(struct.pack('<IHHIIIIIIII',0xa1b2c3d4,2,4,0,0,65535,1,2,0,1,1)+b'x')
PY
	cat >"$DPISTACK_ROOT/bin/tcpdump" <<'FAKE'
#!/bin/sh
cat
echo 'tcpdump: pcap_loop: truncated dump file; tried to read 60 captured bytes, only got 10' >&2
exit 1
FAKE
	chmod +x "$DPISTACK_ROOT/bin/tcpdump"
	export PATH="$DPISTACK_ROOT/bin:$PATH"
	request='{"src":"::1","dst":"::2","proto":"UDP","sport":53,"dport":9999,"start":2000000000,"end":3000000000}'
	"$CTL" pcap export <<<"$request" >"$ring/out"
	[ "$(wc -c <"$ring/out")" -eq 41 ]
	cp "$ring/flow.pcap.1.0" "$ring/flow.pcap.2.0"
	run "$CTL" pcap export <<<"$request"
	[ "$status" -ne 0 ]
}
