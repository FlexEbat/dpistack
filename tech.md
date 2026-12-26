# dpistack (nDPI + Suricata + EveBox + ntopng)

**Document version: v213** (2026-12-26)
**Program version: v0.140.1**

This is the source of truth of the project: the names of config keys, paths, commands, metrics, fields and endpoints come from here. Each change of a contract raises the version above. The file is English only (the README and the guides in `docs/` also come in Russian). It holds the whole history of the project: the changelog below, the results of the tasks (17) and the logs of the reviews (18). The Russian original of v31 is in the git history (`02929a8`); v32 removed the history, v33 restored it in English and brought the contracts of sections 4-12 up to date with v0.24.0.

Program changelog. Keep the five most recent entries. Older versions are in the Git history.
- v0.140.1: Restore token management through the administrator command (18.128).
- v0.140.0: AI access, scoped tokens and proposal review (18.127).
- v0.139.4: Keep localized panel text, controls and menus in bounds (18.126).
- v0.139.3: Restore panel capture diagnostics and allow for cold history reads (18.125).
- v0.139.2: Restore scheduled rules and GeoIP updates (18.124).

Changelog of this document. Only the last five entries are kept; older ones are deleted (they stay in the git history):
- v213: v0.140.1. Administrator token dispatch (18.128, D511).
- v212: v0.140.0. AI endpoints and approval policy (18.127, D510).
- v211: v0.139.4. Responsive panel layout and menu positioning (18.126, D509).
- v210: v0.139.3. Capture address lookup and history deadlines (18.125, D508).
- v209: v0.139.2. Scheduled refresh through the installed command (18.124, D507).

---

## Domain (in brief)

- **DPI (deep packet inspection):** finding the application protocol of a flow from the content of packets, not from the port number. The **nDPI** library (ntop) does this and gives flows "risks" (a self-signed certificate, a protocol on a non-standard port and so on).
- **Suricata:** a signature engine. In **IDS** mode it looks at a copy of the traffic and only reports, in **IPS** mode it stands in the path and can drop packets. The nDPI plugin adds the rule keywords `ndpi-protocol` and `ndpi-risk`. The plugin exists only in a Suricata build with `--enable-ndpi`.
- **EVE JSON:** the line-by-line JSON log of Suricata (`alert`, `flow`, `dns`, `tls`, `http`, `stats` and others). The single source of data for EveBox, the panel, the watchdog and the tests.
- **EveBox:** a web viewer of Suricata alerts (the "Inbox"), stores events in the built-in SQLite or in Elasticsearch.
- **ntopng:** a real-time web traffic monitor (hosts, flows, protocols), uses Redis and its own copy of nDPI.
- **Rules:** sets of signatures. The default source is Emerging Threats Open through `suricata-update`. The groups `emerging-p2p` and `emerging-policy` catch BitTorrent and policy violations.
- **Metrics:** numeric series over time. The Prometheus format (`/metrics`) is read by Prometheus, VictoriaMetrics and `vmagent`.
- **The point where traffic is taken:** passive capture (`af-packet`) sees only the packets that pass through the interface of the host itself. To see the whole network you need a mirror port, a gateway or an in-line position. A host outside the path of the network, with NFQUEUE in the `INPUT`/`OUTPUT` chains, protects only itself.

## Specification (in brief)

1. **The installer** `install.sh` in Bash: interactive (a CLI menu) and non-interactive modes, idempotent, with `--dry-run`, `reconfigure`, `upgrade`, `uninstall`. After the install it is available as the persistent command `dpistack` with the same menu for configuring, status, logs, tests, upgrading and removing.
2. **It installs** nDPI, Suricata, Redis, ntopng, EveBox, the systemd units, the EVE config, logrotate. The user chooses the Suricata source (distribution packages, OISF, sources), the pinning of versions and the way each component is deployed (`native` or `docker`).
3. **OS:** Ubuntu LTS from 22.04, Debian from 12, Rocky Linux and AlmaLinux from 8 (the owner's decision, v12). RHEL and CentOS Stream are not a goal yet: they start with a warning, support is added by a separate decision. Fedora starts with a warning.
4. **Capture:** IDS mode by default, IPS optional. Interfaces: a list, `enp2s0` by default, adding and removing without a reinstall. There is an offline pcap replay.
5. **Rules:** ET Open plus additional and your own sources, an automatic update once a week (configurable), the p2p and policy groups are on.
6. **Access to the web interfaces:** `localhost`, `lan` or through `nginx`. An external SSO is not needed.
7. **Checks:** BitTorrent (a pcap replay) and ordinary HTTPS (a live request) with an automatic verdict.
8. **Watchdog:** checks processes, ports, the freshness of `eve.json`, the drop rate, disk space, the age of the rules. Alerts: the panel, a log, Telegram, mail, the channels combine.
9. **Metrics:** the panel serves `/metrics` in the Prometheus format. Optionally the installer installs VictoriaMetrics or Prometheus and sets up the collection.
10. **A personal panel:** light on resources, a modern look. Features: the status of components, start/stop/restart, a config editor with validation (`suricata -T`), rule management, running tests, viewing logs and EVE events, metrics charts.
11. **This is a finished and full project, not an MVP.** Every declared feature is brought to a working state on every supported platform and checked on a stand; there are no "we will do it after the MVP" items in the plan. The required platforms: Ubuntu LTS from 22.04, Debian from 12, Rocky Linux and AlmaLinux from 8 (section 11, the platform matrix). Only stable versions: development builds (`master`, `nightly`, `latest`, `dev`) are not used anywhere by default. Release 1.0 is possible when all stages 0-5 are closed and every platform has passed acceptance. The order of the stages sets the order of work, not its volume; task 26 (the RHEL family) is done out of turn because the platform is required.
12. **The project says it is under development.** One sentence says so in the README (both languages), in the CLI (the usage text and the install menu) and in the dashboard (the login page and the menu): "Under development: dpistack is still being developed. Settings, commands and screens can change between releases." (the Russian README has its own wording). A test compares the sentence in every place, so the wording cannot drift. Rule 11 stays: the features that are declared work; the notice is about change between releases, not about missing parts.
13. **Out of scope:** an own SSO, Grafana dashboards of our own (Grafana itself is an optional component since v0.24.0), ntopng Enterprise, podman, LXD, and capturing a network by changing what other hosts send (ARP or NDP spoofing, D306). The owner took four items out of this list on 2026-12-05: a multi-user panel (it exists since task 34, task 86 closes the gaps), i18n (task 84, Russian in the panel), GeoIP (task 87) and capturing a whole network without a suitable topology (task 88, capture modes).

---

## 0. How to read this file

This is the source of truth of the project. Read it before every task and follow it to the letter.

- The names of config keys, paths, commands, metrics, fields and endpoints come from here. Do not invent your own variants.
- The contract you need is not here: STOP and give a `CONTRACT GAP` block (section 15). Do not write code with an invented key or field.
- Only the owner of the project changes this file. Every change of a contract raises the version at the top of the file.
- Work one task at a time. The index of tasks is 18.0 and every task has its entry in section 18; go from the top down.

---

## 1. Project

A set of an installer, two service scripts and a panel for a home or small DPI/IDS lab. One host, one administrator.

The goal: a working bundle that one command sets up, that is managed from a browser and that reports its own failures. It is not a SIEM, not a platform for several hosts and not a replacement for an industrial NDR.

The topology limit: the host sees only the traffic of its own interface. The installer prints this warning when interfaces are chosen and does not promise visibility of the whole network.

**The threat model (in short):**

- The config editor of the panel gives root-level access to the host: edits of `suricata.yaml` and starting components allow running foreign code. The allow-list in `dpistack` protects against arbitrary commands, but not against harmful config edits. A hacked panel is a hacked host.
- That is why `ACCESS_MODE=localhost` is the default, signing in with a password is required and cannot be turned off. The installer turns `lan` and `nginx` (and any address other than loopback in `BIND_ADDR`) on only after an explicit confirmation of the warning.
- The panel itself serves HTTP without TLS. The password and the `/metrics` token are visible on the network in `lan`, so the installer recommends `nginx` with TLS or an SSH tunnel.
- `eve.json` holds traffic metadata (SNI, DNS names, addresses). Permissions: `0640`, the access group is only Suricata and the `dpistack` user.
- The persistent command `dpistack` runs as root only (a direct run by the administrator, or `sudo`). The panel reaches only the control verbs (section 4.5) through `sudo -n dpistack <verb>`; for that caller `dpistack` allows nothing but those verbs (not `install`, `upgrade`, `uninstall`) and checks every argument against lists. The second command name `dpistack-ctl` of the versions up to v0.23.0 no longer exists (v0.24.0): there is one program.

---

## 2. Stack and platforms

- The installer and `dpistack-watch`: Bash 4.4+, no Python and no Perl. External utilities: `curl`, `jq`, `ss`, `ip`, `systemctl`, `sed`, `awk`, `tar`, `flock`. The installer brings the missing packages in the `preflight` step.
- The panel: Go 1.26+, only `net/http` from the standard library. The only external dependency: `golang.org/x/crypto` (argon2id) v0.58.0 (the latest on 2026-10-12; it pulls in `golang.org/x/sys` v0.49.0). The minimum Go is set by the `go` directive in `panel/go.mod`: `actions/setup-go` in CI follows it, and `PANEL_SOURCE=prebuilt` does not need Go on the host. A host whose Go is missing or older than that is not a blocker when Docker runs: the panel is built in the image `golang:<major.minor of go.mod>` (v0.25.2, 18.27). The `/metrics` format is written by hand, without `client_golang`. The front end: plain ES modules and CSS, no bundler, no frameworks, no icon fonts.
- Tests: `bats` for Bash, `go test` for the panel, `node --test` for the pure logic of the interface.
- Checks: `shellcheck`, `shfmt`, `gofmt`, `go vet`.
- Package managers: `apt` (Ubuntu, Debian), `dnf` (Rocky Linux, AlmaLinux; RHEL, CentOS Stream and Fedora with a warning); `zypper`, `pacman` and `generic` with the components in Docker (v0.22.0). Supported: Ubuntu LTS from 22.04 (22.04, 24.04, 26.04, then by LTS), Debian from 12, Rocky Linux and AlmaLinux from 8. Releases older than these are refused by `preflight` with code 3 (Ubuntu 20.04 and older, Debian 11 and older, EL 7 and older), at your own risk it can be bypassed with `DPISTACK_ALLOW_UNSUPPORTED=1`. Intermediate Ubuntu releases, RHEL and CentOS Stream from 8, Fedora and derivatives (Mint) start with a warning.
- Architectures: `amd64`, `arm64`.
- Containers: Docker with the `compose` plugin only.

No ORM, no database in the panel, no Node/npm at runtime, no CSS frameworks.

---

## 3. Repository structure

```
install.sh                    the entry point: argument parsing, loading lib/, running the steps
dpistack.conf.example         an example config with every key
README.md  README.ru.md  LICENSE  SECURITY.md  AGENTS.md  CONTRIBUTING.md
.github/
  workflows/ci.yml            the gate on every push and pull request (12.1)
  workflows/security.yml      gitleaks, security.sh, trivy (12.1)
  workflows/release.yml       build and publication by the tag vX.Y.Z (12.1)
  workflows/suricata-watch.yml  the weekly check of Suricata releases (12.4)
  dependabot.yml
docs/                         the guides, English and Russian (*.ru.md); configuration*.md is generated
lib/
  paths.sh                    every path of the system from the prefix DPISTACK_ROOT
  common.sh                   log, run (honors dry-run), die, lock, atomic_write, backup
  schema.sh                   the key table: name|type|default|options|level|group|affected steps|weight|secret
  config.sh                   loading, checking by the schema, questions, saving, the diff of old and new
  menu.sh                     the text menu of install and reconfigure (section 5.0)
  os.sh                       OS detection, the wrappers pkg_install/pkg_repo_add/pkg_pin
  state.sh                    the state of the steps and the hashes of rendered files
  render.sh                   substitution of @@KEY@@ and blocks in templates/
  ctl.sh                      the control verbs of dpistack (section 4.5)
  key_hints.sh                GENERATED one-line hint of every key for the menu (scripts/gen-key-hints.sh)
  step_preflight.sh
  step_selfinstall.sh         a copy of install.sh, lib/, templates/ into the system and the binary /usr/local/sbin/dpistack
  step_ndpi.sh
  step_suricata.sh
  step_rules.sh
  step_redis.sh
  step_ntopng.sh
  step_evebox.sh
  step_metrics.sh             VictoriaMetrics or Prometheus and setting up the collection
  step_nodeexp.sh             node_exporter (optional)
  step_grafana.sh             Grafana (optional)
  step_access.sh              bind modes, the listen address, nginx, firewall, SELinux
  step_panel.sh
  step_watch.sh
  step_verify.sh              the final tests after the install
  runtime_docker.sh           compose
templates/
  suricata.yaml.tpl
  suricata-test.yaml.tpl      a minimal config for the offline tests
  evebox.yaml.tpl
  ntopng.conf.tpl
  nginx.conf.tpl
  compose.yaml.tpl
  scrape.yaml.tpl             the metrics collection config for VictoriaMetrics and Prometheus
  grafana.ini.tpl  grafana-datasource.yaml.tpl
  logrotate.tpl
  sudoers.tpl
  *.service.tpl  *.timer.tpl
bin/
  dpistack-watch              the watchdog (section 8)
panel/
  go.mod
  cmd/panel/main.go
  internal/{api,auth,ctl,eve,export,metrics,health}/
  web/                        index.html, app.css, app.js, modules/*.js, vendor/codemirror.js, embed.go (go:embed: the static files are inside the binary)
tests/
  data/bittorrent.pcap        a handshake, documentation IPs
  data/README.md              how the pcap was recorded
  mocks/                      stubs of external commands for bats
  helpers/verbs               a test helper: runs the verbs of dpistack (DPISTACK_VERBS_ONLY=1)
  *.bats
scripts/
  gate.sh
  security.sh
  bundle.sh                   gluing into the single file dpistack-install.sh
  gen-config-doc.sh           the settings reference (English and Russian) from the schema
  gen-key-hints.sh            lib/key_hints.sh from the hints of the Settings screen (--check is a gate stage)
  config-hints.ru             the Russian hints for that reference
```

Placement rules:

- The paths of system files are built only in `lib/paths.sh` from the prefix `DPISTACK_ROOT` (empty by default). The tests substitute a temporary directory. There are no direct `/etc/...` in the steps.
- A step does not call system commands directly, only through `run` from `common.sh` (dry-run and the log).
- Logic that depends on the OS lives in `os.sh`. The steps call `pkg_install`, not `apt-get` or `dnf`.
- Logic that depends on the way of deployment lives in `runtime_docker.sh` and the steps. The steps do not call `docker` outside it.
- The panel runs no commands except `sudo -n dpistack <verb>`. The panel itself reads only `eve.json`, `health.json`, `events.jsonl`, `tests-last.json`, `metrics.json` (it also writes that one), does a `stat` on `suricata.rules` and a `statfs` on the data directories.

---

## 4. Contracts (frozen)

### 4.1 Components

| id | what it is | runtime | unit / container |
| --- | --- | --- | --- |
| `suricata` | the IDS/IPS engine | native, docker | `suricata.service` |
| `evebox` | the alert viewer | native, docker | `evebox.service` |
| `ntopng` | the traffic monitor | native, docker | `ntopng.service` |
| `redis` | the store of ntopng, always where `ntopng` is | as `ntopng` | `redis.service` (rpm) or `redis-server.service` (deb), resolved by `os.sh` |
| `victoriametrics` | the metrics backend, only with `METRICS_BACKEND=victoriametrics` | native, docker | `dpistack-vm.service` |
| `prometheus` | the metrics backend, only with `METRICS_BACKEND=prometheus` | native, docker | `prometheus.service` |
| `node_exporter` | host metrics, only with `NODE_EXPORTER_ENABLE=yes` | native, docker | `dpistack-node-exporter.service` |
| `grafana` | dashboards, only with `GRAFANA_ENABLE=yes` | native, docker | `dpistack-grafana.service` |
| `panel` | the control panel | native, docker | `dpistack-panel.service` |
| `watch` | the watchdog | native only | `dpistack-watch.timer` |
| `rules` | the rules update | native only | `dpistack-rules.timer` |

`ndpi` is not a component: it is a library, and the plugin `ndpi.so` is a part of `suricata`. Its state is shown by `dpistack status` in a separate field `ndpi_plugin`.

### 4.2 Paths

| what | path |
| --- | --- |
| the install config | `/etc/dpistack/dpistack.conf` (0644 root) |
| the menu draft | `/etc/dpistack/dpistack.conf.draft` (0600 root) |
| secrets | `/etc/dpistack/secrets.conf` (0600 root) |
| the panel password hash | `/etc/dpistack/panel.auth` (0640 root:dpistack) |
| API tokens | `/etc/dpistack/api-tokens.json` (0640 root:dpistack, beside `users.json`; only the SHA-256 of each token, never the token; written only by `dpistack tokens`) |
| state | `/var/lib/dpistack/` (`state`, `health.json`, `events.jsonl`, `tests-last.json`, `metrics.json`, `alerts-state.json`, `profiles.json`, `backups/`, `archives/`, `staging/`, `scrape.yaml`) |
| the lock | `/var/lock/dpistack.lock` |
| the install log | `/var/log/dpistack/install.log` |
| helpers | `/usr/local/sbin/dpistack` (the persistent command, section 5.2), `/usr/local/sbin/dpistack-watch`, libraries and templates in `/usr/local/lib/dpistack/` (among them the installer copy in `/usr/local/lib/dpistack/installer/`) |
| the panel | `/usr/local/bin/dpistack-panel` |
| node_exporter | `/usr/local/bin/node_exporter` |
| Grafana | `/opt/dpistack/grafana/` (the program), `/etc/dpistack/grafana.ini`, `/etc/dpistack/grafana-provisioning/`, data in `/var/lib/dpistack-grafana/` |
| Suricata | `/etc/suricata/suricata.yaml`, `/etc/suricata/{enable,disable,modify,drop}.conf`, `/etc/suricata/rules/local.rules`, `/var/lib/suricata/rules/suricata.rules`, `/var/log/suricata/eve.json` |
| Behaviour | private /var/lib/dpistack/behaviour.json and behaviour.cursor in the flow store |
| Packet ring | /var/log/suricata/pcap, mode 0700, owned like the Suricata log directory |
| the Suricata socket | native: `/run/suricata-command.socket` (the stock `suricata.yaml` creates it too, and `suricatasc` goes to it by default); docker: `/var/run/suricata/suricata-command.socket` inside the container, `run/suricata/` on the host |
| EveBox | `/etc/evebox/evebox.yaml`, port 5636 |
| ntopng | `/etc/ntopng/ntopng.conf`, port 3000 |
| compose | `/opt/dpistack/compose/compose.yaml` |

Besides the marks of the steps, the `state` file keeps a snapshot of the applied config (`applied.<KEY>=<value>`, written by the installer after every successful apply) and the counters of the watchdog (`watch.miss.<id>`, `watch.restarts.<id>`).

The system user `dpistack` (no login) runs the panel and is in a group that can read `eve.json`. The system user `dpistack-monitor` runs node_exporter and Grafana, `dpistack-metrics` the metrics backend.

### 4.3 Keys of `dpistack.conf`

The format is `KEY=value`, one per line, no quotes and no substitutions. The check is strict: an unknown key or a value outside the options stops the installer. A retired key (`PANEL_MODE`) is dropped when the file is loaded. A value whose implementation is not done yet is refused with the message `not supported yet`. Secrets live only in `secrets.conf`. The table mirrors `lib/schema.sh`.

| key | default | options / format |
| --- | --- | --- |
| `SURICATA_ENABLE` | `yes` | `yes` `no`; `no` skips the steps `suricata`, `ndpi`, `rules` and `verify` (v0.25.0); turning a component off does not remove what is installed, use `uninstall` |
| `RULES_ENABLE` | `yes` | `yes` `no`; the rules and their update timer, needs `SURICATA_ENABLE=yes` |
| `EVEBOX_ENABLE` | `yes` | `yes` `no`; the `evebox` step |
| `NTOPNG_ENABLE` | `yes` | `yes` `no`; the steps `redis` and `ntopng` |
| `PANEL_ENABLE` | `yes` | `yes` `no`; the `panel` step |
| `SURICATA_RUNTIME` | `native` | `native` `docker` |
| `EVEBOX_RUNTIME` | `native` | `native` `docker` |
| `NTOPNG_RUNTIME` | `native` | `native` `docker` |
| `SURICATA_SOURCE` | `source` | `distro` `oisf` `source`; `oisf` is the OISF PPA on Ubuntu and the COPR `@oisf/suricata-8.0` on the RHEL family; there is none on Debian |
| `SURICATA_VERSION` | empty | for `source`: empty = the last tested release of the stable 8.0 series (now `suricata-8.0.8`), not `master`; a value is a tag or a branch |
| `NDPI_ENABLE` | `yes` | `yes` `no`; `yes` needs the `ndpi.so` plugin |
| `NDPI_SOURCE` | `source` | `pkg` `source` |
| `NDPI_VERSION` | empty | empty = the nDPI release the Suricata plugin builds with (now `4.14`, checked by a build; master and 5.0 do not build the plugin) |
| `NTOPNG_VERSION` | empty | empty = the latest |
| `EVEBOX_VERSION` | empty | empty = the latest |
| `PIN_VERSIONS` | `no` | `yes` `no`; `yes` = `apt-mark hold` / `dnf versionlock` |
| `SURICATA_MODE` | `ids` | `ids` `ips` |
| `IFACES` | `enp2s0` | names, comma separated; if the value is still the default and there is no such interface, `install` takes the default-route interface (else the first non-`lo`) and says so; a value you typed is not replaced |
| `CAPTURE_TOPOLOGY` | `local` | `local` captures on existing interfaces. `gateway` forwards between a LAN and a distinct uplink (D449). `bridge` joins two dedicated ports as `dpistack-br0` (D450). `tunnel` receives mirrored traffic as `dpistack-tun0` (D451). |
| `CAPTURE_TUNNEL_TYPE` | `gretap` | `gre`, `gretap`, `erspan` or `vxlan` |
| `CAPTURE_TUNNEL_LOCAL` | empty | unicast IPv4 address on the sensor, required in tunnel mode |
| `CAPTURE_TUNNEL_REMOTE` | empty | distinct unicast IPv4 address of the sender, required in tunnel mode |
| `CAPTURE_TUNNEL_KEY` | empty | decimal identifier required in tunnel mode. GRE and GRETAP 0 to 4294967295, ERSPAN 1 to 1023, VXLAN VNI 0 to 16777215 |
| `BPF_FILTER` | empty | a BPF expression |
| `CAPTURE_THREADS` | `auto` | `auto` or 1 to 999: `threads` of every `af-packet` block (task 59; `auto` writes no line, Suricata's own default) |
| `CAPTURE_TPACKET` | `auto` | `auto` (no line), `v2` (`tpacket-v3: no`), `v3` (`tpacket-v3: yes`); IPS over af-packet is always `v2`, and `v3` there is refused |
| `CAPTURE_RING_SIZE` | `0` | 0 to 1048576 frames, `ring-size`; 0 writes no line |
| `CAPTURE_BLOCK_SIZE` | `0` | 0 or a multiple of 4096 from 32768 up to 67108864, `block-size` (only written when the ring is not `v2`) |
| `CAPTURE_CPUS` | empty | CPUs as `2-5,8`: `set-cpu-affinity: yes` and the worker threads on those CPUs; empty: no pinning |
| `NIC_OFFLOADS_OFF` | `no` | `yes` writes the drop-in `suricata.service.d/dpistack-nic.conf`: `ExecStartPre=-ethtool -K IFACE gro off lro off gso off tso off` for every interface of `IFACES` (installs `ethtool` when missing; refused with `SURICATA_RUNTIME=docker`); `no` removes it; `uninstall` removes it (D191) |
| `PCAP_MODE` | `off` | off, alerts or all (D500) |
| `PCAP_RING_SIZE` | `64MiB` | 4 MiB to 1 GiB per file |
| `PCAP_RING_FILES` | `16` | 2 to 256 files |
| `PCAP_MAX_MB` | `100` | 1 to 2048: the largest file `pcap analyze` accepts (task 60) |
| `FLOW_MEMCAP` `STREAM_MEMCAP` `STREAM_REASSEMBLY_MEMCAP` | `128mb` `64mb` `256mb` | a number with `kb`, `mb` or `gb`: `flow.memcap`, `stream.memcap`, `stream.reassembly.memcap` (the defaults are the values the template always had) |
| `NET_SEGMENTS` | empty | comma-separated name=CIDR entries for Network. Longest matching prefix wins. |
| `HOME_NET` | auto | a list of CIDRs; auto = the RFC 1918 private ranges |
| `IPS_METHOD` | `nfq` | `nfq` `afpacket` |
| `IPS_NFQ_CHAINS` | `INPUT,OUTPUT,FORWARD` | a subset of these chains |
| `EVE_FILE` | `yes` | `yes` `no`; `no` turns off the EVE view, the freshness check and the eve metrics |
| `EVE_TYPES` | `alert,flow,dns,tls,http,stats` | from `alert,anomaly,dns,http,tls,files,flow,netflow,ssh,smb,stats,drop` |
| `EVE_SYSLOG` | `no` | `yes` `no` |
| `EVE_REDIS` | empty | `no` or empty (off), `yes` (`127.0.0.1:6379`, key `suricata`), or `host[:port][/key]` (port 6379 and key `suricata` by default); events are pushed with LPUSH |
| `EVE_ROTATE` | `daily` | `daily` `weekly` `size` |
| `EVE_KEEP` | `14` | number of rotations |
| `AI_ENABLE` | `yes` | AI access over HTTPS, yes or no, restarts the panel |
| `FLOW_STORE_DAYS` | `30d` | event history duration in whole hours, days or weeks |
| `BEHAVIOUR_DEVICE_DAYS` | `7` | 0..90. Days of local device history to compare. Set to 0 to disable new device alerts. |
| `BEHAVIOUR_COUNTRY_DAYS` | `7` | 0..90. Days of destination country history per local host. Requires GeoIP. Set to 0 to disable. |
| `BEHAVIOUR_SCAN_HOSTS` | `100` | 0..100000. Distinct destinations contacted by one host in the scan window. Set to 0 to disable. |
| `BEHAVIOUR_SCAN_MIN` | `1` | 1..60. Minutes to count distinct scan destinations. |
| `BEHAVIOUR_DNS_LENGTH` | `60` | 1..253. Minimum DNS query name length in bytes for the tunnelling hint. |
| `BEHAVIOUR_DNS_COUNT` | `200` | 0..100000. Long DNS queries from one host in the DNS window. Set to 0 to disable. |
| `BEHAVIOUR_DNS_MIN` | `10` | 1..60. Minutes to count long DNS queries. |
| `BEHAVIOUR_UPLOAD_MB` | `1000` | 0..100000000. Megabytes sent by a local host to one external address. Set to 0 to disable. |
| `BEHAVIOUR_UPLOAD_MIN` | `60` | 1..60. Minutes to total outbound bytes for a large upload. |
| `BEHAVIOUR_BEACON_COUNT` | `10` | 0..10000. Regular connections to the same external service. At least three are needed. Set to 0 to disable. |
| `BEHAVIOUR_BEACON_JITTER_PCT` | `10` | 0..100. Maximum deviation of each connection interval from the mean in percent. |
| `BEHAVIOUR_BEACON_MIN` | `60` | 1..60. Minutes to look for regular connections. |
| `BEHAVIOUR_TLS_MIN` | `1.2` | off,1.1,1.2,1.3. Report older negotiated TLS versions. Select off to disable. |
| `FLOW_STORE_MAX` | `10GB` | event database budget in MB, GB, TB, MiB, GiB or TiB |
| `EVE_REDIS_MAXLEN` | 100000 | a number from 1000 to 100000000; the Redis stream is trimmed to about this many events (18.59) |
| `EVE_MAX_SIZE_MB` | 100 | a number; used only with `EVE_ROTATE=size` (an empty saved value is 100, 18.57) |
| `STATS_INTERVAL_SEC` | `30` | 5..300 |
| `RULES_SOURCES` | `et/open` | `suricata-update` source names, space separated |
| `RULES_URLS` | empty | your own URLs, comma separated |
| `RULES_GROUPS` | `emerging-p2p,emerging-policy` | the rule groups turned on in `enable.conf` |
| `RULES_UPDATE` | `on` | `on` `off` |
| `RULES_UPDATE_CALENDAR` | `weekly` | the systemd `OnCalendar` syntax |
| `EXCEPTIONS_DEFAULT_DAYS` | `30` | `0..3650`; how many days a new exception lasts when `exceptions add` gets neither `--days` nor `--never`; `0` means it never expires (task 40) |
| `NTOPNG_IFACES` | as `IFACES` | names, comma separated |
| `NTOPNG_PORT` | `3000` | 1..65535 |
| `EVEBOX_DB` | `sqlite` | `sqlite` `elasticsearch` |
| `EVEBOX_ES_URL` | empty | a URL, needed with `elasticsearch` |
| `EVEBOX_PORT` | `5636` | 1..65535 |
| `EVEBOX_RETENTION_DAYS` | `30` | number of days, `0` = no limit; the mechanism is by assumption A9 |
| `ACCESS_MODE` | `localhost` | `localhost` `lan` `nginx` `caddy`: nginx and Caddy are the two reverse proxies (18.79); with `caddy` no certificate is chosen |
| `CADDY_DOMAIN` | empty | with `ACCESS_MODE=caddy`: a domain name for a public certificate that Caddy gets and renews; empty means the local CA of Caddy |
| `BIND_ADDR` | `auto` | `auto` or one IPv4 address of this host (checked by `preflight`). `auto` = `127.0.0.1` in `localhost` mode and `0.0.0.0` in `lan` mode; an address makes ntopng, EveBox, the panel, the metrics backend, Grafana and node_exporter listen there. A non-loopback address with `ACCESS_MODE=localhost` opens the panels to `LAN_CIDR`: the panel runs with `-access lan` and the access confirmation is needed. Ignored with `nginx` (the services stay on `127.0.0.1`) |
| `LAN_CIDR` | auto | the CIDR of the network of the default-route interface, or a comma-separated list of CIDRs (v0.31.0); `auto` inside a list stands for that network, for example `auto,172.18.0.0/16` |
| `PANEL_PORT` | `9800` | 1..65535 |
| `PANEL_TLS` | `selfsigned` | `selfsigned` or `existing`: the certificate the panel serves; the panel always serves HTTPS (behind `ACCESS_MODE=nginx` the certificate is `NGINX_TLS`'s and this key is not used). There is no `none` since v0.61.0 (18.78) |
| `PANEL_CERT` | empty | absolute path of the PEM certificate for `PANEL_TLS=existing`; the user `dpistack` must be able to read it |
| `PANEL_KEY` | empty | absolute path of its PEM private key |
| `PANEL_2FA_REQUIRED` | `no` | `yes`, `privileged` or `no`: `yes` makes a second factor mandatory for every account, `privileged` only for the accounts that may change the system (18.82) (task 68, 18.81). An account without one is asked to set it up right after its password and has no session until it has; the person cannot turn it off. An API token stops working while its owner has no second factor and a new one lives at most 90 days (18.81) |
| `PANEL_2FA_GRACE_DAYS` | `0` | `0` to `90` (task 72, 18.87): the days after an account is created in which an account the policy covers may sign in with its password alone while it has no second factor. `0` is no grace period. Counted from the `created` date of the account, so an older account, and one without a date, has none. It reaches the panel as `-2fa-grace-days` only while `PANEL_2FA_REQUIRED` is not `no`; the panel adds `two_factor_grace_until` to `GET /api/me` while the grace runs |
| `PANEL_RUNTIME` | `native` | `native` (the unit `dpistack-panel.service`) or `docker` (the service `panel` of the same compose project: the image `dpistack-panel:<hash of the binary>` built on the host from `alpine`, `network_mode: host`, `pid: host`, `privileged`; commands to the host go through `nsenter -t 1 -m -u -i -n -p -- env DPISTACK_CALLER=panel dpistack ...`); heavy, affects the `panel` step |
| `PANEL_SOURCE` | `auto` | `auto` (a ready binary next to the installer, else a build), `build` (needs Go) or `prebuilt` (a ready binary only) |
| `NGINX_MANAGE` | `snippet` | `yes` (edits and reloads the system nginx) or `snippet` (only writes a file and prints the command) |
| `NGINX_TLS` | `selfsigned` | `selfsigned` `existing`: nginx always serves TLS; `existing` uses `NGINX_CERT` and `NGINX_KEY` for all three names. No `none` since v0.61.0 (18.78) |
| `NGINX_CERT` `NGINX_KEY` | empty | paths, needed with `existing` |
| `FIREWALL_MANAGE` | `no` | `no` `auto` (ufw or firewalld, only allow `LAN_CIDR`) |
| `METRICS_EXPORT` | `yes` | `yes` `no`; turns on `GET /metrics` of the panel |
| `METRICS_BACKEND` | `none` | `none` `victoriametrics` `prometheus`; `none` = the endpoint only, the user sets up the collection |
| `METRICS_BACKEND_RUNTIME` | `native` | `native` `docker` |
| `METRICS_BACKEND_PORT` | empty | empty = 8428 (VictoriaMetrics) or 9090 (Prometheus) |
| `METRICS_RETENTION` | `30d` | a number and the suffix `h`, `d`, `w` or `y`; with a metrics backend other values are refused (the backends read a bare number and `m` differently: VictoriaMetrics as months, Prometheus `m` as minutes) |
| `NODE_EXPORTER_ENABLE` | `no` | `yes` `no`; installs node_exporter (host metrics) and adds a `node` job to `scrape.yaml`; heavy, steps `nodeexp` and `metrics` |
| `NODE_EXPORTER_RUNTIME` | `native` | `native` (a GitHub release with a pinned sha256, the unit `dpistack-node-exporter.service`) `docker` (`prom/node-exporter`, `pid: host`) |
| `NODE_EXPORTER_PORT` | `9100` | 1..65535 |
| `GRAFANA_ENABLE` | `no` | `yes` `no`; installs Grafana; with a metrics backend it is provisioned as the default data source; heavy, step `grafana` |
| `GRAFANA_RUNTIME` | `native` | `native` (the vendor tarball from `dl.grafana.com`, its sha256 is read from the vendor `.sha256` file next to it; the unit `dpistack-grafana.service`) `docker` (`grafana/grafana-oss`) |
| `GRAFANA_PORT` | `3030` | 1..65535; the first login is `admin`/`admin` and Grafana asks for a new password |
| `WATCH_ENABLE` | `yes` | `yes` `no` |
| `WATCH_INTERVAL_SEC` | `60` | 10..3600 |
| `WATCH_EVE_STALE_SEC` | `300` | seconds without new events before `crit` |
| `WATCH_DROP_WARN_PCT` `WATCH_DROP_CRIT_PCT` | `1` `5` | percent |
| `WATCH_DISK_WARN_PCT` `WATCH_DISK_CRIT_PCT` | `15` `5` | free space, percent |
| `WATCH_RULES_WARN_DAYS` `WATCH_RULES_CRIT_DAYS` | `10` `30` | the age of the rules |
| `WATCH_REPEAT_MIN` | `60` | repeat an alert until the status is `ok` |
| `WATCH_AUTORESTART` | `no` | `yes` `no`; `yes` = at most 3 restarts an hour per component |
| `ALERT_ROUTES` | `crit:log,warn:log,device:log,sev1:log` | comma-separated event:channel pairs including optional monitor and behaviour, D474, D499 and D503 |
| `ALERT_QUIET_HOURS` | empty | HH:MM-HH:MM local time |
| `ALERT_MESSAGE` | `short` | short, detailed |
| `EVE_ALERT_PAYLOAD` | `no` | yes, no |
| `ALERT_CHANNELS` | `panel,log` | a subset of `panel,log,tg,mail,webhook,syslog` |
| `ALERT_TG_CHAT_ID` | empty | needed with `tg` |
| `ALERT_MAIL_TO` `ALERT_MAIL_FROM` | empty | addresses, needed with `mail` |
| `ALERT_WEBHOOK_FORMAT` | `json` | `json` `slack` `discord` `ntfy`: the body of a `webhook` message (18.73) |
| `ALERT_SYSLOG_TARGET` `ALERT_SYSLOG_PROTO` | empty, `udp` | `host`, `host:port` or `[ipv6]:port` (port 514), needed with `syslog`; `udp` or `tcp` |
| `DETECT_NOTIFY` | `no` | `yes` sends Suricata alerts to the delivery channels (task 57) |
| `DETECT_NOTIFY_SEVERITY` | `high` | `high` (severity 1), `medium` (1 and 2), `low` (1 to 3) |
| `DETECT_NOTIFY_CHANNELS` | empty | a subset of `ALERT_CHANNELS` without `panel`; empty: all of `ALERT_CHANNELS` except `panel` |
| `ALERT_INDEX` | `yes` | `yes` keeps `alerts-index.json`, one entry per rule (task 62) |
| `ALERT_INDEX_DAYS` | `30` | 1 to 365 days an entry stays after the last alert of its rule |
| `HISTORY_ENABLE` | `no` | `yes` makes the watchdog keep a roll-up per day (task 61) |
| `GEOIP` | `on` | `on` or `off`: the country, city and autonomous system of an address come from databases on this host (task 87); nothing needs to be entered, the databases download and renew themselves |
| `GEOIP_COUNTRY_SOURCE` | `dbip` | where the country database comes from: `dbip` (DB-IP Lite, CC BY 4.0), `open` (IPtoASN, public domain, daily), `maxmind` (GeoLite2, needs a key), `custom` (a URL of your own) or `off` |
| `GEOIP_CITY_SOURCE` | `dbip` | the same for the city database: `dbip`, `maxmind`, `custom` or `off` (`open` has no city database) |
| `GEOIP_ASN_SOURCE` | `dbip` | the same for the autonomous-system database: `dbip`, `open`, `maxmind`, `custom` or `off` |
| `GEOIP_CUSTOM_URLS` | empty | `country=https://...,asn=https://...`: a database of your own for each kind a source is `custom` for; `.mmdb`, `.mmdb.gz` or `.tar.gz` |
| `GEOIP_UPDATE` | `on` | `on` or `off`: the databases are fetched when missing and renewed by a timer; `off` leaves it to `dpistack geoip update` |
| `GEOIP_UPDATE_CALENDAR` | `weekly` | the systemd calendar of the timer, with a random delay of up to an hour |
| `GEOIP_SHOW` | `full` | what the panel shows beside a remote address when a user has not chosen: `full` (country, city and owner), `country`, `owner` or `off` |
| `GEOIP_DIR` | `auto` | where the `.mmdb` files live; `auto` is `/var/lib/dpistack/geoip` |
| secret `GEOIP_MAXMIND_KEY` | empty | the MaxMind licence key, only when a source is `maxmind` |
| `HISTORY_DAYS` | `90` | 1 to 3650 days kept; older day files are removed |
| `BACKUP_SCHEDULE` | `off` | `off` or a systemd calendar expression (`daily`, `weekly`, `Mon *-*-* 03:00:00`); anything else but `off` installs `dpistack-backup.timer` |
| `BACKUP_KEEP` | `7` | 1 to 365 scheduled backups kept in `BACKUP_DIR`; older ones are deleted |
| `BACKUP_DIR` | `/var/backups/dpistack` | absolute path of the scheduled backups; outside the state directory, so `uninstall` leaves it |
| `BACKUP_AGE_RECIPIENT` | empty | an `age` public key (`age1...`); when set, scheduled backups are written as `.tar.gz.age` and the host cannot open them |
| `DEVICE_NEW_NOTIFY` | `no` | `yes` sends a message when a private address appears for the first time; needs `HISTORY_ENABLE=yes` |
| `DETECT_NOTIFY_MAX_PER_HOUR` `DETECT_NOTIFY_DEDUP_MIN` | `20` `60` | 1 to 1000 messages an hour; the same signature, source and destination once in 0 to 1440 minutes (0: no de-duplication) |
| `TEST_SCHEDULE` | `off` | off or HH:MM daily on the sensor clock |
| `TEST_KNOWN_ALERT` | `no` | yes permits a request to http://testmynids.org/uid/index.html |
| `TEST_HTTPS_URL` | `https://example.com` | the URL of the live HTTPS test |
| `TEST_BT_LIVE` | `no` | `yes` sends the pcap to a live interface with `tcpreplay` and adds one test rule (sid 9000100, `dpistack-test.rules`) to the live Suricata |
| `TEST_ON_INSTALL` | `yes` | `yes` `no` |
| secret `ALERT_TG_TOKEN` | empty | the bot token |
| secret `ALERT_SMTP_URL` | empty | `smtp://user:pass@host:587` |
| secret `ALERT_WEBHOOK_URL` | empty | `https://...`, needed with `webhook`; the URL of a Slack or Discord hook is the credential |
| secret `SNMP_CREDENTIALS` | empty | base64-encoded JSON map keyed by device name. Internal SNMP verb only. |
| secret `METRICS_TOKEN` | generated | 32 random bytes in hex, created with `METRICS_EXPORT=yes` |

Load-time checks (cross checks):

- `NDPI_ENABLE=yes` with `SURICATA_SOURCE` of `distro`/`oisf` is allowed only if the file `ndpi.so` is found after the install; otherwise the installer offers `SURICATA_SOURCE=source` (interactive) or stops with code 2 (non-interactive).
- `EVE_TYPES` without `stats` with `WATCH_ENABLE=yes` gives a warning: the checks `eve_fresh` and `drop_rate` get the status `na`.
- `METRICS_BACKEND` other than `none` with `METRICS_EXPORT=no` is refused: the backend has nothing to scrape.
- `EVEBOX_DB=elasticsearch` without `EVEBOX_ES_URL` is refused; `EVE_FILE=no` with `EVEBOX_DB=sqlite` is refused.
- `ACCESS_MODE` other than `localhost`, and a non-loopback `BIND_ADDR` (not with `nginx`), need the confirmation of the warning of section 1 (non-interactive: `--set ACCESS_CONFIRM=yes`, the key is not saved). `BIND_ADDR` must be an IPv4 address that is not `0.0.0.0` and, outside `nginx`, an address of this host (`preflight`, code 3).
- `SURICATA_MODE=ips` works only with `SURICATA_RUNTIME=native`; `IPS_METHOD=afpacket` needs an even number of interfaces (at least two).

The free keys (the `free` type) are checked against the patterns of `SCHEMA_PATTERN` in `lib/schema.sh`. Their values end up in YAML, nginx and systemd, in the arguments of `curl` and `suricata-update`, and root executes or reads all of it, while `dpistack config-write` lets the panel change them. A value outside the format is refused before it is written anywhere: no quotes, no backslash, no `$`, no backticks, no `;`, no braces and no leading `-` that a command would read as an option. The format of the keys: `IFACES` and `NTOPNG_IFACES` are interface names, comma separated; `LAN_CIDR` is `auto` or `address/length`; `BIND_ADDR` is `auto` or an IPv4 address; `HOME_NET` is `auto` or a list of CIDRs; `TEST_HTTPS_URL` and `EVEBOX_ES_URL` are `http://` or `https://` URLs; `ALERT_SMTP_URL` is a `smtp://` or `smtps://` URL; `NGINX_CERT` and `NGINX_KEY` are an absolute path; `*_VERSION` is letters, digits and `. ~ + : _ -`; the others are described in the code next to the pattern. A refused value of a secret key is not printed in the error message.

`NTOPNG_VERSION` and `EVEBOX_VERSION` pin the version of the package at install (`package=version` for apt, `package-version` for dnf). A change of the version of an already installed package does not reinstall it.

### 4.4 The CLI of the installer and of the persistent command `dpistack`

`install.sh` (run from a clone or an archive, before the install) and `dpistack` (the persistent command, available after the install, section 5.2) take the same syntax:

```
install.sh [command] [options]
dpistack [command] [options]

commands: install | reconfigure | upgrade | uninstall | status | diag | test | logs
options:  --config FILE          the path to dpistack.conf (default /etc/dpistack/dpistack.conf)
          --set KEY=VALUE        override a key, may be repeated
          --non-interactive, -y  no questions; missing values take their defaults
          --fast                 install: the short questionnaire (5.1) instead of the guided setup
          --advanced             ask every key, not only the basic level
          --dry-run              show the plan, change nothing
          --only STEP[,STEP]     run only the given steps
          --skip STEP[,STEP]     skip steps
          --force                overwrite hand-edited files (with a backup)
          --purge                for uninstall: also remove the data and the configs
          --no-color             no ANSI colors in the menu and the output
```

Without `--non-interactive`, and on a terminal (or with the variable `DPISTACK_INPUT`), the command `install`, `reconfigure` or `dpistack` itself with no arguments opens the text menu instead of a row of questions, section 5.0. `--set` and `--config` then act as pre-filled values that the menu shows and lets you change. The difference between `install.sh` and `dpistack` is only the default state: `install.sh` with no arguments and no installed config always offers the install; `dpistack` with no arguments and an already installed config opens the control menu, not the install menu (section 5.2).

`test`, `logs <id>` and the other verbs of section 4.5 (`start`, `stop`, `restart`, `reload`, `config-*`, `rules-*`, `iface`, `mode*`, `fw`, `settings`, `panel-passwd`, `health`, `version`, `self-update`) are verbs of the same command. There is no separate program `dpistack-ctl` (v0.21.0 made it a link, v0.24.0 removed it; an old link is deleted by the `selfinstall` step). `reconfigure --light` is the non-interactive form (light changes only, otherwise code `3`).

**Root only.** Every `dpistack` and `install.sh` command without root ends with code `1` and a message; the panel comes through `sudo -n`, which gives root. If `SUDO_USER` matches the user of the panel, only the verbs of section 4.5 are accepted, and the installer commands (`install`, `upgrade`, `uninstall`, the interactive `reconfigure`) get code `2`. Tests set `DPISTACK_VERBS_ONLY=1` to treat every argument as a verb (the helper `tests/helpers/verbs`).

`status` first prints the components (like `status --json` in 4.5, but as text), then the result of `check` for every step: `ok` or `mismatch` with the reason. It changes nothing. `status --json` returns the components only.

Exit codes: `0` success, `1` a step failed, `2` bad arguments or config, `3` preflight failed or the change is not supported in this mode.

`diag` (v11, read only): one text report for troubleshooting on a stand: the platform and the support level, the versions of the components, `suricata --build-info`, packages, repositories, `dpistack.conf`, the state, services and `systemctl --failed`, the network, SELinux and the firewall, `suricata -T`, the tail of the installer log and `journalctl`. It goes to stdout and to the file `DIAG_OUT` (by default a new `mktemp` file, the path is printed; the project uses no fixed paths in `/tmp`); tokens, passwords and a login with a password in a URL are replaced with `<hidden>`. This is the file the owner sends after checking a platform.

### 4.5 The verbs of `dpistack` (the former `dpistack-ctl`)

The only place of the privileged actions of the panel and the watchdog. It works as root through `sudo -n dpistack <verb>`; the rule in `/etc/sudoers.d/dpistack` names `/usr/local/sbin/dpistack`, and `dpistack` itself lets the panel user reach only the verbs of this table (section 4.4). All arguments are checked against the lists below before any action. Shell metacharacters in arguments are refused.

| command | what it does |
| --- | --- |
| `status [--json]` | for every component: `id`, `runtime`, `state` (`active` `inactive` `failed` `absent`), `enabled`, `version`; plus `ndpi_plugin` (`loaded` `absent`) and `suricata_geoip` (`active` `pending` `no-database` `unsupported` `container` `absent` `off`, D366) |
| `start\|stop\|restart <id>` | controls a component through its runtime; `<id>` only from 4.1 |
| `reload suricata` | reloads the rules without stopping (`ruleset-reload-nonblocking`) |
| `logs <id> [-n N] [--follow]` | the log of a component, `N` up to 1000 |
| `config-read <name>` | prints the current file |
| `config-write <name> [--apply\|--check]` | reads stdin, puts it into `staging/`, checks, makes a backup, replaces atomically; `--apply` then reloads the component, and for `dpistack.conf` runs `reconfigure` |
| `config-revert <name>` | restores the latest backup |
| `reconfigure [--light] [--dry-run]` | applies the current `dpistack.conf` with no questions: finds the affected steps (section 5.3), renders the configs again and restarts the components. It installs no packages and builds nothing: on a change of "heavy" keys it refuses with code 3 and asks for `install.sh reconfigure` |
| `settings list\|check\|set\|secret\|job` | every setting with its value (and, from v0.45.0, per key `steps`, `touches`, the labels of what a change touches, and `depends`, the conditions under which the key applies: `[{key,op,values}]`, `op` is `=`, `!=` or `~`, all must hold), the checks, the weight of a change and the busy ports; `set --apply` applies a light change at once, `--apply-heavy` starts a heavy one as a separate job (`dpistack-apply`), `--confirm-access` confirms a wider access, `secret KEY` takes the value from stdin; `job` reports the progress |
| `settings profile list [--json]`, `show <name> [--json]`, `save <name> [--by NAME] [KEY=VALUE...]`, `delete <name> [--by NAME]`, `apply <name> [--apply\|--apply-heavy] [--confirm-access]` | named sets of keys in `profiles.json`: `list` gives `{profiles:[{name,created,by,count}]}`, `show` gives `{name,created,by,keys:{K:V}}`; `save` takes the pairs from the arguments or from stdin, refuses an unknown key, a secret, a key given twice, more than 100 keys, a 51st profile, and values that `settings check` refuses (3, or 5 for an unknown key), and saving a name again replaces it; the name is 1 to 32 characters of `a-z 0-9 - _`, starting with a letter or digit (otherwise 5); `apply` is `settings set` with the pairs of the profile and the same flags, so it has the same checks, the same weight and the same confirmation of a wider access; `save`, `delete` and `apply` are audited, `list` and `show` are not; changes the file under a lock (18.44) |
| `rules-update` | `suricata-update`, the `suricata -T` check, a reload; on an error the set is rolled back. What the tools said (the last 40 lines) goes to stdout on success and on failure alike: the panel needs the reason |
| `rules-sources list [--enabled]\|enable\|disable\|add-url\|remove <arg>` | rule sources; `list --enabled` shows the enabled ones |
| `rules-group enable\|disable\|drop\|alert <group>` | `enable` and `disable` edit `enable.conf`; `drop` adds `group:NAME.rules` to `drop.conf` (suricata-update turns the rules of the group into `drop`), `alert` removes it (task 58) |
| `rules-sid enable\|disable\|drop\|alert <sid>` | `enable` and `disable` edit `disable.conf`; `drop` adds the sid to `drop.conf`, `alert` removes it; `sid` is a number only (task 58) |
| `assets tag` | stdin JSON with address and tags. Atomically replace one entry in assets.json. |
| `snmp set`, `snmp get`, `snmp delete` | internal panel caller only. Read name and, on set, credentials from stdin. Only get returns the named secret to the polling process. |
| `alerts behaviour` | stdin JSON array of 1–128 findings, D503 |
| `alerts monitor` | stdin JSON with name, kind and failing. See D499. |
| `exceptions list [--json]` | Engine entries and current panel entries with scope, dest and paused_until. Panel IDs are panel: followed by 16 lowercase hex digits. See D478. |
| `exceptions add suppress 0 --behaviour CHECK --scope panel` | Also accepts preview and existing panel options, D504 |
| `exceptions add suppress\|limit <sid> [--scope panel\|engine] [--track src\|dst] [--ip ADDR] [--dest ADDR] [--replace ID] [--pause 24] [--count N --seconds S] [--days N\|--never] [--note TEXT] [--by NAME]` | D478. Preview uses the same arguments with preview in place of add. Engine writes still require the Suricata check and reload. |
| `exceptions remove <id>` | removes a panel ID or engine entry (`kind:sid:track:ip`, `any` for none) |
| `exceptions prune` | removes expired engine entries (the watchdog runs it). Panel entries remain available for review. |
| `rules-search <q>` | up to 50 rules by `sid` or the text of `msg` |
| `rules-stats [--json]` | `{ruleset:{present,updated,total,enabled,disabled}, local:{total,enabled,disabled}, sources:[{name,cached,total,enabled,disabled,missing,fetched}]}`; a source is counted from its newest cache file and each rule has its state in the merged set (18.41) |
| `rules-history [--json]` | `{updates:[{time,result,loaded,total,enabled,added,removed,modified,parsed}]}`, the last 50 updates, newest first; `rules-update` writes one line per update (the last 100 are kept) |
| `rules-describe <sid>...` | 1 to 20 sids: `{rules:[{sid,msg,enabled,where,action}], asked}`, from the merged set and `local.rules` |
| `rules-find [--class C] [--source S] [--state enabled\|disabled\|any] [--text T]` | `{results:[{sid,msg,class,enabled,action}], truncated, source_known}`, up to 50 rules, disabled ones too; at least one filter; a number as the text is an exact sid |
| `rules-facets` | `{classes:[{name,count,enabled,disabled}], sources:[name]}`: what the filters of `rules-find` offer (the 200 largest categories) |
| `rules-local check` | the candidate `local.rules` on stdin (1 MiB at most); `{ok,rules,problems:[{line,kind,text}],warnings:[{line,text}],suricata:{run,ok,output}}`; kinds `not_a_rule`, `no_sid`, `duplicate`, `conflict`; a sid outside 9000000 to 9999999 is a warning; writes nothing |
| `config-history <name> [<version>]` | `{name,versions:[{id,time,size,lines}]}` newest first (the backups of every change), or the content of one version; ids look like `20261108T101010Z` |
| `capture remote-script` | prints a POSIX shell script for the sender from the configured tunnel. Takes no further arguments. Runs no remote commands |
| `iface list\|add\|remove <name>` | lists capture devices (the managed device for bridge and tunnel). Add and remove edit `IFACES` and call `reconfigure` |
| `mode ids\|ips [--confirm-timeout SEC]` | switches the mode; for `ips` it rolls back by itself if `mode-confirm` does not come within `SEC` (10-3600, 120 by default); `mode status [--json]` shows the mode, the method and the seconds left |
| `mode-confirm` | confirms the switch to IPS or gateway forwarding; with no pending switch, or after the time is over, code 3 |
| `ips status [--json]` | `{mode,method,chains,backend,pending,remaining_sec,drop_rules:{enabled,disabled,local_enabled,local_disabled},counters:{time,accepted,blocked,rejected,replaced}\|null,blocked:[{time,src,dest,proto,sid,msg}],checks:[{id,state,text}],ready}`; read only; `checks` are `mode`, `suricata`, `firewall`, `queue`, `confirm` with the state `ok`, `warn`, `fail` or `na`; `ready` is true in IPS mode when no check fails (18.42) |
| `ips test [--sid N,... or --rule-stdin] [--pcap NAME] [--json]` | With --rule-stdin, validate and replay one draft (D473). The command replays a shipped pcap (`tests/data/NAME.pcap`, now `bittorrent`) through Suricata offline with `--simulate-ips` and the active drop rules (or up to 20 sids); `{ran,pcap,simulate_ips,loaded,matched:[{sid,msg,would_drop}],would_drop,requested:[{sid,state}],reason}`; a sid state is `would_drop`, `alert_only`, `no_match`, `disabled`, `not_found` or `needs_ndpi`; a Suricata in a container or none gives `ran:false` and a `reason`, exit 0; a bad argument gives 5; never touches the capture or the main `eve.json` |
| `ips block\|allow list [--json]` `add <addr[/prefix]> [--days N\|--never] [--note T] [--by NAME]` `remove <addr\|sid>` `prune` | the block and allow lists of hosts (task 58, v0.53.0): each entry is two lines in `local.rules` (a comment `# dpistack-block\|allow: added= expires= by= note=` and `drop ip ADDR any <> any any (msg:"dpistack block ADDR"; sid:N; rev:1;)`, `pass ip` for `allow`), sids from 9100000 to 9199999. `add` checks the address (`exc_valid_ip`; loopback, the unspecified address, an IPv4 prefix shorter than /8 and an IPv6 one shorter than /16 are exit 5), the note and `--days` (1 to 3650; no expiry by default, D187), runs `suricata -T` on the candidate (exit 3, file unchanged), commits through `config_commit` and applies like any change of `local.rules` (`rules-update`). The same address again replaces its entry; a sid of the range already in the file is never reused. In IDS mode `add` says that a drop rule only alerts. `remove` takes an address or a sid of that list (exit 5 when there is none). `prune` drops the expired entries of that list. Every change is audited (`cli ips`), a list is read only. Lines that are not entries are kept as they are |
| `pcap status --json` | mode, capacity and used bytes, files and oldest packet (Unix seconds or null) |
| `pcap export` | JSON on stdin (D501), classic pcap on stdout. Exit 4 for off or empty, 5 for invalid reference, 6 over limit |
| `pcap analyze <file> [--json]` | replays a capture of yours (task 60, v0.55.0): classic pcap or pcapng by its first bytes (not by the name), up to `PCAP_MAX_MB` (exit 5 for a missing, empty, too big or not-a-capture file), through `suricata -r` with the live `suricata.rules`, the live `threshold.config` (exceptions apply, so a replay checks them) and the real `HOME_NET`, in a private temp directory that is deleted at the end: the live logs and state are never touched. `{ran, file, bytes, flows, packets, alerts: [{sid, msg, severity, count, src, dest, would_drop}], protocols: [{app_proto, flows, bytes}]}`, alerts and protocols sorted by count; in a container, without Suricata or without a rule set `ran` is `false` with a `reason`, exit 0. The application protocol is the `app_proto` of the flow events (Suricata's own detection); nDPI adds no EVE field (see 6), its rules show up as alerts |
| `report daily\|weekly [--date YYYY-MM-DD] [--json]` | adds up the day files of one day or of the 7 days ending at the date (default today, UTC): `{label, from, to, days, flows, bytes, apps, devices, alerts, new_devices}`, the lists are the ten biggest (apps and devices by bytes, alerts by count); `new_devices` are the addresses of `devices.json` whose first day is in the range; no file in the range gives `days: []` and a sentence that names `HISTORY_ENABLE`; a bad date is exit 5, a bad option 2 (task 61, v0.56.0) |
| `devices [--json]` | the private addresses of `devices.json`, `{ip, first, last}`, the one seen last first |
| `update-keys [--list\|--json\|--yes]` | the settings that this version brought or that are empty (18.75): `--list` prints them with kind, default and hint, `--json` gives `{pending: [{key, kind, default, hint}]}` (the panel may call only this), without a flag it asks for each (Enter keeps the default, a value is checked like in the menu, `s` keeps the defaults of the rest, `x` stops) and applies the answers with `reconfigure`, `--yes` keeps the defaults and clears the list; without a terminal and without a flag it is exit 2 |
| `alerts note <key> --note TEXT [--by NAME]` | Add to the alert history without changing its state. |
| `alerts deliveries --json` | The last 50 delivery results, newest first. |
| `alerts test CHANNEL` | Send one marked test using the saved configuration (D476). |
| `alerts list [--range PERIOD] [--state S] [--source S] [--severity S] [--json]` | `{ts, alerts:[{key,source,severity,title,detail,first_seen,last_seen,count,state,by,note,decided_at,until,cleared}], counts:{new,acknowledged,snoozed,resolved,new_crit}}`; `key` is `watch:<check id>`, `monitor:<kind>:<name>`, `behaviour:<check>:<host>` or `sid:<number>`, `source` is `watchdog`, `monitor`, `behaviour` or `suricata`, `severity` is `crit`, `warn` or `info`, `state` is `new`, `acknowledged`, `snoozed` or `resolved`; `counts` are of all alerts, not of the filter; a bad filter value gives 5; read only (18.43) |
| `alerts history [--limit N] [--json]` | `{history:[{ts,kind,key,action,by,note,detail}]}`, newest first, `kind` is `action` (a decision of a person) or `event` (a status change of the watchdog, from `events.jsonl`); `--limit` 1 to 500, 100 by default, otherwise 5; read only |
| `alerts ack\|resolve\|reopen <key> [--note T] [--by NAME]`, `alerts snooze <key> --for 1h\|4h\|24h\|7d [--note T] [--by NAME]` | sets the state of an alert and writes one line to the history of `alerts-state.json`; `reopen` drops the decision; the key must be an alert now or one with a decision, otherwise 5; a bad key, note (80 characters of letters, digits and `. _ : / @ + , = -`), name or `--for` gives 5; changes the file under a lock, so two at once both land; audited (`cli alerts`) |
| `tokens create --user U --name N [--scope S] [--addresses LIST] [--days D] [--json]` | makes an API token for an account and prints `{id, token, expires}` once (without `--json`, the id, the token, the expiry and a reminder): the token is `dpt_` and 43 characters of randomness, only its SHA-256 goes into `api-tokens.json`, and it is nowhere else (not in the log, not in the audit); the scope is `read`, `viewer`, `analyst`, `operator`, `admin`, `ai:read` or `ai:propose` (18.127) and may not hold more than the account may do (5); the name is 1 to 32 of `a-z 0-9 space . _ -`; `--days` is 1 to 365 (90 by default, otherwise 5), `08` is eight; the account must exist and not be disabled; at most 10 tokens an account and 100 in all (5); audited as `cli tokens` |
| `tokens list [--user U] [--json]` | `{tokens:[{id,name,user,scope,created,expires,expired}]}`, newest first, never the hash; read only |
| `tokens revoke <id> [--user U]` | removes a token; with `--user` it must be that account's, otherwise (and for an id that is not 8 hex digits or is unknown) 5; audited |
| `security check [--json]` | `{ts, checks:[{id,level,title,detail,fix}], counts:{ok,warn,crit,na}}`, seven items in this order: `access-mode`, `tls`, `default-ports`, `stale-users`, `two-factor`, `rules-files`, `secret-files` (`two-factor` is new in v0.66.0, 18.83); `level` is `ok`, `warn`, `crit` or `na`, and every item that is not ok or na has a `fix`; reads settings, the modes of files and the audit log, changes nothing, not audited (18.45) |
| `mode-rollback`, `fw apply\|remove\|restore` | internal: the rollback by the timer and the `DPISTACK` chain (`dpistack-fw.service` calls `restore` at boot) |
| `test <check> [--json]` | section 10 and D481, including all and scheduled |
| `test list\|history\|add\|once [--json]`, `test remove <id>` | D482. Add and once read JSON from stdin |
| `health [--json]` | one run of the watchdog |
| audit of verbs | every verb of this table that changes something (not `list`, `status`, `check`) appends a line to the audit log when it is run by hand (task 35) |
| `diagnose [<part>]` | the parts that should run and do not: state, systemd exit status and the last 25 log lines; the installer runs the same after a step that is "partly applied" and at the end (v0.29.1) |
| `runtime [--json]` | what can run in Docker, the runtime of every part, the links between them (4.10) |
| `panel-passwd` | reads the password from stdin, writes an argon2id hash into `panel.auth` and into the user `admin` of `users.json` |
| `users list [--json]`, `users add <name> <role> [--perms a,b]`, `users passwd <name>`, `users role <name> <role> [--perms a,b]`, `users disable\|enable\|remove <name>` | users of the panel in `/etc/dpistack/users.json` (task 34); passwords on stdin, 8 characters at least; exit 3 when the change would leave nobody able to manage users, 4 for an unknown user; open to the panel |
| `backup create [--out FILE]`, `backup list [--json]`, `backup verify FILE`, `backup restore FILE [--dry-run]` | archives of the configs in `/var/lib/dpistack/archives/` (task 36, 18.36); `create` and `restore` are audited; the panel may name an archive by its file name only (`--out` and paths give 5 for it); exit 3 for an archive or a configuration that failed its checks, 4 for a missing archive |
| `backup run`, `backup verify FILE --identity KEY`, `backup restore FILE --identity KEY` | task 63 (18.76): `run` is what `dpistack-backup.service` starts (an archive into `BACKUP_DIR`, encrypted to `BACKUP_AGE_RECIPIENT` when set, then retention by `BACKUP_KEEP`); `--identity` names the age key file that opens an encrypted archive; root only, the panel gets 5 |
| `tls show [--json]`, `tls renew [--force]`, `tls import CERT KEY` | task 64 (18.77), `import` task 66 (18.78): `import` checks a certificate issued elsewhere (PEM, the key belongs to it, not expired) and copies it to `etc/dpistack/tls/imported.crt` and `.key`, which the panel and nginx read, and is what a Certbot `--deploy-hook` runs; `show` lists each certificate dpistack makes or points at (`PANEL_TLS`, or the nginx ones with `NGINX_TLS=selfsigned`) with its expiry and SHA-256 fingerprint; `renew` makes a new self-signed pair for the ones with fewer than 30 days left, or for all with `--force`; certificates issued elsewhere are left alone; root only, the panel gets 5 |
| `users totp-set <name>` (JSON on stdin), `users totp-reset <name>`, `users totp-used <name>` (hash on stdin) | task 65 (18.80): store, remove and spend the second factor of an account. What the panel calls; a root can run them too (`totp-reset` is the way back when the device and the recovery codes are lost). The secret and the hashes are never arguments (an argument is in the process list and the sudo log); `users list --json` has `two_factor` and never the secret |
| `version` | the version of the bundle |

Arguments: letters, digits and `. _ : = / @ + , -` and a space are allowed (`rules-search` takes a phrase); everything else, including `; | & $ ( ) < > \` quotes and a line break, gives code `5` before any action. A URL with `?`, `&`, `%` therefore does not pass `rules-sources add-url`.

`logs <id> -n N --until-stdin-closed` (v16): the same as `--follow`, but the stream ends when the stdin of `ctl` is closed. The panel needs it: it does not run as root and cannot send a signal to the `sudo` process, so it has no right to kill `ctl` when the connection breaks. The panel keeps stdin open while the client listens and closes it when the client has gone; `ctl` then stops `journalctl` even if there are no new lines. The other ways to call `--follow` do not change.

`logs -n N`: `N` from 1 to 1000, leading zeros are a decimal notation (`08` is 8, `01750` is refused as 1750). `config-write dpistack.conf` refuses the secret keys (`ALERT_TG_TOKEN`, `ALERT_SMTP_URL`, `ALERT_WEBHOOK_URL`, `METRICS_TOKEN`): secrets live only in `secrets.conf`. Writing and rolling back configs take the installer lock (they wait up to 30 seconds) so that the file does not change while `install.sh` renders from it.

`config-write --apply`: `dpistack.conf` runs `reconfigure`; `suricata.yaml` restarts `suricata`; `evebox.yaml` and `ntopng.conf` restart their component; `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf` run `rules-update`. A file written through `ctl` counts as hand-edited for the installer (5.4): `config-write` does not update the hash of the last render.

`reconfigure` compares `dpistack.conf` with the snapshot `applied.<KEY>` in `state`, not with the file itself, because `config-write` has already replaced the file. `ACCESS_CONFIRM=yes` is substituted only while `ACCESS_MODE` and `BIND_ADDR` equal the applied ones; a change of the access goes through `install.sh reconfigure` (or `settings set --confirm-access`). A heavy change gives code `3` and a message with the words `install.sh reconfigure`.

`iface add|remove` writes `IFACES` into `dpistack.conf` (with a backup) and calls `reconfigure`; on a failure the file is restored from the backup. The name for `add` must exist in the system, otherwise `5`; the last interface cannot be removed (`3`).

`rules-sources list` prints `suricata-update list-sources` (every source of the index, without the "enabled" mark), `list --enabled` prints `suricata-update list-enabled-sources`; `add-url` names a source `dpistack-custom-<8 characters of the sha256 of the URL>`. `rules-group enable|disable` adds and removes the line `group:<name>.rules` in `enable.conf`, `rules-sid` the line `<sid>` in `disable.conf`; they do not change `RULES_GROUPS` in `dpistack.conf`.

`panel-passwd` calls the `argon2` CLI (the package `argon2`, installed by the installer): `-id -t 3 -m 14 -p 4 -l 32 -e` (16 MiB: the check runs inside the panel; 64 MiB did not fit into the `MemoryMax=64M` that the panel unit had before v0.23.0, and the panel keeps refusing a hash heavier than 32 MiB and asks to set the password again), a salt of 16 random bytes. The password goes to stdin, not to the arguments. The line `$argon2id$...` is written into `panel.auth`, permissions `0640`, group `dpistack`; while the user does not exist yet (the first install) the group is set by the `panel` step. The same code writes the password at an install from the menu.

The allowed `<name>` for configs: `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `dpistack.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`, `threshold.config`.

Checks at `config-write`: `suricata.yaml`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`, `threshold.config` pass `suricata -T` on a temporary copy of the set; `dpistack.conf` passes the schema check of 4.3; `evebox.yaml` and `ntopng.conf` are checked for non-emptiness only: EveBox and ntopng have no config check mode (assumption A8 closed). For `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf` `suricata -T` checks that the set stays workable, but these files themselves are read only by `suricata-update`. A failed check: nothing changes, code `3`, the output of the check goes to stdout.

**Help and spelling (v0.48.0, 18.54).** `dpistack help` prints the commands grouped by task with the exit codes; `help --all` is the flat reference (the same text a command that does not exist prints, with a "did you mean" line before it); `help settings` says which of `settings set`, `reconfigure` and `config-write` to use; `help ids` lists the component and config names. `<command> --help` or `-h` prints the lines of that command and runs nothing. The commands with a hyphen also take two words: `rules update|sources|group|sid|search|stats|history|describe|find|facets|local` is `rules-<word>`, `config read|write|revert|history` is `config-<word>`, `mode confirm` is `mode-confirm`; the hyphenated names stay and are what the panel, the sudoers file and the audit log use (the audit line names the one-word verb). `info [--json]` prints the address of every switched-on web screen for the current `ACCESS_MODE` (`127.0.0.1` in localhost mode with the SSH tunnel hint, `BIND_ADDR` or the first address of the machine otherwise, `https` when `NGINX_TLS` is not `none`). Both are reads and are not audited.

Exit codes: `0` success, `1` error, `2` misuse, `3` the check failed or the action is unavailable in this mode, `4` the component is missing, `5` a name outside the list.

### 4.6 `health.json` and events

`/var/lib/dpistack/health.json`, rewritten atomically by every run of the watchdog:

```json
{
  "ts": "2026-09-24T12:00:00Z",
  "overall": "ok",
  "checks": [
    { "id": "suricata.process", "status": "ok", "value": "active", "detail": "", "since": "2026-09-24T09:00:00Z" }
  ]
}
```

`status` is only `ok`, `warn`, `crit`, `na`. `overall` takes the worst status, `na` does not count. `since` changes only when the status changes.

The ids of the checks: `<id>.process` and `<id>.port` for `suricata` (there is no port, only the process), `evebox`, `ntopng`, `redis`, `panel`, and, when installed, `victoriametrics` or `prometheus`, `node_exporter` and `grafana`; `suricata.eve_fresh`, `suricata.capture`, `suricata.drop_rate`, `disk.free`, `redis.eve_stream`, `migrate.pending`, `rules.age`, `watch.status`.

`/var/lib/dpistack/events.jsonl`: a line per status change of a check, the `panel` channel:

```json
{"ts":"...","check":"suricata.drop_rate","from":"ok","to":"warn","detail":"drops 2.4%"}
```

`/var/lib/dpistack/tests-last.json`, the last result of each test of section 10. Running one test does not erase the result of another:

```json
{"results":[
{"name":"bittorrent","status":"pass","detail":"signature: ET P2P BitTorrent DHT ping request","duration_ms":812,"timestamp":"2026-10-08T12:00:00Z"}
]}
```

One object per line, so the file can be merged without `jq`. `status` is `pass`, `fail`, `skip`. Permissions `0644`.

The threshold rule for `health.json` and `ctl health`: a value exactly at a threshold gives the worse of the two statuses (`drop_rate` 1 % with `WARN=1` is `warn`, free space exactly `WARN` is `warn`, an age of `WATCH_EVE_STALE_SEC` is `crit`). The comparison is exact arithmetic with no rounding. An event in `events.jsonl` is written on a status change; the first appearance of a check with the status `ok` or `na` does not count as an event.

### 4.7 EVE: the fields the panel and the tests rely on

| field | where | what for |
| --- | --- | --- |
| `timestamp`, `event_type`, `in_iface`, `src_ip`, `dest_ip`, `proto` | all events | the event feed, filters |
| `flow.start`, `flow.end`, `netflow.start`, `netflow.end` | flow or netflow | optional exact packet time bounds with offset and fractional seconds |
| `alert.signature`, `alert.signature_id`, `alert.severity`, `alert.category` | `alert` | the feed, the BitTorrent test |
| `tls.sni` | `tls` | the HTTPS test |
| `alert.metadata` | `alert` | an nDPI detection, if the rule with `ndpi-protocol` or `ndpi-risk` sets `metadata` |
| `stats.capture.kernel_packets`, `stats.capture.kernel_drops` | `stats` | the drop rate, the packets chart, the metrics |
| `stats.uptime` | `stats` | the metrics |
| `stats.decoder.{invalid,vlan,gre,erspan,vxlan,geneve}`, `stats.tcp.{reassembly_gap,ssn_memcap_drop,segment_memcap_drop}`, `stats.flow.memcap` | stats | optional cumulative counters for Mode |
| `dest_port`, `app_proto` | flow | optional port and protocol for encrypted DNS indicators |

Optional nDPI fields on flow, netflow and alert events are defined in D495. Rule alerts remain the fallback.

The drop rate of an interval: `delta(kernel_drops) / delta(kernel_packets) * 100`. The counters accumulate; a reset (a value lower than before) skips the interval.

### 4.8 The HTTP API of the panel

All answers are JSON, an error is `{"error":"text"}` with the code 4xx/5xx. All methods except `POST /api/login` and `GET /metrics` need a session. The methods that change something need the header `X-CSRF-Token`. From v0.46.0 a method that needs a session also takes an **API token** in its place: `Authorization: Bearer dpt_...` (the word `Bearer` in any case), made by `dpistack tokens create` (18.45). A request with that header is never read as a session, even when a cookie came with it; it needs no `X-CSRF-Token`; it acts as the owner of the token with the permissions of the token's scope, never more than the owner holds now (a disabled or removed owner stops it at once); a `read` token is refused every method but GET, HEAD and OPTIONS with `403 this token is read only`; an expired or unknown token is 401, and an address that sends 30 wrong tokens in 5 minutes gets 429 for every token, a right one included (a right token is never counted). Tokens and sessions are managed only with a session: `/api/security/sessions*` and `/api/security/tokens*` answer a token with 403. The audit line of a token request names `token:<name>`.

| method and path | what it does |
| --- | --- |
| `POST /api/login`, `POST /api/logout` | the session is in a `HttpOnly; SameSite=Strict` cookie; the login body is `{username?, password}`, no name means `admin`; a wrong name, a disabled user and a wrong password give the same answer |
| `GET /api/backups`, `POST /api/backups`, `GET /api/backups/{name}`, `POST /api/backups/{name}/verify`, `POST /api/backups/{name}/restore` | permission `backup.manage`; list, create, download (the panel reads the archive from `-backups-dir` and follows no link), verify, and restore with `{dry_run:true}` (the difference) or `{acknowledged:true}`; a bare restore is 400; a failed check is 409 with the checker's words in `output` |
| `GET /api/audit`, `GET /api/audit/export` | permission `audit.view`; filters `user`, `action` (substring of action and target), `result` (`ok`, `denied`, `error`), `since`, `until` (a date or RFC 3339), `limit` (up to 5000); the export is `csv` or `json` as a download (CSV cells that start like a formula are quoted) |
| `GET /api/me`, `POST /api/me/password` | who is signed in with the permissions and whether the account has a second factor (`two_factor`); a user changes their own password with the current one (their sessions end) |
| `POST /api/login/totp` | task 65: the second step of a sign in whose password was right. Body `{ticket, code}` or `{ticket, recovery}`; answers 200 with the cookies and `recovery_left`, 401 for a wrong code or an ended ticket, 429 after 10 attempts from one address in 5 minutes. `POST /api/login` answers `{ok:false, totp_required:true, ticket}` and sets no cookie for such an account |
| `POST /api/me/totp/setup`, `/enable`, `/recovery`, `/disable` | task 65, any signed-in user, own account: `setup {password}` returns a secret, the `otpauth://` URI and a QR code and stores nothing; `enable {code}` stores the secret and returns the ten recovery codes once; `recovery {password, code}` makes new ones; `disable {password, code or a recovery code}` turns it off; the other sessions of the account end |
| `POST /api/users/{name}/totp/reset` | task 65, `users.manage`: takes the second factor off an account whose device is lost; its sessions end |
| `GET\|POST /api/users`, `PUT\|DELETE /api/users/{name}` | permission `users.manage`; the list never holds a hash; nobody can remove or disable their own account |
| permissions | every other route needs one (table in `panel/internal/api/users_test.go`, checked for every role); reading `/api/config*` needs `configs.edit`; a missing permission is 403 `{"error":"forbidden","permission":...}` |
| `GET /api/system/interfaces/history?range=24h` | view. Shared Unix times and step in seconds. Each interface has rx and tx byte rates and nullable pps and drops for incoming packet and drop rates. No range or 1h gives the original hour of byte rates. |
| `GET /api/system` | permission `view`; the host state read from `/proc`, `/sys` and statfs: `uptime_seconds`, `load` (3 numbers), `cpu` (`cores`, `percent` since the previous call, `null` on the first), `memory` (kB), `disks` (`/`, `/var/lib/dpistack`, `/var/log`; a missing path is left out and paths on one filesystem count once), `interfaces` (`state`, `mac`, `mtu`, `speed_mbps` or `null`, byte, packet, error and drop counters, `virtual` when there is no `device` link, `capture` from `ctl iface list`, left out when that fails, optional `promiscuous` boolean from flags and `offloads` boolean map of gro, lro, gso and tso from ethtool -k for capture devices), `systemd_present`, `docker_socket`, `hostname` (from `/proc/sys/kernel/hostname`, empty when it cannot be read) |
| `GET /api/status` | the components (`ctl status`) + `health.json` |
| `GET /api/version` | the running version and, from the latest GitHub release of the project (checked at most every 6 hours, a failed check again after 15 minutes), `latest`, `update_available`, `release_url`, `check_error`. The version comes from the panel flag `-version`, which `panel_args` fills, so an update that changes the unit restarts the panel with the new number |
| `POST /api/update` | the Update button after the confirmation dialog: refused with 409 unless a newer release exists, otherwise `ctl self-update run --panel-version <running version>` (202); a refusal of the verb is shown as it is said and goes to the audit log as its detail |
| `GET /api/update/job` | the state and the last lines of the update unit (`ctl self-update job`) |
| `POST /api/components/{id}/{start\|stop\|restart}` | through `ctl`; stopping or restarting `panel` needs `?confirm=yes` |
| `POST /api/suricata/reload` | `ctl reload suricata` |
| `GET /api/config` | the list of the names of files that can be edited |
| `GET /api/config/{name}` | `{name, content}` |
| `PUT /api/config/{name}?apply=0\|1` | `ctl config-write`; the answer is `{ok, output}` |
| `POST /api/config/{name}/check` | the same check as at save, but with no write: `ctl config-write --check` |
| `POST /api/config/{name}/revert` | `ctl config-revert` |
| `GET /api/rules/sources` | `{sources:[{name,vendor,summary,license,enabled,custom}], last_update, updating}`: `ctl rules-sources list` and `list --enabled` together |
| `POST /api/rules/sources` | the body `{action:"enable\|disable\|remove", name}` or `{action:"add-url", url}`; the answer is `{ok, output}` |
| `POST /api/rules/update` | `ctl rules-update`; the answer is `{ok, output, last_update}`, on a failure 500 with `{error, output}` |
| `GET /api/rules/stats` | `ctl rules-stats --json`, passed on as it is; permission `view` |
| `GET /api/rules/history` | `ctl rules-history --json`; permission `view` |
| `GET /api/rules/describe?sids=1,2,3` | `ctl rules-describe`; up to 20 numbers, each checked before ctl; permission `view` |
| `GET /api/rules/find?class=&source=&state=&q=` | `ctl rules-find`; at least one filter, each checked before ctl (400); permission `view` |
| `GET /api/rules/facets` | `ctl rules-facets`; permission `view` |
| `POST /api/rules/local/check` | the body is the candidate `local.rules` as text (1 MiB, 413 above); `ctl rules-local check`; permission `rules.edit`; writes nothing |
| `GET /api/config/{name}/history` and `/history/{id}` | `ctl config-history`; permission `configs.edit`; an id that is not `YYYYMMDDTHHMMSSZ` is 400, a version that is not there is 409 |
| `GET /api/rules/search?q=` | `{results:[{sid,msg}], truncated}`, up to 50 rules: `ctl rules-search` |
| `POST /api/rules/groups/{group}/{enable\|disable\|drop\|alert}` | `ctl rules-group` |
| `POST /api/rules/sid/{sid}/{enable\|disable\|drop\|alert}` | `ctl rules-sid` |
| `POST /api/exceptions` and `POST /api/exceptions/preview` for behaviour | optional string behaviour with sid 0 for panel suppressions only. Same permissions and expiry as other panel rules, D504 |
| `GET /api/exceptions` | `ctl exceptions list --json`; permission `view`; the answer is `{default_days,today,entries:[...]}` of 4.5 |
| `POST /api/exceptions` | `rules.edit`. Fields kind, sid, track, ip, count, seconds, days, never, note and optional scope, dest, replace, pause. The signed in user supplies the author. See D478. |
| `POST /api/exceptions/remove` | `ctl exceptions remove <id>`; permission `rules.edit`; body `{id}` (the id holds `:` and `/`, so it travels in the body) |
| `GET /api/ips/{block\|allow}` | `ctl ips block\|allow list --json`; permission `view`; `{kind, entries: [{address, sid, added, expires, by, note}]}` (task 58) |
| `POST /api/ips/{block\|allow}` | `ctl ips block\|allow add`; permission `rules.edit`; body `{address, days?, note?}`, `by` is the signed-in user; 400 for a value the verb refuses (exit 2 or 5), 422 for a file that does not pass `suricata -T` |
| `POST /api/ips/{block\|allow}/remove` | `ctl ips block\|allow remove`; permission `rules.edit`; body `{what}`: an address or a sid of that list |
| `GET /api/pcap` | view, packet ring status as in 4.5 |
| `POST /api/pcap` | pcap.download (operator and admin presets), audited. JSON flow_id as a decimal string and time as RFC3339. Returns application/vnd.tcpdump.pcap (D501) |
| `POST /api/pcap/analyze` | `ctl pcap analyze FILE --json`; permission `tests.run`; the body is the capture itself (`application/octet-stream`), written to a 0600 temp file and deleted after the run; 415 for another type, 400 for an empty or interrupted upload and for the verb's refusals (exit 5), 413 over 512 MiB, 409 while another analysis runs; the read and write deadlines are widened for it (15 min, and the run's 11 min); behind nginx a `location =` for the path allows 512 MiB, no buffering and 900 s |
| `GET /api/history/report?kind=daily\|weekly&date=YYYY-MM-DD` | `ctl report KIND [--date D] --json`; permission `view`; kind defaults to `daily`, date to today; 400 for another kind, a date that is not `YYYY-MM-DD` or a query that does not parse |
| `GET /api/history/devices` | `ctl devices --json`; permission `view`; a JSON array of `{ip, first, last}` |
| `GET /api/logs/{id}?lines=N` | the last lines |
| `GET /api/logs/{id}/stream` | SSE, a live tail (at most 4 streams at once) |
| `GET /api/diagnose/{id}` | why a part does not run: `{id, text}`, the text of `dpistack diagnose <id>` (state, exit status, last log lines); the permission of the logs (task 73, 18.89) |
| `GET /api/eve?type=&q=&since=&limit=` | `{available, reason?, file_present, types, events:[{id,type,time,event}]}`, newest first; `limit` 1-500 (50 by default), `since` in RFC 3339; with `EVE_FILE=no` `available` is false with a reason |
| `GET /api/flow-store` | view, returns `{max_hours,max_bytes,free_bytes,rows,bytes,first?,last?,days_left,days:[{date,rows,bytes}]}` or `{available:false}` |
| `GET /api/network` | view, optional RFC3339 from and to, defaults to the preceding 24 hours (D497) |
| `PUT /api/network/tags` | assets.edit for analyst, operator and admin. JSON Address and Tags, empty array clears tags |
| `GET /api/network/monitors`, `GET /api/network/devices` | view, configured targets and bounded results |
| `PUT /api/network/monitors`, `PUT /api/network/devices`, `DELETE /api/network/monitors`, `DELETE /api/network/devices` | admin session, audited. See D498. |
| `GET /api/flow-store/traffic` | view, retained traffic report (D496) |
| `GET /api/flow-store/events` | view, accepts `from,to,type,q,src,dst,ip,port,app,sni,domain,sid,sev,country,host,suppressed,flow_id,category,raw,limit,cursor`, returns the event list shape above plus `next_cursor` and optionally `events[].raw` (18.117–18.118) |
| `GET /api/eve/stream?type=` | SSE: only the events that came after the connection and only of the chosen type; `data` is one object like in `events` above |
| `GET /api/metrics?range=Nh` | `{range, start, step, series, groups}` with the six series pps, drops, cpu, rss, eve_size and disk and the grouped readings of D484. Each has `{unit, available, reason?, values}` on the same grid. Whole hours 1 to 24, default 1h, otherwise 400 |
| `POST /api/tests/{which}` | a run, the answer is an array `[{name,status,detail,duration_ms}]` like `ctl test --json`; a failed test is a result (200), not an error; a second run while one runs is 409 |
| `GET /api/tests/history` | view, latest results first, D482 |
| `GET /api/tests/custom`, `POST /api/tests/custom`, `POST /api/tests/once`, `DELETE /api/tests/custom/{id}` | operator or admin with tests.run, D482 |
| `GET /api/tests/last` | `{results:[{name,status,detail,duration_ms,timestamp}], running}`: the last result of each test from `tests-last.json`; no file or a damaged one is an empty list |
| `GET /api/alerts?limit=&check=` | `{alerts:[{ts,check,from,to,detail}], checks, file_present}`: the lines of `events.jsonl`, newest first; `limit` 1-500 (100 by default), `check` filters by check, `checks` is the list of checks for the menu |
| `GET /api/iface` | `{ifaces:[name]}`: `ctl iface list` |
| `POST /api/iface/{add\|remove}` | the body `{name}`, `ctl iface`; the answer is `{ok, output, ifaces}` |
| `GET /api/mode`, `POST /api/mode` (the body `{mode, acknowledged, confirm_timeout}`), `POST /api/mode/confirm` | the IDS/IPS mode |
| `GET /api/rules/keywords` (view) | Installed Suricata `version` and `keywords` with `name`, `description` and `documentation` (D470). |
| `GET /api/ips` (view), `POST /api/ips/test` (optional `sids` and `pcap`, or a draft `rule` string with optional `pcap` and additional permission `rules.edit`; the permission `tests.run`; one test at a time, 409 otherwise) | the IPS page: the JSON of `ips status` and of `ips test`, unchanged (18.42) |
| `GET /api/alert-center/deliveries` (view) | `deliveries` array with `ts,channel,event,result,summary,reason`. |
| `POST /api/alert-center/test` (settings.edit and tests.run) | `{channel}`. One of log, tg, mail, syslog or webhook. |
| `GET /api/behaviour` | view. Returns available and geo booleans and checks with name, enabled, count (24 hours), latest (UTC), detail and key. Empty strings for no finding. See D503. |
| `GET /api/alert-center` (optional `range` and fields under D475, POST also accepts action `note`, optional numeric `count_7d` and `hours_covered` on indexed alerts, D472; view; filters `state`, `source`, `severity`), `GET /api/alert-center/history` (view; `limit` 1 to 500), `POST /api/alert-center` (the permission `events.ack`; the body `{action, key, for?, note?}`, `action` is `ack`, `snooze`, `resolve` or `reopen`, `for` only with `snooze`) | the Alert Center: the JSON of `alerts list`, of `alerts history` and the answer `{ok:true}` of a decision, which runs the verb with `--by` the panel user; a query that does not parse or a bad value is 400 before the verb; `GET /api/alerts` (the feed of status changes) is unchanged (18.43) |
| `GET /api/security/sessions[?all=1]`, `DELETE /api/security/sessions/{handle}`, `POST /api/security/sessions/revoke-others` (all `view`, a session only), `POST /api/security/sessions/revoke-all` (`users.manage`, a session only) | the sessions of the signed in user, `{sessions:[{handle,user,created,expires,ip,user_agent,current}]}` (`all=1` lists everyone's and needs `users.manage`); a handle is 16 hex digits, the first 8 bytes of the SHA-256 of the session id, so the page can name a session without having its id; `DELETE` ends one of one's own (404 for another user's), `revoke-others` ends the others of the same user and answers `{ended:N}`, `revoke-all` ends every session of everyone including this one and clears the cookies (18.45) |
| `GET /api/security/tokens[?all=1]`, `POST /api/security/tokens`, `DELETE /api/security/tokens/{id}` (all `view`, a session only) | one's own tokens, `{tokens:[{id,name,user,scope,created,expires,expired,last_used?}]}`, never the hash (`all=1` needs `users.manage`; `last_used` is since the panel started, because the panel writes no file); `POST` takes `{name,scope,days}`, checks them (400) and runs `tokens create` for the signed in user, and answers `{id,token,expires}` with `Cache-Control: no-store`, the only time the secret exists outside the script that gets it; `DELETE` ends one's own token, or any for `users.manage`, and an unknown one and another user's both answer 404 |
| `GET /api/security/logins[?user=NAME\|all=1][&limit=N]` (`view` for one's own; another user's or everyone's needs `audit.view`), `GET /api/security/check` (`audit.view`) | the sign ins from the audit log, `{logins:[{ts,user,ip,result}]}` newest first, `result` is `ok`, `denied` (wrong user or password) or `error` (too many tries), `limit` 1 to 200 and 50 by default; the JSON of `security check` unchanged (18.45) |
| `GET /api/settings`, `POST /api/settings/check`, `POST /api/settings/apply`, `GET /api/settings/job`, `PUT /api/settings/secret/{key}` | every setting and the secrets (the schema comes from `dpistack settings list --json`) |
| `GET /api/settings/profiles` (view), `GET /api/settings/profiles/{name}` (view), `PUT /api/settings/profiles/{name}` (the permission `settings.edit`; the body `{values:{K:V}}` of the other settings routes), `DELETE /api/settings/profiles/{name}` (`settings.edit`) | the profiles: the JSON of `settings profile list` and `show`, `{ok:true}` for a save or a delete, which run the verb with `--by` the panel user and the pairs on stdin; a name that is not 1 to 32 of `a-z 0-9 - _`, a key or a value of the wrong shape is 400 before the verb; there is no route that applies a profile, the screen loads its values into the staged change (18.44) |
| `GET /metrics` | the Prometheus export (section 4.9) |

The panel answers 403 if the IP of the client is outside every network of `LAN_CIDR` (with the `lan` policy) or outside loopback (the `localhost` policy). With `nginx` it trusts `X-Forwarded-For` only from `127.0.0.1`.

### 4.9 The metrics export `GET /metrics`

The Prometheus text exposition format 0.0.4, `Content-Type: text/plain; version=0.0.4; charset=utf-8`. Access: the header `Authorization: Bearer <METRICS_TOKEN>` (the word `Bearer` is case-insensitive; a token without it is not accepted), no session is needed. The IP restriction of 4.8 applies. With `METRICS_EXPORT=no` the answer is 404, without a token or with a wrong one 401.

| metric | type | labels | source |
| --- | --- | --- | --- |
| `dpistack_component_up` | gauge | `component` | `health.json`, `<id>.process`: 1 with `active`, otherwise 0 |
| `dpistack_check_status` | gauge | `check` | `health.json`: `ok`=0, `warn`=1, `crit`=2; `na` is not printed |
| `dpistack_suricata_kernel_packets_total` | counter |  | `stats.capture.kernel_packets` |
| `dpistack_suricata_kernel_drops_total` | counter |  | `stats.capture.kernel_drops` |
| `dpistack_suricata_drop_ratio` | gauge |  | the share 0..1 over the last `stats` interval, see 4.7 |
| `dpistack_suricata_uptime_seconds` | gauge |  | `stats.uptime` |
| `dpistack_eve_events_total` | counter | `event_type` | the events read by the panel since its start |
| `dpistack_eve_size_bytes` | gauge |  | the size of `eve.json` |
| `dpistack_eve_last_event_age_seconds` | gauge |  | the age of the last event |
| `dpistack_disk_free_ratio` | gauge | `path` | `statfs` on the data directories (the Suricata log, the EveBox data, the metrics backend data) |
| `dpistack_rules_age_seconds` | gauge |  | the age of `suricata.rules` |
| `dpistack_test_status` | gauge | `test` | the last result: 1 `pass`, 0 `fail`; `skip` is not printed |
| `dpistack_test_timestamp_seconds` | gauge | `test` | the time of the last run |
| `dpistack_panel_rss_bytes` | gauge |  | the RSS of the panel |

The metrics `eve` and `suricata_*` are not printed with `EVE_FILE=no` or without `stats` in `EVE_TYPES`.

---

### 4.10 Runtimes: what can run in Docker and how the parts find each other (v41)

Every part that has an image can run as a container (`<PART>_RUNTIME=docker`) or natively, in any combination. Containers use `network_mode: host`, so a native part and a container reach each other on the same host addresses (`127.0.0.1` or the bind address of `ACCESS_MODE`); there is no second set of addresses to keep in step. Files are shared by bind mounts of the same host paths (`/var/log/suricata`, `/var/run/suricata`, the rules and the config directories).

| Part | Docker | Why / how |
|---|---|---|
| `suricata` | yes | image `jasonish/suricata`; no nDPI plugin in the image, no IPS (`mode ips` needs a native Suricata) |
| `ndpi` | no | a plugin built into a native Suricata |
| `rules` | follows `suricata` | `suricata-update` runs on the host or inside the Suricata container |
| `evebox` | yes | image `jasonish/evebox` |
| `ntopng` | yes | image `ntop/ntopng` |
| `redis` | follows `ntopng` | the store of ntopng, always in the same runtime as ntopng |
| `victoriametrics`, `prometheus` | yes | only the selected backend |
| `node_exporter`, `grafana` | yes | images `prom/node-exporter`, `grafana/grafana-oss` |
| `panel` | yes | an image built on the host; privileged, `pid: host`, reaches `dpistack` through `nsenter` |
| `watch` | no | a systemd timer that calls the `dpistack` of the host |
| `nginx` | no | a host package, only with `ACCESS_MODE=nginx` |
| `firewall` | no | rules of the host kernel; they guard host-network containers too |
| `installer` | no | `install.sh` and `dpistack` are host scripts |

The links between the parts and what is checked on each: `suricata` to `evebox` and to `panel` (the file `eve.json` is readable), `redis` to `ntopng` (`127.0.0.1:6379` accepts a connection), `panel` and `node_exporter` to the metrics backend (the scrape target accepts a connection; with nginx the panel is on `PANEL_PORT+10000`), the metrics backend to `grafana` (the data source accepts a connection).

`dpistack runtime [--json]` (read only, open to the panel) prints the table above with the runtime of every part now, the flag `mixed` (some parts are containers and some are native) and the list of links `{from, to, what, endpoint, ok}`; `ok` is `true` or `false` when both ends run and `null` when one does not. A refusal of an impossible combination stays where it is (the config check, `preflight` and `mode ips`: nDPI with a Suricata container, IPS with a Suricata container) and names the reason.

## 5. The installer: rules and scenarios

A **step** is a pair of functions `step_<name>_check` (code 0 if the state already matches the config) and `step_<name>_apply`, plus `step_<name>_plan` (one line for dry-run). The order of the steps: `preflight`, `selfinstall`, `ndpi`, `suricata`, `rules`, `redis`, `ntopng`, `evebox`, `metrics`, `nodeexp`, `grafana`, `access`, `panel`, `watch`, `verify`.

The `selfinstall` step copies `install.sh`, `lib/*.sh` and `templates/*` into `/usr/local/lib/dpistack/installer/` and puts the executable `install.sh` of that copy at `/usr/local/sbin/dpistack`. After this step the `dpistack` command works without the original clone or archive of the repository (section 5.2). It is idempotent by the hash of the copied files, like the other steps (5.4). It also deletes a leftover link `/usr/local/sbin/dpistack-ctl` of an earlier version.

### 5.0 The installer menu: general rules

**Input checks (v0.49.0, 18.55).** The menu and `settings check|set` hold a typed value to its meaning (`schema_validate_entry`), a saved file is held only to the shape and to the addresses (`schema_validate_one`, `schema_address_problem`), because a file written by an older version must still load (R210). A busy port is looked for before the first screen and right after a port key or `ACCESS_MODE` is typed in the guided setup or in a section, with the same question the install asks (`preflight_resolve_ports_interactive`; the preflight stays the last check). The guided setup does not ask `EVE_REDIS`, and asks `EVE_MAX_SIZE_MB` only when `EVE_ROTATE=size`.

**Review of v0.48.0 (18.54).** The install screen counts the missing panel password as a problem (`Problems (1): the panel password is not set (item 10)`), says the next step in one line, lists all problems with `e`, has a help of its own (`?`) and prints the "under development" note once per run instead of on every redraw. A section prints one hint under each key (the English text of the Settings screen, kept in `lib/key_hints.sh`), marks a key the other settings switch off with "(not used with the current settings)" (the same table the guided setup uses), says `show advanced (N more)`, and explains only the markers that are on the screen. A wrong answer says what to type (`unclear choice: X (type a number or a letter from the list, ? for help)`; the first words stay, tests match them). On the reconfigure screen `0` is Back when it has a Back, as in the sections.

- The menu is opened by the commands `install` and `reconfigure`, and by the binary `dpistack` with no arguments, when there is a terminal and `-y` is not given. The implementation is pure Bash in `lib/menu.sh`: no `dialog`, `whiptail`, ncurses and no cursor sequences. The screen is printed anew after every action, so the menu works over SSH and `tmux` and stays in the history of the terminal.
- Input is read from stdin, and from `/dev/tty` when run through `curl | bash`. The variable `DPISTACK_INPUT=<file>` replaces the source (this is how the tests work). No terminal, no `DPISTACK_INPUT` and no `-y`: code 2 and a hint about `-y`.
- Colors are on only on a terminal and without `NO_COLOR` and `--no-color`.
- **A question only where something is lost or hard to undo (v0.26.1, replaces "every action asks first" of v0.25.0; policy in 18.29).** Asked: `Install?`/Apply with the summary and the diff, `q` with unapplied edits, `r` (discard edits), overwriting an existing file on save (`[y/N]`), upgrade of packages, uninstall (the word `remove`), the first question of a fresh install (guided setup or not) and the continue-the-draft question. Not asked: setting or resetting a key and switching a part (they are edits of a draft until Apply, with `d` for the diff and `r` to drop them), what was just typed (a value, the panel password repeated twice), check, plan, load from a file, the check tests, opening the password screen, entering and leaving a group of the guided setup (`s` skips a group, `x` leaves and keeps the answers). `[Y/n, 0 = cancel]` is the form of a question (`[y/N]` for the risky ones); `-y` asks nothing, as before.
- **Every screen has an exit (v0.25.0).** `0` or an empty input goes back from a section, a key editor (`cancel` too), the component screen and the file prompts; `!cancel` leaves the panel password prompt; `q` quits from every list screen.
- **Choose components (`m`).** One screen with a `[x]`/`[ ]` line for Suricata, the nDPI plugin, the rules, EveBox, ntopng with Redis, the panel, the watchdog, Grafana and node_exporter, plus the metrics storage. A number switches a part after a confirmation. Switching Suricata off switches nDPI and the rules off, nDPI and the rules cannot be switched on while Suricata is off. The note says that anything already installed stays (`uninstall` removes it).
- **Guided setup (`w`).** Asks the components screen first, then every key of every group, advanced keys included, except the keys of a part that is switched off or of a mode that is not chosen (`IPS_*` without `ips`, `NGINX_*` without `nginx`, `ALERT_TG_*` without the `tg` channel and so on; the table is `menu_key_skipped` in `lib/menu.sh`). Per question: Enter keeps, `-` resets, `s` skips the group, `x` leaves (with a confirmation, the answers so far stay), `?` helps; a typed value is confirmed. On a fresh `install` it is offered first (`Run the guided setup first?`), `n` goes to the main menu.
- Navigation: an item is chosen by a number or a letter; `0` or an empty input goes one level up; `?` shows the help of the screen; `q` quits.
- The screen of a config section: the keys as a list `N) KEY = value`. Markers: `*` the value differs from the default, `~` (only in "Configure" of an existing install) differs from the applied one, `!` the key has an error. The item `a` turns the display of advanced keys on and off (with `--advanced` they are visible at once).
- Editing a key: the number of the key, then a question with the hint, the options and the default. A key with fixed options is chosen by a number from the list, the others are typed as text. Enter keeps the value, `-` resets to the default, `?` shows the hint. The value is checked against the schema at once: a wrong one is refused with the list of the allowed ones, the previous one stays.
- The screen of the config sections always shows the summary of problems (the schema and the cross checks of 4.3) and does not let you choose "Install" or "Apply" while they exist.
- Secrets are typed without echo. In the screens, the summary and the diff they are shown as `set` or `not set`.
- Edits are saved into `/etc/dpistack/dpistack.conf.draft` (0600 root) after every change. Secrets are not written into the draft. A broken session does not lose the input: at the next start the menu offers to continue the draft. `dpistack.conf` changes only on apply.
- `q` with unapplied edits asks for a confirmation. `Ctrl+C` ends the work, changing nothing in the system and leaving no partly written files (`trap`, temporary files are removed).
- The keys of the basic level: `SURICATA_RUNTIME`, `EVEBOX_RUNTIME`, `NTOPNG_RUNTIME`, `SURICATA_SOURCE`, `NDPI_ENABLE`, `IFACES`, `EVE_TYPES`, `ACCESS_MODE`, `BIND_ADDR`, `ALERT_CHANNELS`, `METRICS_BACKEND`, `NODE_EXPORTER_ENABLE`, `GRAFANA_ENABLE`, `PIN_VERSIONS`. The other keys are of the advanced level.

The sections of the config screen (the "group" column is the column of `lib/schema.sh`; every key belongs to exactly one group):

| group | menu item | keys |
| --- | --- | --- |
| `capture` | Capture and mode | `IFACES`, `BPF_FILTER`, `CAPTURE_*`, `NIC_OFFLOADS_OFF`, `FLOW_MEMCAP`, `STREAM_MEMCAP`, `STREAM_REASSEMBLY_MEMCAP`, `HOME_NET`, `SURICATA_MODE`, `IPS_METHOD`, `IPS_NFQ_CHAINS`, `NTOPNG_IFACES` |
| `components` | Components and sources | `SURICATA_RUNTIME`, `EVEBOX_RUNTIME`, `NTOPNG_RUNTIME`, `SURICATA_SOURCE`, `SURICATA_VERSION`, `NDPI_ENABLE`, `NDPI_SOURCE`, `NDPI_VERSION`, `NTOPNG_VERSION`, `EVEBOX_VERSION`, `PIN_VERSIONS`, `PANEL_SOURCE` |
| `eve` | EVE and storage | `EVE_FILE`, `EVE_TYPES`, `EVE_SYSLOG`, `EVE_REDIS`, `EVE_REDIS_MAXLEN`, `EVE_ROTATE`, `EVE_KEEP`, `EVE_MAX_SIZE_MB`, `STATS_INTERVAL_SEC`, `EVEBOX_DB`, `EVEBOX_ES_URL`, `EVEBOX_RETENTION_DAYS` |
| `rules` | Rules | `RULES_SOURCES`, `RULES_URLS`, `RULES_GROUPS`, `RULES_UPDATE`, `RULES_UPDATE_CALENDAR`, `EXCEPTIONS_DEFAULT_DAYS` |
| `access` | Access | `ACCESS_MODE`, `BIND_ADDR`, `LAN_CIDR`, `PANEL_PORT`, `PANEL_RUNTIME`, `NTOPNG_PORT`, `EVEBOX_PORT`, `NGINX_MANAGE`, `NGINX_TLS`, `NGINX_CERT`, `NGINX_KEY`, `FIREWALL_MANAGE` |
| `metrics` | Metrics | `METRICS_EXPORT`, `METRICS_BACKEND`, `METRICS_BACKEND_RUNTIME`, `METRICS_BACKEND_PORT`, `METRICS_RETENTION`, `NODE_EXPORTER_*`, `GRAFANA_*` |
| `watch` | Watch and alerts | `WATCH_ENABLE`, every `WATCH_*`, `ALERT_CHANNELS`, `ALERT_TG_CHAT_ID`, `ALERT_TG_TOKEN`, `ALERT_MAIL_TO`, `ALERT_MAIL_FROM`, `ALERT_SMTP_URL`, `ALERT_WEBHOOK_*`, `ALERT_SYSLOG_*`, `DETECT_NOTIFY*` |
| `tests` | Tests | `TEST_SCHEDULE`, `TEST_KNOWN_ALERT`, `TEST_HTTPS_URL`, `TEST_BT_LIVE`, `TEST_ON_INSTALL` |
| an action | Panel password | not a config key, kept only as a hash |

`METRICS_TOKEN` is generated by the installer and is not edited in the menu.

### 5.1 `install.sh install` / `dpistack install`: what happens

The explicit command `install` (unlike the binary `dpistack` called with no arguments, section 5.2) always leads along the install path described here, even if `dpistack.conf` already exists.

**Start.** A `flock` lock on `/var/lock/dpistack.lock` is taken (a second instance exits with code 1), `install.log` is opened. The installer detects the system: the distribution, the architecture, the presence of `systemd` and Docker. Then:

- if `dpistack.conf` already exists, the screen "Installation found" opens: `1) configure (go to "Configure", section 5.3)`, `2) apply the current config again` (idempotent, no questions), `3) open the control menu (section 5.2)`, `4) quit`. An existing install must not be silently overwritten;
- if there is a draft, `Continue the draft? [Y/n]` is offered;
- otherwise (a fresh install) the main install menu opens.

**The main install menu** (an example, a short summary of values on the right):

```
dpistack 0.24  |  Ubuntu 24.04, amd64  |  systemd: yes  |  docker: no
Install. Config: /etc/dpistack/dpistack.conf (not created)

  1) Quick install
  2) Capture and mode              IDS, enp2s0
  3) Components and sources        Suricata: source, with the nDPI plugin: yes
  4) EVE and storage               6 types, rotation daily
  5) Rules                         ET Open, weekly
  6) Access                        localhost
  7) Metrics                       export: yes, backend: none
  8) Watch and alerts              panel, log
  9) Tests                         after install: yes
 10) Panel password                not set

  c) Check the system    p) Plan    s) Save to file    l) Load from file
  i) Install             q) Quit

Problems (1): the panel password is not set
>
```

The items:

- **1, Quick install.** A short survey: the interfaces (the list of those found by `ip -o link` without `lo`, the default-route interface is marked, the choice is by numbers separated by commas), the Suricata source (`source` gives nDPI, `oisf` and `distro` install faster but without the nDPI plugin), the access mode, **the listen address** (the IPv4 addresses of this host from `ip -o -4 addr`, for example `192.168.1.156 on enp2s0`, or `0) auto`; asked unless the mode is `nginx`), **the metrics stack** (a storage `none`/`victoriametrics`/`prometheus`, Grafana yes/no and node_exporter yes/no, each on its own), the panel password. The rest is the default. The install does not start by itself: the menu returns to the main one so the summary can be checked.
- **2-9, sections.** The screen of a section by the rules of 5.0.
- **10, Panel password.** Typed twice without echo, an empty password is refused. The hash is written at the apply stage.
- **m, w.** The component screen and the guided setup of 5.0, also in the reconfigure screen.
- **c, Check the system.** Preflight (5.5) with no changes to the system, the result as a list.
- **p, Plan.** The `check` of every step and a table `needs applying / no changes`. It changes nothing.
- **s, l.** Save the current values into a file and load them from a file. A loaded file is checked against the schema, errors are shown as a list, the loaded values become edits.
- **i, Install.** Starts the sequence below.

**What happens after `i`** (and at once with `-y`, with no menu):

1. **The layers of values.** A later one overrides an earlier one: the defaults from `schema.sh` -> the existing `dpistack.conf` -> `secrets.conf` and the environment variables for secrets -> `--config` -> `--set` -> the edits from the menu.
2. **The config check.** The schema (type, options) and the cross rules of 4.3. All errors are printed as a list, code 2 (in the menu a return to the main menu). For `ACCESS_MODE` other than `localhost`, or a non-loopback `BIND_ADDR`, the warning of section 1 is shown and a confirmation is required.
3. **The summary and the confirmation.** The final config is printed (secrets hidden) and `Install? [y/N]` (with `-y` there is no question). Then `dpistack.conf` (0644) and `secrets.conf` (0600) are written and the draft is removed.
4. **Preflight.** All the checks of 5.5 are run to the end, the errors are printed as a list, code 3. Until this moment no component has been touched. Two things are written before it on purpose: `dpistack.conf` (the answers of a long guided setup must survive a failed check) and the persistent command `dpistack` (the `selfinstall` step runs first, v0.25.2; it depends on no component), so the next run after the fix is `sudo dpistack install`. A failed preflight prints exactly that.
4a0. **Preflight tools.** Preflight itself calls `ss` and `curl`; a minimal image has none, so before it (not in `--dry-run`, only as root) `iproute2 curl ca-certificates` are installed. The existence of an interface is checked through `ip`, and without it through `/sys/class/net`; the default-route interface is read from `/proc/net/route`, so detection works before `iproute2` is installed.
4a. **Preparing packages** (a "choose yourself" decision, v9; `prepare_packages`, does not change the config while everything is there). One `apt-get update` per run before the first install (the steps that add a repository update the index once more themselves). Then the base packages: `ca-certificates curl wget gnupg jq git openssl logrotate iproute2 sudo` (`sudo` is needed by `visudo` for the rule of the panel), on Ubuntu also `software-properties-common` (for `add-apt-repository`); a minimal image contains none of them. Then a check that the chosen source can give the component at all: `SURICATA_SOURCE=distro` without the `suricata` package in the repositories, `SURICATA_SOURCE=oisf` not on Ubuntu (the PPA is for Ubuntu only), `NDPI_SOURCE=pkg` without `libndpi-dev` are replaced by `source` with a message; the new value is written into `dpistack.conf` and the `applied` snapshot, and preflight runs again (the build needs 4 GB). If the component is already installed in any way, the value is not touched. `reconfigure` and `upgrade` also update the index before installing packages (`upgrade` used not to update it and did not notice an `apt-get` error).
5. **The plan.** For every step `check` is called, a table and the `plan` lines are printed. With `--dry-run` the work ends here, code 0, `dpistack.conf` is not written.
6. **Applying** in the order of the steps (including `selfinstall`, see the note at the start of section 5). On the screen there is one line per step: `[3/15] suricata ... done`, `no changes` or `error`; the details are in `install.log`. On every step: `apply`, then `check` again (the postcondition) and the result is written to `state`. Rendered files keep a hash; hand-edited ones are not overwritten without `--force`. A failed step stops the install: the name of the step, the reason and the command to continue `install.sh install --only <step>` are printed. The steps already applied stay, installed packages are not removed, the files changed by the failed step in this run are restored from `backups/`.
7. **Verification.** The `verify` step runs BitTorrent and HTTPS with `TEST_ON_INSTALL=yes`. A failed test does not cancel the install and goes into the report.
8. **The final report.** The addresses by `ACCESS_MODE` and `BIND_ADDR` (the panel, EveBox, ntopng, the metrics backend, Grafana), the result of the tests, where the configs and logs are, the `dpistack` command for further control (section 5.2), the `/metrics` token and a ready `scrape_config` line, the generated panel password (only if it was created, shown once), warnings (the topology, SELinux, a password over HTTP in `lan`, the first Grafana login `admin`/`admin`).

The panel password: in the menu it is typed by hand and without it "Install" is unavailable. With `-y` it is taken from `DPISTACK_PANEL_PASSWORD`, and if the variable is absent a random one (24 characters) is generated and printed once in the report of a real install (with `--dry-run` it is neither generated nor printed). It is stored in plain form nowhere. It is changed by the control menu item "Panel password" (5.2) or by the command `ctl panel-passwd`.

### 5.2 The persistent command `dpistack` and the control menu

**Submenus of the control menu (v0.48.0, 18.54).** The numbers 1 to 7 are unchanged; letters open submenus that call the same verbs a person would type: `s` start, stop, restart and reload (components with their state; a stop and a restart ask first), `r` rules and alerts (update, statistics, history, search, one rule on or off by sid, alerts, exceptions), `m` mode and interfaces (IDS or IPS with the confirm step: after `mode ips --confirm-timeout 120` the menu asks to type `yes` and then runs `mode-confirm`, so a lost connection means no confirmation and the switch rolls back by itself; add or remove an interface), `k` backup (create, list, check; a restore shows the dry run first), `u` users and tokens (passwords are read without echo twice and go on stdin, never in the arguments), `c` checks and addresses (`info`, `health`, `diagnose`, `security check`, `diag`). The header also shows the mode. The submenus have no rule of their own: every refusal comes from the verb.

After the install the system has an executable `/usr/local/sbin/dpistack` (the `selfinstall` step): the same code as `install.sh`, copied together with `lib/` and `templates/` into `/usr/local/lib/dpistack/installer/`, so the command works without the original clone or archive. `dpistack` is meant for a direct run by the administrator as root; the panel and the watchdog call the same program through `sudo -n` and may use only the narrow list of verbs of 4.5.

**What `dpistack` shows with no arguments** depends on the state:

- there is no `dpistack.conf`: the main install menu, section 5.1 (the same path as `install.sh install` on a fresh system);
- there is a `dpistack.conf`: **the control menu**:

```
dpistack 0.24  |  Managing the installed stand
Config: /etc/dpistack/dpistack.conf  |  components: 6 of 6 active  |  health: ok

  1) Configure                     config sections, diff, apply
  2) Component status
  3) Logs
  4) Run tests
  5) Upgrade packages (upgrade)
  6) Uninstall (uninstall)
  7) Panel password

  q) Quit
>
```

The items:

- **1, Configure.** Opens the screen of the config sections with the diff and applying (section 5.3). The same screen is opened by the command `dpistack reconfigure`, bypassing the control menu.
- **2, Component status.** The output of `dpistack status` line by line: the component, the state, whether it is enabled at boot.
- **3, Logs.** The list of components of 4.1, chosen by a number, then `dpistack logs <id> -n 200`; `f` inside the view switches to `--follow` until `Ctrl+C`.
- **4, Run tests.** `dpistack test all --json`, the result line by line as in 10.
- **5, Upgrade packages.** Runs `upgrade` (5.7) with a confirmation if there are unpinned packages to upgrade.
- **6, Uninstall.** Requires typing the word `remove` as a confirmation, then `1) normal removal` or `2) removal with data (--purge)`; an empty input cancels.
- **7, Panel password.** Typed twice without echo, then `ctl panel-passwd`.

Items 2-4 only read the system and need no confirmation. If a verb is unavailable or returned an error, the item shows the reason and returns to the control menu without ending `dpistack` as a whole.

**Non-interactively** the same actions are available as subcommands: `dpistack status`, `dpistack test [bittorrent|https|all]`, `dpistack logs <id> [-n N] [--follow]`. `dpistack upgrade` and `dpistack uninstall [--purge]` are as in 5.7. `dpistack reconfigure` is as in 5.3.

### 5.3 "Configure" (`dpistack reconfigure`): what happens

**The start** is as in 5.1 (the lock, the log, the draft). If there is no `dpistack.conf`, an error with a hint about `install`, code 2. Otherwise the screen of the config sections of the existing install opens. Its items are the same as at the install, but the values are the current ones, not the defaults:

```
dpistack 0.24  |  Configuring an existing installation
Config: /etc/dpistack/dpistack.conf  |  components: 6 of 6 active  |  health: ok

  1) Capture and mode              IDS, enp2s0, enp3s0       ~
  2) Components and sources        Suricata: source, with the nDPI plugin: yes
  3) EVE and storage               6 types, rotation daily
  4) Rules                         ET Open, weekly
  5) Access                        localhost
  6) Metrics                       export: yes, backend: none
  7) Watch and alerts              panel, log
  8) Tests                         after install: yes
  9) Panel password                change

  d) Changes (diff)       a) Apply                r) Discard edits
  0) Back to the control menu      q) Quit

Edits: 1 key (IFACES). Problems: none
>
```

The differences from the install:

- The marker `~` at a section and a key means "differs from the applied one".
- **d, Changes.** Line by line `KEY: old -> new` (secrets: `changed`), the list of the affected steps by the table below and a "light" or "heavy" mark at every change.
- **r, Discard edits.** With a confirmation it drops all unapplied edits and deletes the draft.
- **0, Back.** Available only when the screen is opened from the control menu (not with a direct `dpistack reconfigure`); without edits it leaves at once, with edits it acts like `q`.
- **There is no quick install.** The panel password is changed by a separate item (without echo, twice); at the apply stage `ctl panel-passwd` is called.

The component status and running tests are not duplicated on this screen: they are in the control menu (5.2).

**What happens after `a`** (and at once with `-y --set ...` through `dpistack reconfigure`, with no menu):

1. **The diff.** `config.sh` compares the applied config (`old`) with the new set and gives the list of changed keys. No changes: `no changes`, code 0.
2. **Finding the steps.** Every key of the schema knows its steps (the table below). The changed keys give the set of steps to apply, the others are skipped by `check`.
3. **Classification.** The changes are split into light (rendering files again and a restart) and heavy (packages, a build, a runtime change, a version, pinning). For the heavy ones it is shown what will be reinstalled or rebuilt, and `Continue? [y/N]` is asked (with `-y` `--force` is needed).
4. **The summary and the confirmation** with the diff of keys and the list of steps. `--dry-run` prints the plan and exits.
5. **Applying.** The new config is written to `dpistack.conf.new`, the steps work with it. Every affected file is rendered with a backup, then checked (`suricata -T` for Suricata and the rules), then the component is restarted or reloads its config. A failed check keeps the previous file and the previous `dpistack.conf`, prints the output of the check, code 1; the screen stays open with the edits so they can be fixed. Success atomically renames `dpistack.conf.new` to `dpistack.conf`, updates `state`, deletes the draft.
6. **The report** with what changed and the warnings. The tests are not run automatically (the item "Run tests" of the control menu or `--only verify`).

From the panel and `ctl` a change of the config goes the same way, but with no menu, no questions and no heavy changes (`ctl reconfigure`, section 4.5; `settings set --apply-heavy` runs a heavy one as a separate job).

The keys and the affected steps:

| key group | steps | type |
| --- | --- | --- |
| `IFACES`, `BPF_FILTER`, `CAPTURE_*`, `NIC_OFFLOADS_OFF`, `FLOW_MEMCAP`, `STREAM_MEMCAP`, `STREAM_REASSEMBLY_MEMCAP`, `HOME_NET`, `SURICATA_MODE`, `IPS_*`, `EVE_*`, `STATS_INTERVAL_SEC` | `suricata` (rendering, restart), `ntopng` for `IFACES`, `watch` for `EVE_*` and `STATS_*` | light |
| `RULES_*` | `rules` | light |
| `NTOPNG_IFACES`, `NTOPNG_PORT`, `EVEBOX_PORT`, `EVEBOX_RETENTION_DAYS`, `EVEBOX_ES_URL` | `ntopng` or `evebox`, `access` | light |
| `ACCESS_MODE`, `BIND_ADDR`, `LAN_CIDR`, `PANEL_PORT`, `NGINX_*`, `FIREWALL_MANAGE` | `access`, `panel`; `BIND_ADDR` and `ACCESS_MODE` also `evebox`, `ntopng`, `metrics`, `nodeexp`, `grafana` | light |
| `WATCH_*`, `ALERT_*` | `watch` | light |
| `METRICS_EXPORT`, `METRICS_RETENTION`, `METRICS_BACKEND_PORT` | `metrics`, `panel` (and `grafana` for the port) | light |
| `NODE_EXPORTER_PORT`, `GRAFANA_PORT` | `nodeexp` and `metrics`, `grafana` | light |
| `METRICS_BACKEND`, `METRICS_BACKEND_RUNTIME` | `metrics` (and `grafana` for the backend) | heavy |
| `NODE_EXPORTER_ENABLE`, `NODE_EXPORTER_RUNTIME`, `GRAFANA_ENABLE`, `GRAFANA_RUNTIME` | `nodeexp` (and `metrics`), `grafana` | heavy |
| `TEST_*` | `verify` | light |
| `*_RUNTIME`, `*_SOURCE`, `*_VERSION`, `NDPI_*`, `PIN_VERSIONS`, `EVEBOX_DB`, `PANEL_SOURCE` | the step of the component | heavy |

### 5.4 Idempotence

- A repeated run with the same config changes nothing: every step prints `no changes`, code 0. It is checked by a bats test on stubs.
- A rendered file keeps the hash of the last render in `state`. No file: render. The hash matches and the input changed: render. The file was changed by hand (also through the panel): it stays and the installer prints a notice. `--force` makes a backup in `backups/` and overwrites. This rule applies to the re-rendering at `iface add|remove` and `reconfigure` too.
- Packages are installed only if they are missing or their version differs from the pinned one.
- The `selfinstall` step copies files only if their hash in `/usr/local/lib/dpistack/installer/` differs from the hash in the source (an update of the version of the bundle).
- The installer never flushes or recreates other people's iptables/nft chains. Its own rules live in a separate chain `DPISTACK` (or, without `iptables`, in the `nft` table `inet dpistack`) that the unit `dpistack-fw.service` restores at every boot.

### 5.5 Preflight

Root, Bash 4.4+, a distribution and an architecture from the supported ones, `systemd` (for native), Docker with `compose` (if some component uses `docker`), the interfaces of `IFACES` exist (`ip link`), `BIND_ADDR` is an address of this host (outside `nginx`), free space (at least 4 GB with `SURICATA_SOURCE=source`, otherwise 1 GB), the needed hosts are reachable with `curl`, the ports of 4.3 are free (`ss -ltn`), the SELinux mode (only to report). A failure gives code 3 and the whole list of the reasons, not the first one. A busy port in the menu is a warning with the name of the process that holds it and the nearest free port (Enter takes it, the user can type another one); without a terminal the install stops with code 3 and the message names a free port.

**The dnf family (v10).** `pkg_update_once` does `dnf makecache`; the base packages are installed only for the missing commands (on RHEL 9 `curl` conflicts with `curl-minimal`): `curl wget gnupg2 jq git openssl logrotate iproute sudo ca-certificates`. Rocky, AlmaLinux and CentOS get `epel-release` and the `crb` repository (version 8: `powertools`); Fedora and Amazon Linux get nothing; RHEL asks to turn on EPEL and CodeReady Builder by hand. Names: `ndpi-devel`, `redis` and `redis.service`; package versions through `rpm -q`, pinning through `dnf versionlock`, the update `dnf upgrade`. ntopng: the repository `packages.ntop.org/centos-stable/ntop.repo` for the RHEL clones (by the documentation of ntop.org), for Fedora and Amazon Linux there is none, there the package comes from the distribution or the step is skipped. EveBox: the URL of the rpm repository is not confirmed, so it is not guessed: the step stops with a hint `--skip evebox` or installing the package by hand. The firewall: `ufw` where there is one, otherwise `firewalld` (rich rules and `--reload`); with SELinux Enforcing and `ACCESS_MODE=nginx` `httpd_can_network_connect` is turned on. On dnf the preflight writes a warning and does not refuse.

**Platforms and stable versions (v11).** `os_support_level` parses `/etc/os-release`: `supported`, `unverified` (a warning in the log) or `unsupported` (the reason in `preflight`, code 3). Stable sources are taken, development builds are not used anywhere by default: Suricata from the last tested release of the 8.0 series (`SURICATA_STABLE_REF`, now `suricata-8.0.8`; the MSRV of Rust is 1.75, so the stock `rustc` of Ubuntu 24.04 is enough), nDPI 4.14, ntop.org from `apt-stable` for the Debian family (for Ubuntu `apt-stable/<version>`, for Debian `apt-stable/<release name>`, the file `apt-ntop-stable.deb`) and `centos-stable` for the RHEL family, EveBox from the `stable` channel. The `apt` channel of ntop.org (nightly builds of `master`) is not used and there is no quiet fall back to it: no stable package means the step stops with an error. On Debian ntop.org requires the `contrib` component: `apt_enable_component` adds it to the lines and blocks of `deb`, `deb-src` and `*.sources` (deb822) only for `debian.org` hosts, once, with a copy in the backup directory. A change of the Suricata release tag in an already built tree leads to `git clean -fdx` and a rebuild. The RHEL family: `SURICATA_SOURCE=oisf` turns on the COPR `@oisf/suricata-8.0`, the package is started by a unit with the options from `/etc/sysconfig/suricata` (`--af-packet --user suricata`, the interfaces are taken from `suricata.yaml`), RHEL gets EPEL from the Fedora project and CodeReady Builder through `subscription-manager` (without a subscription a message, the install of packages goes on). Where Suricata cannot be built (no Rust 1.75), `install` takes the package: from the distribution on the Debian family, from the COPR on the RHEL family, and nDPI is turned off. `preflight` checks the availability of the repositories that the chosen steps will need (the OISF PPA or COPR, ntop.org, EveBox) and honors `--skip` and `--only`. `uninstall --purge` removes the system user of the panel.

**The RHEL clones from 8 (v12).** Rocky Linux and AlmaLinux 8, 9 and 10 are supported by one code: on 8 `powertools` is turned on instead of `crb`. Rust for a build on EL8 comes from modular packages that `dnf repoquery` may not show; then `install` takes the OISF COPR package (the 8.0 series is built for EPEL 8 too) and nDPI is turned off.

**Building from source (v9).** Before building Suricata and nDPI the dependencies are installed: `build-essential git autoconf automake libtool pkg-config make libpcap-dev`, for Suricata also `libpcre2-dev libyaml-dev libjansson-dev libmagic-dev zlib1g-dev libcap-ng-dev libnet1-dev liblz4-dev python3-yaml cargo rustc` and `cbindgen` if it is in the repository (the names were checked on Ubuntu 24.04). Building Suricata from git needs Rust 1.85. If `rustc` is older, `rustc-1.N` and `cargo-1.N` with the smallest `N` not below 85 are installed (on Ubuntu 22.04 and 24.04 they lie next to `rustc` 1.75) and passed to `configure` through `RUSTC` and `CARGO`, as OISF describes. If there are no such packages (Debian 12: `rustc` 1.63) and `SURICATA_VERSION` is not set, `install` switches, before the build, to the Suricata package of the distribution and turns nDPI off: the plugin exists only in a build from source. A pinned `SURICATA_VERSION` is not touched, and `configure` will stop at the Rust check. This adds no new keys to `dpistack.conf`. `configure` gets `--libdir=/usr/lib`, otherwise the nDPI plugin lies in `/usr/local/lib/suricata`, while `suricata.yaml` and all the code look for it in `/usr/lib/suricata`; after `make install` `make install-conf` runs, which installs `classification.config`, `reference.config` and `threshold.config` and does not overwrite an existing `suricata.yaml`. The build of Suricata from source uses a stable tag by default, `master` only with an explicit `SURICATA_VERSION=master`. The pinned `NDPI_VERSION` and `SURICATA_VERSION` are compared with the state as commits (`git rev-parse <ref>^{commit}`), not as text.

### 5.6 Modes and secrets

- The non-interactive mode: values from `--config`, then `--set`, then the defaults. Secrets only from `secrets.conf` or environment variables. A prompt for input in this mode is an error.
- `--dry-run`: `run` prints `+ command` and does not execute. Nothing is written to `state`, `dpistack.conf`, `panel.auth` and the install log, the panel password is neither generated nor printed, `argon2` is not installed (R81: a password generated in a trial run would be shown but not saved, and the real run would create another one). Reading the system is allowed.
- Secrets do not get into `dpistack.conf`, the install log and the output of `--dry-run`. `set -x` in the scripts is forbidden.

### 5.7 Upgrade and uninstall

`upgrade` honors `PIN_VERSIONS` and does not touch the pinned ones without `--set`. `uninstall` stops and disables the units, removes the units and binaries of the bundle (including `/usr/local/sbin/dpistack` and `/usr/local/lib/dpistack/installer/`, and the node_exporter and Grafana it installed), keeps the data and configs of Suricata, EveBox, ntopng and the metrics backend. `uninstall --purge` removes those too, after a confirmation (in the non-interactive mode the flag itself is the confirmation; in the control menu it is the word `remove`, section 5.2).

**What `uninstall` removes (v0.26.0), and what it never does.** Always: the units, binaries, the persistent command and installer copy, the sudoers file, the nginx snippet, the firewall rules dpistack added, `metrics.token`, the Grafana ini and provisioning, `dpistack.conf` and the state, and, for the docker runtime, the whole compose project (`docker compose -p <project> down --remove-orphans`: only the containers of that project) with its compose file and the panel images dpistack built (`dpistack-panel:*`). With `--purge` also: the EveBox and Grafana data, the logs, the apt/dnf repository files dpistack added, the nDPI plugin and the build trees (`make uninstall` of each, so only what that build installed), and the pulled images of the stack (`docker image rm`, which refuses an image another container still uses, so a shared image stays). Never: packages (`apt`/`dnf` remove), Docker itself, a container, image, volume or network that is not dpistack's, `docker system prune` or any blanket cleanup, and any file outside the paths above. The log directory is removed last because every step writes to it. The menu offers it twice: the first screen of an existing installation ("4) Uninstall") and the control menu (item 6); both ask for the word `remove`.

---

## 6. Suricata and nDPI: integration rules

- **Capture:** `af-packet`, a block per interface of `IFACES`, `cluster-type: cluster_flow`, `defrag: yes`, `cluster-id` is unique for an interface. `BPF_FILTER` is substituted if set. The tuning keys of task 59 add `threads`, `tpacket-v3`, `ring-size` and `block-size` to every block when they are not at their defaults, and `FLOW_MEMCAP`, `STREAM_MEMCAP`, `STREAM_REASSEMBLY_MEMCAP` and `CAPTURE_CPUS` fill the placeholders of `flow`, `stream`, `stream.reassembly` and `threading`.
- **nDPI:** with `NDPI_ENABLE=yes` the `ndpi.so` from the plugin directory of the installed Suricata is added to `plugins:`. Rules that use `ndpi-protocol` and `ndpi-risk` must start with `requires: keyword ndpi-protocol` (and/or `ndpi-risk`), so that a Suricata without the plugin skips them instead of failing.
- **Building from source:** `./configure --enable-ndpi --with-ndpi=<prefix>`. The version of nDPI is set by the requirement of the chosen version of Suricata. An incompatibility is caught at `configure` and printed as it is, there are no workarounds. After the build the installer checks for `ndpi.so` and `suricata --build-info`.
- **The unit** with `source` is rendered from `templates/`, with packages the distribution one is used and complemented with a drop-in file.
- **The config:** `suricata.yaml` is rendered fully from the template, matches the series of the built or installed Suricata (`suricata-version`) and is checked with `suricata -T` before it is written. One template serves IDS and IPS (assumption A5).
- **IDS to IPS:** switching with the `mode` command turns on `afpacket` copy-mode or the NFQUEUE rules in the `DPISTACK` chain, restarts Suricata and starts a rollback timer. Without `mode-confirm` in the given time the mode goes back to `ids`. Rules with the `drop` action come from `drop.conf`. The NFQUEUE rules are set with the flag `--queue-bypass`, so that a failure of Suricata does not cut the network. A host outside the path of the network protects only itself (the section "Domain").
- **EVE:** the types of `EVE_TYPES`. `stats` is on with the interval `STATS_INTERVAL_SEC`. The permissions of the file are `0640`. Rotation through `logrotate` without `copytruncate`: after the rotation `suricatasc -c reopen-log-files` runs, so that Suricata opens a new file.

---

## 7. Suricata rules

- Sources: `RULES_SOURCES` (names from `suricata-update list-sources`), `RULES_URLS` (your own). Your local rules lie in `local.rules` and are always included.
- The groups of `RULES_GROUPS` are turned on by lines `group:<name>.rules` in `enable.conf`. Single rules are turned off in `disable.conf`.
- The update: `dpistack-rules.timer` with `OnCalendar=$RULES_UPDATE_CALENDAR` and `Persistent=true`. The order: a snapshot of the current set -> `suricata-update` -> `suricata -T` -> `reload suricata`. An error at any step restores the snapshot and leaves `rules.age` growing (the watchdog will see it).
- `RULES_UPDATE=off` creates no timer, the update is manual only.

---

## 8. Watchdog

`dpistack-watch` is started by `dpistack-watch.timer` every `WATCH_INTERVAL_SEC` as a oneshot as root. It fixes nothing while `WATCH_AUTORESTART=no`.

| check | how | `ok` / `warn` / `crit` |
| --- | --- | --- |
| `<id>.process` | the state through the runtime | `active` / no / `failed` or `inactive` |
| `<id>.port` | `ss -ltn` on the port from the config | listening / no / missing for more than two runs in a row |
| `suricata.eve_fresh` | the age of the last event in `eve.json` | younger than `WATCH_EVE_STALE_SEC` / no / older |
| `suricata.capture` | visibility over the last 15 minutes (18.104) | traffic between other hosts / only own, broadcast or multicast traffic / never |
| `suricata.drop_rate` | by the last two `stats` | below `WARN` / from `WARN` / from `CRIT` |
| `disk.free` | the minimum of free space over the partitions of the Suricata logs, of the EveBox data (with `sqlite`) and of the metrics backend; `detail` names the worst path | above `WARN` / below `WARN` / below `CRIT` |
| `rules.age` | the age of `suricata.rules` | younger than `WARN_DAYS` / from `WARN_DAYS` / from `CRIT_DAYS` |
| `geoip.age` | the age of the GeoIP databases and the result of the last update, when `GEOIP=on` and `GEOIP_UPDATE=on` | younger than 45 days and the last update good / 45 days or more, or the last update failed, or no databases yet / 90 days or more |

The details of the checks:

- `<id>.process` takes the state from `dpistack status --json` (that is, through the runtime): `active` gives `ok`, `failed` and `inactive` give `crit`, `absent` gives `na`. The ids are `suricata`, `evebox`, `ntopng`, `redis`, `panel`, the metrics backend, `node_exporter` and `grafana`.
- `<id>.port`: the ports `EVEBOX_PORT`, `NTOPNG_PORT`, `PANEL_PORT` (with `ACCESS_MODE=nginx` the port of the service itself, plus 10000, not the port of the nginx in front of it), `METRICS_BACKEND_PORT`, `NODE_EXPORTER_PORT`, `GRAFANA_PORT`, 6379 for `redis`. A missing port for one or two runs in a row gives `warn`, three or more in a row give `crit`; the counter is in `state` (`watch.miss.<id>`).
- `suricata.eve_fresh`: the age of `eve.json` by mtime. No file gives `warn`.
- `suricata.drop_rate`: by the last two `stats` from the tail of the file (the last 4 MB, the file is not read whole). Fewer than two events give `na`. A reset of the counter (a value lower than before) gives `ok` with a note, the interval is skipped.
- `disk.free`: the partitions of the directory of `eve.json` and `/var/lib/evebox` (with `sqlite`) and of the data directory of the metrics backend. The smallest share of free space wins.
- `rules.age`: no `suricata.rules` file gives `warn`.
- `watch.status`: `ok` when `dpistack status --json` gave a component list, `warn` when it failed or printed something else (D174). Without that list no component is checked, so the run would otherwise look healthy. It never starts a restart (only `<id>.process` does).
- With `WATCH_AUTORESTART=yes` a failed (`crit`) component is restarted through `dpistack restart <id>`, at most 3 times in a sliding hour, the time marks are in `state` (`watch.restarts.<id>`). The restart is written to the journal of the unit.
- Dependencies: `jq` (the `watch` step installs it), `flock` (util-linux): a second simultaneous run exits quietly. The unit skips the start while there is no copy of the installer and of `dpistack` (`ConditionPathExists`).
- `dpistack-watch` takes no arguments; `dpistack health` runs it once and prints `health.json`.

`na` is set if a check does not apply: `EVE_FILE=no`, no `stats` in `EVE_TYPES`, `RULES_UPDATE=off` for `rules.age`, the component is not installed.

**Alerts:** they are sent on a status change and repeated every `WATCH_REPEAT_MIN` until the status is `ok`. On return to `ok` a recovery message is sent. The channels of `ALERT_CHANNELS` work independently and in any combination:

- `panel`: a line in `events.jsonl`;
- `log`: `logger -t dpistack-watch -p daemon.warning` (the level `err` for `crit`);
- `tg`: `curl` to the Bot API, the token and `ALERT_TG_CHAT_ID`;
- `mail`: `curl --url "$ALERT_SMTP_URL"` with `ALERT_MAIL_FROM` and `ALERT_MAIL_TO`, with no local MTA;
- `webhook` (v0.52.0): one POST to `ALERT_WEBHOOK_URL`, in the body of `ALERT_WEBHOOK_FORMAT`: `json` is `{ts, host, severity, subject, message}`, `slack` is `{text}`, `discord` is `{content}` (2000 characters at most), `ntfy` is a plain text body with the headers `Title` and `Priority` (5 for `err`, 4 for `warning`, 3 otherwise). The URL and the body go to `curl` on stdin (`-K -`), so no secret is in `ps`;
- `syslog` (v0.52.0): `logger -n HOST -P PORT --udp|--tcp` to `ALERT_SYSLOG_TARGET`, the same tag and priority as `log`.

A failure of one channel is written to the journal and does not stop the others. The texts of the messages are in English, one line per check.

**Detections (v0.52.0, task 57).** With `DETECT_NOTIFY=yes`, `EVE_FILE=yes` and Suricata enabled, the last step of a run reads the lines that `eve.json` gained since the previous run and sends each `alert` event whose severity is at or above `DETECT_NOTIFY_SEVERITY` (1 `high`, 2 `medium`, 3 `low`) to the channels of `DETECT_NOTIFY_CHANNELS` (empty: `ALERT_CHANNELS` without `panel`). This is not a health check: it has no row in `health.json`, no `since` and no recovery message. The position is `detect-notify.json` in the state directory (mode 0600): `{inode, offset, hour, sent, held, held_sigs, seen}`.

- The first run only records the end of the file (D185). A different inode or a smaller size reads the file from its start. At most 4 MiB are read in a run and only whole lines; a line still being written waits for the next run.
- One message per `signature_id`, source and destination address in `DETECT_NOTIFY_DEDUP_MIN` minutes; the alert that came again is dropped, not counted.
- At most `DETECT_NOTIFY_MAX_PER_HOUR` messages in an hour and 25 in one run. The rest are counted with their signatures; when the hour turns one message says how many were held back and names the three most frequent signatures (D186).
- The text: `[dpistack] HOST: HIGH detection: SIGNATURE (sid N, CATEGORY) SRC:PORT -> DEST:PORT PROTO/APP_PROTO`, with ` blocked` after the sid group when Suricata dropped the packet. The mail subject and the title of a webhook are `dpistack: HIGH SIGNATURE`.
- It runs after `health.json` is written and after the restarts, so a channel that does not answer cannot delay the health file. An alert with an exception (18.40) never reaches `eve.json`, so it is not sent.

---

## 9. The panel

**Resources:** the panel has no resource budget and no size limits (v0.28.0: the check `scripts/panel-budget.sh`, its stage in the gate and the weight test were removed; the panel takes the memory and the CPU it needs). It still does no polling and no work with no open tabs and no `/metrics` requests, apart from the collector tick of the metrics ring (30 seconds). The unit: `ProtectHome=yes`, `PrivateTmp=yes`, `RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6`. **There is no `MemoryMax` and no `CPUQuota`** (since v0.23.0, a decision of 2026-10-24: the earlier lite edition, removed in v0.47.0, was meant as the way to a lighter panel; the earlier `PANEL_MODE=limited` had `MemoryMax=64M` and `CPUQuota=20%`). `NoNewPrivileges` and `ProtectSystem` are not set: `sudo` inherits the restrictions of the unit and `dpistack` could not write to `/etc`. The protection is built on the lists in `dpistack`.

**One panel (v0.47.0).** The panel has one look and one set of files: `index.html` asks for `app.css` and `app.js` and the server sends exactly those (the drifting background of v0.47.0 was removed in v0.70.0). `PANEL_EDITION=full|lite` (v0.23.0, which had replaced `PANEL_MODE=limited|unlimited`) is gone together with the flag `-lite`, `lite.css`, `nofx.js`, the theme switch and the test of the choice of the files. An old `dpistack.conf` with `PANEL_EDITION` or `PANEL_MODE` still loads: the keys are dropped. The number of open log streams is fixed at 4.

### 9.1 Design rules of the panel (v0.70.0, graphite; v0.81.0, Material Design 3 and glass)

Task 74 replaced the "Aurora NOC" look of v0.47.0. The owner found the panel flat in data and colour, and asked for the design skill `heydamir/unslop` to be used. The direction, written before the code: the panel is the control panel of a host that watches network traffic, for the person who runs that host; the character is calm and exact, like an instrument panel in a dark room; colour is kept for what it means. The three reference dashboards of v0.47.0 stay as the idea of the layout (a sidebar in groups, a top bar, cards), not as the look.

| Rule | What the panel does |
| --- | --- |
| Two themes and the system's (task 85) | `panel/web/theme.css` is generated from one seed colour (`scripts/theme/`) and gives Material Design 3 roles (`--md-*`) for a light and a dark scheme; the tokens of `app.css` (`--nav-bg`, `--bg`, `--card`, `--raise`, `--well`, `--text`, `--accent` ...) are mapped on them. No theme chosen means the system's; `data-theme` on `<html>` is the choice (the switch of the top bar and of the sign-in page, `theme.js`, `theme-init.js`). Glass (a translucent fill, a blur and a light edge) only on what sits above the content: the top bar, the sidebar, dialogs, menus and the backdrop of dialogs; the page has a soft static glow behind it. No coloured glow, no gradient between hues, nothing moves on its own. Solid surfaces under `prefers-reduced-transparency`, no animation under `prefers-reduced-motion` |
| Colours are tokens | text in three roles (`--text`, `--text-2`, `--muted`); one accent `--accent` (selection, the main action, one figure); state colours `--green`, `--amber`, `--red`, `--grey`; severity `--sev-1` (red) to `--sev-3`, `--sev-0` (unknown); chart series `--c1` to `--c6`, one for each application, the sixth is "Other". A status always has the same colour. `tone-*` and `sev-*` classes carry one colour to dots, bars and layers |
| Fonts | Geist and Geist Mono, bundled in `panel/web/fonts/` (OFL 1.1); never Inter, Roboto, Arial, Open Sans or Helvetica; no italics; no weight above 600; no uppercase labels |
| Type scale | tokens `--t-xs` to `--t-kpi`; no other size outside the SVG drawings |
| Spacing and radius | spacing tokens `--s1` to `--s7` (4 px steps, 2 px allowed); the radius tokens of the MD3 shape scale `--r-xs` to `--r-xl` and `--r-full`, and 2, 4 and 6 px for small parts; buttons and chips are pills, dialogs have the large radius |
| Layout | a sticky sidebar in groups (Monitoring, Protection, System, Admin), every group the same quiet colour, the current item a raised surface; a sticky top bar with the title and five controls: the account menu, the GitHub link, the version, the language menu and the theme switch (task 89); under 60 rem the sidebar is a floating bar |
| Overview | a status line; number cards; "Needs attention" (only when something is wrong); the traffic by application of the newest flows with alerts as dots on the time axis, the ranking of applications and the busiest devices beside it; the latest alerts with a severity bar on the left edge; components and checks; then one button, "System metrics" (CPU, memory, disk, load, interfaces, packets), closed until the person opens it, the choice kept in `localStorage` |
| Charts | own functions on inline SVG (`modules/charts.js`): an area chart with a hover crosshair and zoom, a stacked chart with a hover readout of every series, a ring gauge; colours come from classes, never from inline styles (the CSP policy). The pure geometry is tested (`charts.test.mjs`, `overview-traffic.test.mjs`) |
| Code editor | CodeMirror 6 in one vendored file (`panel/web/vendor/codemirror.js`, built by `scripts/codemirror`), mounted in a shadow root that links `app.css` (18.90, D262) |
| Copy | no hyphens in visible text, no orphaned words, sentence case, no exclamation marks |
| Icons | Phosphor Icons 2.1.1 (MIT), inline SVG; the favicon is the same shield |
| Motion | one curve `cubic-bezier(0.22, 1, 0.36, 1)`; feedback takes 120 ms or more; no `transition: all`; only the live dot and the loading shimmer loop; every animation stops under `prefers-reduced-motion` |
| States | hover, active `scale(0.98)`, a visible focus ring, skeleton loaders, composed empty states, inline errors, no `alert()` |
| Ship | skip link, description, favicon, semantic HTML, `aria-current="page"` on the active item; no resource from another origin |

Decisions: D119 to D124 in 18.53 (the first design, replaced), D258 to D266 in 18.90.

**Installing the panel (task 17, "choose yourself" decisions):** the `panel` step installs the binary `/usr/local/bin/dpistack-panel` and the unit `dpistack-panel.service`, then `enable --now`; when the binary or the unit changes, `restart` after that. `PANEL_SOURCE=auto` (the default) takes a ready binary if it lies next to `install.sh`: `dpistack-panel-linux-amd64` or `dpistack-panel-linux-arm64` by `uname -m` (this is how the release archive puts it), else a plain `dpistack-panel`; if there is no ready one, it builds from `panel/`, as in a clone of the repository. `build` always builds, `prebuilt` takes only a ready one. The build: `go build` (`CGO_ENABLED=0`, `-trimpath -ldflags "-s -w"`) from `panel/`, the hash of the sources is remembered in `state` (`panel.src_hash`), while the sources did not change there is no rebuild. `preflight` stops the install with code 3 if the binary cannot be obtained: no ready file with `prebuilt`, and with `auto` and `build` neither a ready file, nor Go of the needed version (the minimum is in `panel/go.mod`) on the host, nor a Docker whose daemon answers `docker info` (the panel is then built in `golang:<major.minor>` with the sources mounted read-only, same flags as the host build; `DPISTACK_GO_IMAGE` overrides the image), nor the `panel/` directory. An already installed and current binary does not need these checks, so a repeated run on a host without Go passes. The flags of the unit are built by the installer: the access policy is `lan` if `ACCESS_MODE=lan` or if `BIND_ADDR` is a non-loopback address with `localhost`, the address is `access_effective_bind_host:PANEL_PORT` (`BIND_ADDR`, else `127.0.0.1`, or `0.0.0.0` in `lan`), with the policy `lan` also `-lan-cidr` with the already resolved `LAN_CIDR` (if it cannot be determined, `127.0.0.1/32` with a warning, as in the `access` step: the panel is closed for all except the host itself until `LAN_CIDR` is set by hand); with `nginx` the address is `127.0.0.1:PANEL_PORT+10000` (nginx holds the outer `PANEL_PORT`) and `-lan-cidr`. `uninstall` stops the unit and removes it together with the binary. The generated password is printed in the final report once next to `METRICS_TOKEN`; it is not in `install.log`, `dpistack.conf`, `secrets.conf` and `state`, only the hash is on disk.

**Overview (task 17):** the overall `overall` from `health.json` with a colored badge (`ok`, `warn`, `crit`, and "No data" while the watchdog has not written a report), the table of components from `ctl status` and the list of the checks of the watchdog. Polling of `/api/status` every 10 seconds, only while the tab is visible and the screen is open; on a hidden tab and after leaving the timer is stopped. The page is built with `textContent`, without `innerHTML`.

**Components and logs (task 18, "choose yourself" decisions):** `POST /api/components/{id}/{start|stop|restart}` and `POST /api/suricata/reload` call `ctl` and answer `{ok, output}`; the format of `id` is checked by the pattern `^[a-z][a-z0-9_-]{0,31}$`, and which components exist is decided by `ctl` (4.1). The exit code of `ctl` is turned into HTTP: 4 and 5 (no such component or it is not installed) are 404 with the text of `ctl`, 2 is 400, 3 is 409, the rest 500, `ctl` did not start is 502. Stopping and restarting `panel` without `?confirm=yes` give 409 with `confirm_required`: the screen asks a second time and repeats the request with `confirm=yes`; the command runs after the answer (202, `detached`), because it kills the panel process itself and an answer after it would never arrive. `GET /api/logs/{id}?lines=N`: `N` from 1 to 1000, 200 by default, otherwise 400 with no `ctl` call. `GET /api/logs/{id}/stream?lines=N` (50 by default) is SSE: the last lines and the new ones. The headers go out after the first line or after 300 ms, so an error like "no such component" stays an ordinary 404, not an event. A comment ping goes every 15 seconds, every record has its own window of 10 seconds instead of the common `WriteTimeout`. No more than four open streams (429 above that): each has its own `sudo` and `journalctl`. When the client leaves, the panel closes the stdin of `ctl` (`--until-stdin-closed`, 4.5), and after 5 seconds without an exit it kills the process. The screens are built from `/api/status`, polling every 10 seconds only on a visible tab, and when the section changes the previous screen stops and closes its stream.

**The config editor (task 19, "choose yourself" decisions):** the panel takes the names of files from its own list of ten (`dpistack.conf`, `suricata.yaml`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`, `threshold.config` since task 40, `ntopng.conf`, `evebox.yaml`, it repeats the list of `ctl`), so a name outside the list, an encoded directory traversal included, gives 404 with no `ctl` call; the last word on a name stays with `ctl`. `GET /api/config` gives this list to the screen. "Check" is `POST /api/config/{name}/check` (`ctl config-write --check`: the verdict and the words of the checker, nothing is written). "Save" is `PUT /api/config/{name}?apply=0`, "Save and apply" is `?apply=1` (another value is 400). A body larger than 1 MiB gives 413 before it reaches `ctl`. The exit code 3 of `ctl` in the editor is 422 with the text of `ctl` and the output of the checker in the field `output`: this is how both a failed check (the file does not change, `ctl` guarantees this) and a refusal of `reconfigure` on a heavy change look. Code 4 (no component) is 409, the rest as in `ctlError`. A write call waits up to three minutes (`suricata -T` loads the whole set of rules), the deadline of writing the answer is extended for the time of the call. A file saved this way counts as hand-edited for the installer (rule 5.4): the panel writes only through `ctl config-write`. The screen asks for a confirmation before "Save and apply" and "Roll back" and does not let you go to another file with unsaved edits without a confirmation.

**Rules in the panel (task 20, "choose yourself" decisions):** every edit goes through `ctl` (4.5), the panel itself does not touch rule files. The values are checked by patterns that repeat `ctl`, before the call, with a clear phrase (400): a source name `^[A-Za-z0-9._/-]{1,100}$`, an `http(s)://` address from the characters `ctl` allows (`?`, `&`, `%` and quotes in an address are not supported: this is decided by the common list of argument characters), a group `^[A-Za-z0-9._-]{1,100}$`, a `sid` up to 10 digits, a search query up to 100 characters of Latin letters, digits and `. _ : = / @ + , -` and a space; a `sid` and a group outside the pattern are 404. The exit code of `ctl`: 5 is 400, 4 is 409 (no `suricata-update` or no set of rules), 1 is 500 (for the update with the field `output`), the rest as in `ctlError`. The list of sources is assembled from two calls: `list-sources` prints color codes even into a pipe, the panel strips them, and it does not show which sources are enabled, `list-enabled-sources` gives that; an enabled source that is not in the index (one added by address) is marked `custom` and only it can be removed. The groups and the disabled `sid`s the screen reads from `enable.conf` and `disable.conf` through `GET /api/config/{name}`, not through a separate endpoint; it shows the groups and `sid`s written by the commands `rules-group` and `rules-sid` (the lines `group:<name>` and a number), the rest in the files is left as it is. Every edit takes effect at the next update, and the screen reminds about it. "Update now" goes one at a time: a second press while the first runs is 409 and there is no second `ctl`. `ctl` is started apart from the request (`context.WithoutCancel`): if the browser left in the middle, a killed `ctl` would not roll the set back. The deadline of writing the answer is extended to six minutes (`ctl` itself is limited to five), and the screen survives a broken answer (`nginx` cuts a proxy request at 60 seconds by default): after 502, 504 or a network error it polls `GET /api/rules/sources` until `updating` becomes false and shows the result. The time of the last update the panel keeps in memory (`last_update`: the time, the success, the reason, the output): the file of the set is not suitable for it, because `suricata-update` does not rewrite it when there are no changes, and the timer updates past `ctl`. After a restart of the panel the record is lost and the screen says so in words.

**EVE events (task 21, "choose yourself" decisions):** the package `panel/internal/eve` holds a `Reader` that at every `Poll` reads only what was appended from a saved offset; the file is never parsed whole. The first opening of a large file and catching up after a long idle read no more than 4 MiB from the end, a line cut by such a border is dropped (the reader does not need to be kept in the background: nobody looks, nothing is read, and EveBox answers for the missed as the archive). Rotation: until `Poll` has made sure that the path points to another file (`os.SameFile`), it reads the old file to the end through the still open descriptor, so a file renamed by `logrotate` does not lose its tail; the new file is read from the start. Truncation in place (`copytruncate`, the size is smaller than the offset) reads the file again from the start. An incomplete last line waits for its end in the buffer, a complete but broken line (not JSON, no `event_type`, longer than 64 KiB) is skipped silently. Memory: a ring of 500 per event type and no more than ten types (in the order of appearance), so no more than 5000 events (section 9, "Reading"); the events of the eleventh and further types are not stored. A ring per type, not one common ring, so that a stream of `flow` does not push out the rare `alert`. `GET /api/eve`: `type` `^[a-z0-9_]{1,32}$`, `q` up to 100 characters (a case-insensitive substring in the line of the event, only over what is in memory), `since` in RFC 3339, `limit` from 1 to 500 (50 by default), otherwise 400 before the file is read. Without `-eve-file` the answer is 200 with `available: false` and a reason: an empty list would be read as "no events"; the file not existing yet is `available: true, file_present: false`. No permission to read is 500 with the text of the error. The stream `GET /api/eve/stream` counts both its own cursor over all types and the Poll itself once a second while a client is connected; it takes part in the common limit of open streams (four, like the logs); without `-eve-file` it answers 409. When following, the screen first loads the list, then subscribes, applies the filter by text itself (the stream filters by type only), keeps no more than 500 lines and closes the stream when the section changes.

**Metrics for charts (task 22, "choose yourself" decisions):** `panel/internal/metrics` holds a ring of 2880 points (24 hours in 30 seconds, never more: both in memory and when loading the file), a point has six original values and the readings in D484. `pps` and `drops`: packets and drops per second by the last `stats` event (`kernel_packets`, `kernel_drops`), the rate between two events is taken by `stats.uptime`, and without it by `timestamp`; `drops` is the number of drops per second, the share of drops of 4.7 is needed by the checks of task 24. In NFQ mode (IPS) `pps` is taken from `stats.decoder.pkts`, because the capture counters are zero there. `cpu` and `rss` are of the panel itself (the percent of one core by `getrusage`, the resident memory by `/proc/self/statm`): section 3 lets the panel read only the listed files, and the Suricata process is not in the list. `eve_size` is a `stat` on `eve.json`, `disk` is the share of free space of the partition with `eve.json` (`statfs`). A reset of the counters (a value became lower than before, drops alone included, or `uptime` went back) skips the interval and takes the new event as a base; a tick without a new `stats` event is skipped the same way. A value that does not exist is `null` both in memory and in the answer, not zero: the series `pps` and `drops` are unavailable with `EVE_FILE=no` or while `eve.json` has never had `stats`, the series `eve_size` and `disk` with `EVE_FILE=no`; such a series arrives with `available: false` and a reason, and the screen writes it in words instead of a chart. While there is no `eve.json` file, `eve_size` is a series with gaps. The grids of the answer: `1h` by 30 seconds (120 points), `6h` by 2 minutes (180), `24h` by 8 minutes (180), a bucket is the average of the points that have a value, an empty bucket is `null`; the grid covers `(now-period, now]`. The collector takes a point at once at start and then every 30 seconds independent of the open tabs (otherwise there is nothing to draw for a day); this is the only timer work, and the words "zero CPU at idle" of the budget of section 9 mean no polls and loops, not the absence of this tick. The polling of `eve.json` from the collector reads only what was appended. `metrics.json`: `{version:1, step_seconds, saved, samples:[[time, v0..v5]], extra?:[readings]}` with `null` in place of an unknown one; at load the points not older than 24 hours, not from the future and in ascending time are kept, a file of another version, an empty or a damaged one gives an empty ring. A snapshot once an hour and on stop (the `SIGTERM` signal waits for the write). Permissions: the directory `/var/lib/dpistack` belongs to root, and the panel must not be given write access to it (there are `state`, `health.json`, copies of configs), so the installer creates an empty `metrics.json` (`0640`, owner `dpistack`) and does not touch an existing one; the panel rewrites the file in place (new content, then truncating the length), not through a temporary file and a rename, so a break in the middle of a write can cost the history but not correctness. The screen polls every 30 seconds and only while the tab is visible and the screen is open.

**The metrics export (task 23, "choose yourself" decisions):** `panel/internal/export` assembles all the metrics of 4.9 into one text. A metric without data is not printed at all (neither `# TYPE` nor a line): `na` checks and `skip` tests (a `skip` has no `dpistack_test_status`, but has `dpistack_test_timestamp_seconds`, because the run happened), everything of `eve` and `suricata_*` with `EVE_FILE=no` (the panel gets an empty `-eve-file` flag), the Suricata counters and `drop_ratio` while `eve.json` has had no `stats`, `rules_age` without a rules file, everything about tests without `tests-last.json`, a damaged `health.json` or `tests-last.json` is just skipped; all of that gives an empty 200 answer, not an error. `dpistack_component_up` is taken from the checks `<id>.process`: `ok` is 1, `crit` is 0, `na` (the component is not installed) is not printed. `dpistack_suricata_drop_ratio` is the share of drops between the last two `stats` events (`delta drops / delta packets`): when any counter became lower than before (Suricata was restarted), when packets did not grow but drops did, and when there are fewer than two events, there is no metric, not a negative or invented value; the value is no more than 1. `dpistack_eve_events_total` is the events read by the panel since its start, by types, no more than 50 types (`eve.MaxCountTypes`); the panel reads `eve.json` at every taking of metrics, at every tick of the chart collector (the section "Metrics for charts") and with open screens, what is skipped above 4 MiB is not counted, and at a restart of the panel the counter starts from zero (for Prometheus this is an ordinary counter reset). `dpistack_disk_free_ratio{path}` is taken over the directories of the `-disk-paths` flag: the directory of the Suricata log and, with `EVEBOX_DB=sqlite`, the EveBox data (the same list as in the `disk.free` check), and the data of the metrics backend. `dpistack_rules_age_seconds` is the age of the file `suricata.rules` (as in the `rules.age` check). The disk is read no more than once a second (`export.MinInterval`): however many requests come, the text of the last read is served until the second is over, a clock that went back does not freeze the cache. The token is compared through `SHA-256` and `subtle.ConstantTimeCompare` (the time does not depend on the length), without a token or with a wrong one the answer is 401 with `WWW-Authenticate: Bearer`, the address policy of 4.8 applies here too (a foreign address is 403), with `METRICS_EXPORT=no` (there is no token flag) and with an empty token there is no page (404). The token reaches the panel through the file `-metrics-token-file` (`/etc/dpistack/metrics.token`, `0640 root:dpistack`, written atomically with the needed permissions, the content is never passed as a command argument, so it is neither in `ps`, nor in the unit, nor in the journal, nor in `dpistack.conf`); a panel with a given but unreadable or empty file does not start (otherwise `/metrics` could quietly let everyone in). The file is created and removed together with `METRICS_EXPORT` and rewritten on a change of `METRICS_TOKEN`: both keys affect the `panel` step. The final report (section 5, item 8) prints the token and a ready entry `scrape_configs` (`job_name`, `metrics_path`, `scheme`, `authorization` of the type `Bearer`, `targets`) once, when the token has just been created, also after a `reconfigure` that turned the export on; with `--dry-run` nothing is printed (there is no token yet). The address in the entry: the bind address and `<PANEL_PORT>` with `ACCESS_MODE=localhost`, otherwise `<server-address>:<PANEL_PORT>` (the public port of the panel is `PANEL_PORT` in all modes), `scheme: https` with `ACCESS_MODE=nginx` and `NGINX_TLS`. The `# HELP` texts are in English.

**Tests, alerts and interfaces (task 24, "choose yourself" decisions):** `POST /api/tests/{which}` runs `ctl test <which> --json`; the exit code `1` (some test failed) is not an error but a result: the answer is 200 with an array where the failed one has `status` equal to `fail` and the reason in `detail`; code `1` without a parsable array, and also `2`, `4`, `5` go through the common parsing of `ctl` errors (`opError`). The parsing takes the last line of the output that starts with `[`, so extra lines before the array do not break the answer. `ctl` is started with no binding to the request (`context.WithoutCancel`), like the rules update: a test killed in the middle could leave its rule or traffic; one run at a time (a second is 409), the deadline of the answer is three and a half minutes. `GET /api/tests/last` reads `tests-last.json` by the panel itself (section 3), so the result survives a restart of the panel; the field `running` shows a run in progress. `nginx` cuts a proxy request at 60 seconds by default and `test all` may take longer: the screen, on 502, 504 or a network error, polls `GET /api/tests/last` until `running` is false and shows the result (the same as the Rules screen). Before a run the screen asks for a confirmation, because the HTTPS test goes to the network. `GET /api/alerts` reads not the whole `events.jsonl` but the last megabyte (the file only grows and the fresh ones are needed); the first line cut by the task and lines that are not an event are skipped, the order of the file is reversed (newest first), `check` is the id of a check `^[a-z0-9_.-]{1,64}$`, `limit` from 1 to 500, otherwise 400; the list `checks` for the menu is built from what was read and is not narrowed by the filter; no file is `file_present: false` and an empty list. Interfaces: there is no separate screen in the list of section 9, so the block "Capture interfaces" is on the Components screen (this is what Suricata listens to). `GET /api/iface` takes the list from `ctl iface list`, and the answer to an addition and a removal already carries the new list; the name is checked by the pattern `^[A-Za-z0-9._-]{1,15}$` (as in `ctl`) before the call, the codes of `ctl`: `5` (no such interface in the system or in `IFACES`) is 400, `3` (the last interface) is 409, `1` (`reconfigure` failed, `dpistack.conf` restored) is 500 with the text; the change goes apart from the request, one at a time (a second is 409: `reconfigure` restarts Suricata and two changes in a row would race for `dpistack.conf`). The screen asks for a confirmation (Suricata will restart), the "Remove" button of the only interface is blocked and stays blocked after a request (the server would refuse anyway), after a change the list is redrawn with the answer of the server, and the status of the components is updated by the ordinary polling of the screen (every 10 seconds).

**The Settings screen and the settings verbs (v0.22.0):** the screen is built from the schema that the program itself serves (`dpistack settings list --json`), so it shows exactly the keys the installed version knows. The groups are `capture`, `components`, `eve`, `rules`, `access`, `metrics`, `watch`, `tests`; the hints are in `panel/web/modules/settings-model.js` (a test compares them with the schema). "Check" (`POST /api/settings/check`) writes nothing and returns the errors by key, the weight of the change (light or heavy) and the busy ports with the nearest free one; "Apply" (`POST /api/settings/apply`) checks, writes and applies, a heavy change starts a separate job `dpistack-apply` whose progress `GET /api/settings/job` returns; widening the access (`ACCESS_MODE` other than `localhost`, or a non-loopback `BIND_ADDR`) needs `confirm_access`. Secrets are never returned: only `set`/`not set`; `PUT /api/settings/secret/{key}` takes a new value (an empty one removes it) and the value goes through stdin, not through the arguments.

**Settings v2 (v0.45.0, 18.44):** the same screen in three columns: the categories (the groups above, with the number of keys shown and of keys edited) with a search and the switch "Show advanced settings"; the keys of the chosen category, or the search results (the search matches a key name, a description or a group title and says how many advanced matches it hides); and the details of the key in focus (what it does, the allowed values, the default, the saved value, what it depends on and whether that holds now, light or heavy, what it touches), the **staged change** (every edited key as old to new with its weight, the sum of what it touches) and the **profiles**. A key whose `depends` do not hold with the values as they are on the screen is dimmed and says why, and this follows each edit at once. **Apply opens only after a check of exactly the staged values has passed**: any later edit, even back to the same value, closes it again. A profile is loaded into the staged change, never applied by itself; "Save staged changes" saves the edited keys and "Save all values" every non secret key as it is on the screen (this includes keys that belong to one machine, such as `IFACES`).

**Security (v0.46.0, 18.45):** a screen in the Admin group with four parts. The **security check** (for `audit.view`): seven items (six until v0.66.0), each with a level, what was found and a line "To fix: ...". **Your sessions**: where each was opened from (the address and the client, as the panel saw them at sign in), when, when it expires, "this one" on the session you are in, a button to end one and one to end all your others; with `users.manage` also **Sign everyone out**, which asks first. There is no session key to rotate, and the page says so: a session is a random token in the memory of the panel. **API tokens**: yours (everyone's with `users.manage`), when each expires and when it was last used since the panel started, a button to revoke, and a form (name, scope, days) that shows the secret once, in a box that is cleared by "I have copied it" and when the screen is left. **Sign in history**: your own sign ins and failed attempts (everyone's with `audit.view`). The lists refresh every 30 seconds; the check runs only when asked.

**Start (the decision of task 16, "choose yourself"):** the panel reads its settings from flags that the unit of task 17 passes (the panel does not look into `dpistack.conf` itself, `LAN_CIDR=auto` has been resolved by the installer by then): `-addr` (`127.0.0.1:9800` by default), `-access` (`localhost`, `lan`, `nginx`), `-lan-cidr` (address/length, required for `lan`), `-auth-file`, `-health-file`, `-ctl`, `-tests-file` and `-events-file` (the paths to `tests-last.json` and `events.jsonl`, the unit always passes them), `-metrics-token-file` (the file with the `/metrics` token; empty means there is no `/metrics`, the unit passes the flag only with `METRICS_EXPORT=yes`), `-rules-file`, `-disk-paths` (a list of directories separated by commas; the unit passes the last two together with the token), `-metrics-file` (the path to `metrics.json`; empty means the history is in memory only, the unit always passes it), `-eve-file` (the path to `eve.json`; empty means the event view is off, the unit passes the flag only with `EVE_FILE=yes`), `-sudo` (on by default). With `localhost` and `nginx` the bind address must be loopback, otherwise the panel does not start. There is no flag that turns the sign-in off.

**Addresses and sign-in (task 16):** the client IP is the address of the connection; `X-Forwarded-For` is read only if the connection came from loopback, and the last entry is taken (it was appended by `nginx`). A broken header from a trusted proxy gives 403. Admission: `localhost` only loopback; `lan` only addresses from `-lan-cidr` (loopback is not included); `nginx` a connection from loopback and, if `-lan-cidr` is set, a client from it. A sign-in attempt is counted before the password is checked, so a batch of parallel guesses does not bypass the limit; a successful sign-in resets the counter. The session is kept in memory (a restart of the panel signs everyone out). CSRF: at sign-in the cookies `dpistack_session` (`HttpOnly`) and `dpistack_csrf` (readable by the script) are set, both `SameSite=Strict`, `Secure` with HTTPS; the script repeats the value in `X-CSRF-Token`, the server compares it with the token of the session, not with the cookie. The sign-in accepts only `application/json`. The hash check goes one at a time, a hash with memory above 32 MiB is refused.

**Behavior:**

- Reading `eve.json` is incremental from a saved offset. A ring of no more than 5000 events in memory. The file is never parsed whole.
- Metrics for charts: a ring of 24 hours with a step of 30 seconds, a snapshot into `metrics.json` once an hour and on stop. `GET /metrics` is built from the same data and does not read the disk more often than once a second.
- The `status` polling is no more often than once in 10 seconds and only while the tab is visible. SSE is opened only on the logs and events screens and is closed when you leave the screen.
- Authentication: one administrator, argon2id, a limit of sign-in attempts (5 per 5 minutes per IP), a session of 12 hours. The sign-in cannot be turned off.

**The interface:** a single page, a hash router. The screens: Overview, Network, Traffic, Components, IPS, Settings, Configs, Rules, Logs, Events, Metrics, Tests, Alerts. The panel has a light, a dark and the system's theme (9.1); adaptive layout. The charts are drawn by an own function on inline SVG. The static files are served with gzip. The config editor is a plain `<textarea>` with a monospace font, the buttons "Check", "Save", "Save and apply", "Roll back". Dangerous actions (stopping a component, switching to IPS) ask for a confirmation. No external fonts, scripts or images (the fonts and the icons are inside the binary) and no inline scripts or styles (the CSP policy); `textContent` instead of `innerHTML`.

---

## 10. Check tests (`dpistack test`)

The result: `{"name","status","detail","duration_ms"}`, `status` is `pass`, `fail`, `skip`. The outcome is written to `tests-last.json`. The exit code: `0` all `pass` or `skip`, `1` there is a `fail`.

**`bittorrent`** (offline, does not touch live traffic by default):

1. It runs `suricata -r tests/data/bittorrent.pcap -l <tmp>` with the config of `suricata-test.yaml.tpl`. The config connects the same rules and plugins, writes `alert` and `netflow` into a temporary directory and does not touch the main `eve.json`.
2. `pass` if the temporary `eve.json` has an `alert` with a signature that contains `BitTorrent`. With the nDPI plugin loaded the test adds its own rule to the set: `alert tcp any any -> any any (msg:"dpistack test nDPI BitTorrent"; requires: keyword ndpi-protocol; ndpi-protocol:BitTorrent; sid:9000001;)`, so the plugin is checked even without the `emerging-p2p` group (A2: there are no separate nDPI fields in EVE).
3. `skip` with a reason if there are neither the rules of the `emerging-p2p` group nor the nDPI plugin. The message says what exactly to turn on.
4. `TEST_BT_LIVE=yes` additionally sends the same pcap through `tcpreplay` into the first interface of `IFACES` and looks for an event in the main `eve.json`. Off by default: spoofing traffic on a live interface is noisy. The live Suricata gets its own rule for this (`dpistack-test.rules`, listed in `suricata.yaml` only while the key is `yes`, sid 9000100, `alert tcp any any -> any any` on the handshake `|13|BitTorrent protocol`): the Emerging Threats rules are written for a `$HOME_NET` to `$EXTERNAL_NET` direction and the pcap has private addresses on both ends, so they never match it live (18.52). The same rule alerts on a real BitTorrent client on the network, which is detection, not noise.

The origin of the pcap: recorded once in task 0. A BitTorrent client with a legal torrent in an isolated network, `tcpdump` of the first packets of the handshake, the addresses are replaced with documentation ones (`192.0.2.0/24`) through `tcprewrite`. The way of recording and the check on a real ET signature are described in `tests/data/README.md`.

**`https`** (live):

1. It runs `curl -sS -o /dev/null "$TEST_HTTPS_URL"`. The mark of the event is the SNI, that is, the host of the URL.
2. It waits up to 20 seconds for a `tls` event in the main `eve.json` with `tls.sni` equal to the host of the URL.
3. There is no nDPI `TLS` line in `detail`: there are no nDPI fields in EVE (A2).
4. No `eve.json`: `fail` at once, without waiting. `curl` runs with `--max-time 15`, so that a network with no answer does not hang the request of the panel. `fail` if the event did not appear: `detail` names the reason (`curl` failed, no events, the capture interface is not the one `curl` uses, otherwise the packets are not seen).

The result of each test is written into `tests-last.json` (4.6). `--json` prints an array of objects `{"name","status","detail","duration_ms"}`.

**`all`** runs the built in checks listed in D481. The installer still runs only BitTorrent and HTTPS with `TEST_ON_INSTALL=yes`, a failed test does not cancel the install and goes into the final report.

---

## 11. Project tests

The tests are derived from the acceptance criteria of a task, not from the finished code. The criteria are written in the entry of the task in section 18 before the code.

- Bash: `bats`. External commands (`apt-get`, `dnf`, `systemctl`, `suricata`, `curl`, `ss`, `docker`, `ip`) are replaced by stubs from `tests/mocks/` through `PATH`. Paths are redirected into `mktemp -d` through `DPISTACK_ROOT`. The other environment variables needed by the tests only: `DPISTACK_INPUT` (the menu input from a file), `DPISTACK_TEST_WAIT` (seconds to wait for an event instead of 20), `DPISTACK_NOW` (the time of the watchdog in epoch seconds), `DPISTACK_MENU_ASSUME_YES=1` (the menu answers yes to its confirmations and does not offer the guided setup; the older menu tests drive the screens with fixed lines, `tests/menu_confirm.bats` runs without it), `DPISTACK_VERBS_ONLY=1` (every argument is a verb; the helper `tests/helpers/verbs`), `DPISTACK_BIN` (another program that answers the verbs in the menu and the watchdog), `MOCK_IP_ADDRS` (`iface=address/prefix` pairs the `ip` stub reports for `ip -o -4 addr`).
- Go: `go test`, the HTTP handlers through `httptest`, the call of `dpistack` is replaced by the interface `ctl.Runner`.
- The interface: `node --test` for the pure logic (the countdown of the mode screen, polling, the settings model).
- A forbidden kind of test: "ran a step, checked that 0 came back". A test checks the result: the content of a file, the commands called, a refusal.
- For every task at least: a test for every criterion with a checkable condition, a test of the error path (a wrong key, a missing component, a failed validation), a test of idempotence for the tasks of the installer. A negative test must really fail when the code it guards is removed.
- The integration on a real OS is checked by hand against the criteria of the task and is not automated in bats.
- **The platform matrix (required acceptance, v11, updated in v12).** A release and every fix of a platform are confirmed by a run on a stand: Ubuntu 22.04 and 24.04, Debian 12 and 13, Rocky Linux or AlmaLinux 8, 9 and 10. On every platform these pass: `install -y` with the defaults (a build from source or a package if Rust 1.75 is unavailable), `install -y --set SURICATA_SOURCE=distro`, on Ubuntu and the RHEL clones also `oisf`, a repeated `install` with no changes, `reconfigure`, `upgrade`, `uninstall --purge`, then `dpistack test all`. The development environment checks only Ubuntu 24.04 (without systemd, with a stubbed `systemctl`); the rest is confirmed by the owner, and the result comes as the output of `install.sh diag` (4.4), by which fixes are made. The results are recorded in section 18.
- `tests/bundle.bats` (v28, task 30): `bash -n` and `shellcheck` of the built file, `--check` (fresh, stale, no file), repeatability of the build, a refusal on a heredoc terminator and on a file without a final line break, the same `--help` and `install --dry-run -y` output, the same exit code, the same installer copy after a real install (`diff -r`, the whole pcap), removal of the temporary directory, finding the panel next to the file, a run from a pipe; the old second command name is absent.
- `tests/ips.bats` (v27, task 29): `mode ips`, NFQUEUE with `--queue-bypass`, the rollback by the timer, `mode-confirm`, other people's chains (a comparison of `iptables-save`), `dpistack-fw.service`, `fw restore`, af-packet in pairs, `uninstall`. Stubs with state `iptables`, `ip6tables`, `iptables-save`, `ip6tables-save` (the file of rules from `MOCK_IPT_STATE`), the stub `systemd-run`, the clock of the tests through `DPISTACK_NOW_CMD`.
- `tests/ips_page.bats` (v72, task 42): `ips status` (ids mode, the drop rules counted per file, ips mode with and without a listener on the queue, afpacket, a pending switch, counters from the newest stats event, blocked events newest first and limited to 20, text output), `ips test` (all drop rules in simulated IPS mode, named sids in every state, a rule of `local.rules`, the main `eve.json` untouched, every refused argument, a container Suricata, an engine failure, no audit line, with a control that an audited verb does write to the file being checked), a cut line in `eve.json` (R222). Suricata is a stub that writes the alerts a real offline run would write; `panel/internal/api/ips_test.go` (6) and `panel/web/test/ips.test.mjs` (12) cover the route and the screen.
- `tests/alerts.bats` (v73, task 43): `alerts list` (nothing wrong, watchdog checks as alerts and only warn or crit, Suricata alerts grouped by rule with severity, count and times, a broken line in `eve.json`, filters and bad filters, the plain text), every state (acknowledged with who and why, snoozed until the second and new again at it, the four durations and nothing else, resolved until a newer event or status change, an acknowledged alert that cleared, reopen), refused input (an unknown alert, a bad key, note, name, argument, `--for` on a non-snooze), `alerts history` (actions and status changes merged, newest first, limits), keeping 500 history entries and dropping old resolved decisions, a damaged state file, two actions at once, audit of changes and not of reading. Time is fixed with `DPISTACK_NOW_CMD`. `panel/internal/api/alertcenter_test.go` (8, and the five new routes in the permission table of `users_test.go`) and `panel/web/test/alertcenter.test.mjs` (17) cover the routes, the screen and the bell.
- `tests/settings_v2.bats` (v74, task 44): the metadata of `settings list --json` (`steps`, `touches`, `depends` of sample keys, every step has a label, every dependency names a real key and a real enum value), **the table of dependencies against `menu_key_skipped` over every value of every switch alone and in pairs** (checked by breaking a rule on purpose), and the profiles (save, list, show, stdin values, replacing a name, the refusals of `settings check` and of secrets, duplicate keys and bad pairs, names, the limits of 50 and 100, delete, apply as a light change, a heavy one needing its flag and a wider access needing its confirmation, audit, two saves at once, a damaged file). `panel/internal/api/profiles_test.go` (6, and the four routes in the permission table of `users_test.go`) and `panel/web/test/settings2.test.mjs` (22: search, categories, the rules, the words, the staged change, the signature, profiles, and the screen: dimming and un-dimming, details, Apply closed until a passing check, a failed check or a busy port, a heavy change, search, loading, saving and deleting a profile, refusals) cover the routes and the screen. The rules were also compared by hand once between the JavaScript and the shell on the real JSON of a fresh install, 12 scenarios over every key.
- `tests/panel_security.bats` (v75, task 45, 20): `tokens create` (the secret on stdout and **nowhere on disk**, checked by searching the whole tree for it; the hash in the file; mode 0640; every scope against an owner that holds less or more, a custom account; refused names, scopes, days including `08`, missing or disabled accounts; the limits of 10 and 100; list without the hash, filtered, with the expired flag; revoke by owner; audit of making and revoking and not of listing; two at once; a damaged file) and `security check` (the six items and their fixes, localhost, lan, nginx with and without TLS, default ports only for components that are on and only when the network can reach them, accounts without a recent sign in from the audit log including a rotated file and failed attempts and new and disabled accounts, no audit log, rule files and secret files with the modes that are and are not allowed, that it only reads). `panel/internal/auth/security_test.go` (sessions with handles, metadata, revocation, expiry; the limiter's look without counting; token lookup, expiry, a damaged file; a token never holding more than its owner) and `panel/internal/api/security_test.go` (a token acting as its owner, a read token refused every write, a role token holding the role, expired, unknown, disabled-owner and malformed tokens, a header never falling back to a cookie, only wrong tokens counted, the audit name, tokens and sessions not manageable with a token, the sessions routes, the token routes with their checks and the secret never in the audit, the sign in history and its permissions, the check) cover the panel. The four guards that matter (a read token cannot write, nobody revokes another user's token, a token cannot manage tokens, a token never holds more than its owner) were each broken on purpose to see a test fail. `panel/web/test/security.test.mjs` (16) covers the screen.
- `tests/suricata_logs.bats` (v30, R144-R146): logrotate without `create 0640 root root`, reopening the logs through the socket that Suricata creates, the socket path in docker, the `suricata` group and the log directory. Stubs `groupadd`, `chgrp`, `getent` with `MOCK_GETENT_MISSING`.
- `tests/firewall_rules.bats` (v30, R150-R151): the `ufw` and `firewalld` rules are removed on a change of the mode, `LAN_CIDR`, `FIREWALL_MANAGE` and `uninstall`, another person's rule stays, a repeat duplicates nothing, `uninstall` restarts Suricata from NFQ. The stubs `ufw` and `firewall-cmd` keep the rules in `$MOCK_CALLS_LOG.ufw` and `.fwd`; the stub `nft` keeps the table `inet dpistack`.
- `tests/metrics_step.bats` (v26, task 28): the retention and the bind address in the unit and in the docker parameters, the token in the file only, the sha256 check on a fake archive, a repeat with no changes, a change of the backend, `none`, `uninstall` and `--purge`, the docker variant. The stub `curl` returns a file (`MOCK_CURL_BODY_FILE`); to replace the sums and the architecture there are `DPISTACK_METRICS_SHA256_<VM|PROM>_<AMD64|ARM64>` and `DPISTACK_METRICS_ARCH`.
- `tests/monitoring_step.bats` (v0.24.0): node_exporter and Grafana separately and together, with and without a backend (the `node` job in `scrape.yaml`, the default data source), the sha256 checks on fake archives (`DPISTACK_NODEEXP_SHA256_<ARCH>`, `DPISTACK_GRAFANA_SHA256`), docker, turning a part off, `BIND_ADDR`, `uninstall`.
- `tests/access_step.bats`: the access modes and `BIND_ADDR` (the listen address of ntopng, EveBox and the panel, the panel policy, the confirmation, the check that the address belongs to the host, `nginx` ignoring it).
- `tests/runtime_docker.bats` (v25, task 27): a mixed scheme, a repeat with no changes, the path of `eve.json`, Suricata in docker, `preflight` (code 3), `DOCKER-USER` and `iptables` are not touched, `status`, `start|stop|restart`, `logs`, `reload`, the config check in the container. The stub `docker` (`MOCK_DOCKER_PS`, `MOCK_DOCKER_RUNNING`, `MOCK_DOCKER_IMAGE`, `MOCK_DOCKER_COMPOSE_EXIT`), the stubs `iptables`, `ip6tables`, `nft`.
- `tests/selinux.bats` (v24, task 26): SELinux labels and ports, `firewalld` only for `LAN_CIDR`, a stopped `firewalld`; `tests/pkg_dnf.bats` (v24): `versionlock`, the package version as `package-version`, the COPR chroot by OS and code 3 in `preflight`. All on stubs (`getenforce`, `semanage`, `restorecon`, `firewall-cmd`, `curl`).
- `tests/families.bats` (v10): the package manager families (apt, dnf), fall backs between a package and a build, interface detection, pinned references. The dnf paths go through the stubs `dnf`, `rpm`, `firewall-cmd`, `setsebool`.
- `tests/docs.bats`: the generated references are current, every key of the example is documented, the README and the guides come in English and Russian and link to their twins, local links work, the documents carry no remark that the software was not tried.

---

## 12. Checks and the gate

On Ubuntu 24.04, `scripts/ci-install.sh` uses only `ubuntu.sources` for both the index refresh and tool installation. A failure to refresh that archive stops the job; the failure reporter needs a gate run and skips setup failures. The bundle records executables as 755 and other files as 644 so the checkout umask cannot change the gate result.

`scripts/gate.sh`:

```
shfmt -d install.sh lib bin scripts tests
shellcheck -x -S style install.sh lib/*.sh bin/dpistack-watch scripts/*.sh
scripts/security.sh
scripts/bundle.sh --check        (the single file matches the sources)
scripts/check-conf-example.sh    (keys and defaults of dpistack.conf.example against 4.3 and lib/schema.sh)
scripts/gen-config-doc.sh --check  (docs/configuration.md and docs/configuration.ru.md match the schema)
scripts/gen-key-hints.sh --check   (lib/key_hints.sh matches the hints of the Settings screen and every key has one)
bats tests
# when panel/ is there:
gofmt -l panel        (empty output)
go vet ./...          (in panel/)
go test ./...         (in panel/)
node --test panel/web/test/*.test.mjs
```

`gate.sh` red means the task is not closed. Fixes for the gate are made in the same session.

### 12.1 CI/CD (`.github/`)

- `ci.yml` on every push to `main` and `dev` and on every pull request: `scripts/gate.sh` on `ubuntu-24.04` only (D110; `ubuntu-22.04` and `ubuntu-24.04` before v0.45.0, `ubuntu-22.04` alone in v0.45.0, D109), plus `actionlint` for the workflows themselves. Rights `contents: read`, stale runs of the same branch are cancelled.
- `security.yml` on push, pull request and once a week: `gitleaks` over the whole history (a token that got into an old commit stays in it); it runs as a ready binary of version 8.30.1 from the release with a SHA-256 check (`gitleaks/gitleaks-action` failed on every pull request from Dependabot with no findings and needs a license for organizations); `dependabot` does not update the version and the sum, they are changed together by hand; `scripts/security.sh`, `shellcheck -S style`, `trivy fs` (secrets and configuration errors, HIGH and CRITICAL) with SARIF sent to code scanning. A finding that is not a secret (an invented token in a test) does not turn the rule off: the fingerprint of that one finding goes into `.gitleaksignore` with a reason above the line, and the file in the tree no longer contains the literal; the first such case is the test `/metrics` token of task 23 (the commit `76a0b94` stayed in the history, the history was not rewritten).
- `release.yml` by the tag `vX.Y.Z`: the same `gate.sh`, then a check that the tag equals `DPISTACK_VERSION` in `lib/common.sh`, building `dpistack-X.Y.Z.tar.gz` (`install.sh`, `lib`, `templates`, `bin`, `panel`, `tests/data` and the ready panel binaries `dpistack-panel-linux-amd64` and `dpistack-panel-linux-arm64` built with `CGO_ENABLED=0` in the `publish` job through the pinned `actions/setup-go`), the `.sha256` file, an attestation of the origin (`actions/attest-build-provenance`) and publishing the release. Only the `publish` job has write rights.
- `dependabot.yml` updates the versions of GitHub Actions once a week.
- The rules for workflows, checked by `tests/ci_config.bats`: every one has an explicit `permissions` block, no `pull_request_target`, no text of an event (`head_ref`, issue titles and comments) in `run:`, every third-party action is pinned by a version, the version of the program in this document equals the version in the code.
- The review (v7) added: all actions are pinned by the full SHA of a commit with a version comment (`dependabot` updates them), `actionlint` runs as a ready image, not as a script piped into `bash`; `trivy-action` v0.36.0 (v0.28.0 pulled a removed `setup-trivy@v0.2.1` and the job failed at preparation); a release is published only if the tag is on `main`; uploading SARIF is skipped for a pull request from a fork (its token is read-only). `tests/ci_config.bats` checks the pinning by SHA, the absence of `curl | sh`, the check of the tag and the presence of the files that `release.yml` copies. The first runs on GitHub were red from the first commit for two reasons, both found only there: (1) the `preflight` of the installer requires root, and the steps of the runner run as an ordinary user, so every test with an install failed; the gate on the runner now runs as `sudo -E env "PATH=$PATH" bash scripts/gate.sh`; (2) `trivy-action` v0.28.0 pulled the nested action `setup-trivy@v0.2.1`, which no longer exists, and the job failed at preparation; now v0.36.0, whose nested actions are pinned by SHA. Checked locally on the tool versions of Ubuntu 22.04 (`shfmt` 3.4.3, `shellcheck` 0.8.0, `bats` 1.2.1). The logs of the runs from the development environment are unavailable, so the reasons were confirmed by reproduction, not by reading a log. So that a red gate does not have to be sorted out blindly, the step `Report failing checks` in `ci.yml` publishes the names of the first six failed checks as a commit status with the context `gate <OS> #N` (the right `statuses: write` is only in that job). Two more defects found there: a test looked for `uses: ` as a substring and took `statuses: write` for an action (now the parsing is tied to the start of the line), and the stub of `journalctl` in a test did not stop on an ignored `SIGPIPE`, as on the runners of GitHub.

### 12.4 The automatic check of Suricata releases (v12)

`SURICATA_STABLE_REF` (5.1) is not raised blindly and is not forgotten. The workflow `.github/workflows/suricata-watch.yml` runs `scripts/suricata-watch.sh` once a week (Monday, 05:17 UTC) and on a button:

1. the pinned release is built by the same installer (`scripts/suricata-build-check.sh`: the steps `ndpi` and `suricata`, then the version, the nDPI support, the plugin in `/usr/lib/suricata` and `suricata -T` on the rendered configuration); if it stopped building (a new runner image, Rust, nDPI), an issue is opened and the run is red;
2. `scripts/check-suricata-release.sh` compares the pinned tag with the tags of `OISF/suricata`: only the final releases `suricata-X.Y.Z` count (candidates, betas and dev tags do not), the comparison is numeric; a newer release of the same series is built too, and the result goes into an issue: "verified: raise SURICATA_STABLE_REF" or "failed the build check";
3. a stable series newer than the pinned one (for example 9.0) is announced by a separate issue once: moving to a series needs a decision, because `SURICATA_COPR` and the PPA are tied to the series.

The scripts change nothing in the repository: the rights of the workflow are `contents: read` and `issues: write`, there are no repeated issues (one open per title). Raising the tag is an ordinary change through a working branch, the gate and a PR to `main`. Tests: `tests/release_watch.bats` (tags, rc and betas, numeric order, all the issue scenarios on the stubs `gh` and of the build). nDPI is pinned by a release (`NDPI_COMPAT_REF`, 4.14, the plugin builds only with 4.12 and 4.14) and is checked by the same build.

Docker images (the tasks of the `docker` runtime): only pinned stable version tags, not `latest`, `master`, `nightly` and `dev`.

### 12.3 Branches and merging

The `gate` jobs of `ci.yml` may run 45 minutes (30 until v0.45.0; D103). The `main` branch is protected on GitHub (a "choose yourself" decision, v8): the checks `gate (ubuntu-24.04)`, `lint workflows`, `gitleaks`, `shell security checks`, `trivy (config and secrets)` are required; changes go only through a pull request (0 approvals, the project has one owner); the protection applies to the administrator too; force-push and deleting `main` are forbidden; discussions in a PR must be closed. GitHub does not require the working branch to be up to date with `main` (`strict` is off). Keep the shared `dev` branch.

**D458. Task branches (owner decision).** Each task or fix may use a separate branch from the latest `main`. Integration through `dev` is optional. The same tests and release rules apply to both paths.

1. Commit and push the changes to the task branch or to `dev`.
2. Open a pull request from that branch directly to `main` to trigger GitHub CI and security checks. Test the changed behavior and verify panel changes in the running interface.
3. Wait for all tests and checks on the final revision to pass. Review the result and confirm that the feature works before merging. Resolve conflicts on the source branch and repeat the checks after any change.
4. Use a merge commit with a message such as `merge <branch> into main: <what changed>`. Direct commits to `main`, squash merges and rebase merges are prohibited.
5. Every merge into `main` is a new version, with no exception (owner's rule, v0.33.0): the PR raises `DPISTACK_VERSION` in `lib/common.sh` and the program version at the top of this file (and the program changelog, which keeps five entries), and right after the merge the tag `vX.Y.Z` and the GitHub release `vX.Y.Z` are made on the merge commit. A merge that does not change the version is not made; a version that was merged is never reused. The tag must be on `main` (12.1: a tag not on `main` is not published) and must equal `DPISTACK_VERSION` of the tagged commit. Since v0.26.0 the release is also what the panel's update check reads (`releases/latest`): a version without a published release (not a draft, not a pre-release) is never offered as an update. Releases and tags exist for every version (v0.2.0-v0.25.2 were added afterwards at the last commit of each version and marked "not latest").

6. Authorship (owner's rule, v0.32.0): every commit on every branch is authored and committed by the owner, `FlexEbat <52438328+FlexEbat@users.noreply.github.com>`. No other author, no `Co-authored-by` trailer, no tool or assistant named in the message. Set it before the first commit (`git config user.name FlexEbat`, `git config user.email 52438328+FlexEbat@users.noreply.github.com`); a commit made under another name is fixed with `git commit --amend --reset-author` before it is merged.
7. A one-off exception to rule 3 needs the owner's explicit word in that session (v0.32.0 was merged on the owner's word that the checks had passed, before the run finished); the exception is not a standing rule.

### 12.2 Security checks (`scripts/security.sh`)

A cheap local check with no network, the same in the gate and in CI. A red result closes a task the same way as a red `shellcheck`. It checks:

1. secrets in tracked files (GitHub tokens, AWS keys, private keys, Slack and Telegram tokens); with `gitleaks` present it runs that too;
2. `eval` and `bash -c` / `sh -c` over an assembled string in the code (lines that only print the `ExecStart=` of a unit are excluded);
3. `curl | sh` and `wget | sh`;
4. `chmod` with a write right for the group and others;
5. fixed paths in `/tmp`, `mktemp -u` and temporary names through `$$`: a temporary thing is created only through `mktemp` in a private directory;
6. `set -u` in every entry point;
7. CRLF line endings;
8. secrets in the arguments of `curl`: tokens and passwords are passed through `-K -` on stdin, so that they are not in `ps`.

What is already accounted for in the code and checked by tests: the Telegram token and the SMTP password get neither into the journal, nor into `events.jsonl`, nor into `--dry-run` (`tests/alerts.bats`); `sudo` allows the user `dpistack` only `dpistack`, and its arguments are checked against lists (`tests/ctl_basic.bats`, `tests/ctl_config.bats`); `sudoers` is checked with `visudo` before it is written; `panel.auth` keeps argon2id with permissions 0640; `config-write` does not update the render hash, so an edit from the panel is not overwritten by the installer. The `suricata -T` checks go in a private temporary directory, not in `/tmp`. The installer lock takes a free descriptor through `exec {fd}>`, with no `eval`.

Tests of the checks themselves: `tests/security.bats` puts every violation into a temporary repository and requires a red result, while a clean tree and repository pass.

- `shfmt` catches formatting;
- `shellcheck` catches quoting errors, unused variables, unsafe constructions;
- `bats` and `go test` catch the acceptance criteria.

Task 0 (the prototype) and task 25 (the README) do not touch the gate, except the check of links in 25.

---

## 13. The convention of text

**Language (v0.23.0).** The program is English only: messages, the menu, errors, the panel text, comments, commits, log records and the names in the API and the metrics. The README and the guides in `docs/` are written in English first and kept in Russian next to them (`X.md` and `X.ru.md`, each linking to its twin); both are changed together, and `tests/docs.bats` checks it. This file, `AGENTS.md`, `CONTRIBUTING.md` and `SECURITY.md` are English only. The generated references (`docs/configuration.md` and `docs/configuration.ru.md`) come from `scripts/gen-config-doc.sh` (the English hints live in `panel/web/modules/settings-model.js`, the Russian ones in `scripts/config-hints.ru`). There is no i18n layer in the program. (Before v0.23.0 everything a human sees was in Russian; the old Russian texts of the log below are translated.)

**Language of the panel (task 84).** From task 84 the panel interface is in English and Russian, chosen in the menu that the globe button opens (task 89); the theme is chosen the same way (task 90); the dictionary is `panel/web/i18n/ru.json`, and the English text is its key. The rest stays English only: the CLI, the installer, logs, the API, the metrics and this file.

Commits, Conventional Commits, a fixed format:

```
type(scope): summary
```

- `type` from the set `feat|fix|test|refactor|chore|docs`;
- `scope` from the set `installer|ctl|watch|panel|rules|suricata|ndpi|ntopng|evebox|metrics|access|tests|docs`;
- `summary` in the imperative, lowercase, no period, up to 50 characters;
- a body only to explain *why*, not *what*;
- commit as you go in small steps. Every commit passes `gate.sh` where possible.

Examples: `feat(installer): add idempotent suricata step`, `test(watch): cover drop rate counter reset`.

Rules of writing for all the prose of the project (commits, comments, README): the active voice, specifics instead of general phrases, no introductory turns, no long dash, no intensifying adverbs. A comment explains the reason for a decision, not retells the next line. Do not leave commented-out code. Before writing a README look at [https://docs.github.com/en](https://docs.github.com/en), [https://github.com/matiassingers/awesome-readme](https://github.com/matiassingers/awesome-readme), [https://www.makeareadme.com/](https://www.makeareadme.com/).

Other conventions: decisions marked "choose yourself" are taken by the developer and recorded in this file; when a contract is missing, stop and ask the owner (section 15); prefer ready-made solutions (packages, images, tools) to writing code from scratch; tests, CI/CD and security checks are part of the project (sections 11 and 12); merge a task branch or `dev` into `main` through a pull request after all checks pass and the behavior is verified (12.3); the version of the program in `lib/common.sh` and in this file change together; a token given for GitHub access is used for the session only and is never written into the repository, the remote URL or a memory file.

---

## 14. Definition of Done of one task

1. The acceptance criteria of the task from its entry in section 18 are met and checked by hand on a clean OS (stages 1-4: Ubuntu LTS; tasks 26-28: the environment named there).
2. The tests are written from the criteria, `scripts/gate.sh` is green.
3. For the tasks of the installer: the second run gives `no changes`, `--dry-run` changes nothing (checked by comparing the state of the system before and after).
4. There are no new files and abstractions beyond section 3.
5. There is no dead code: no unused functions, templates, schema keys, JS modules.
6. Commits by the convention of section 13.
7. This document is not changed (a change of a contract goes separately, through section 15). In practice the owner allows the developer to update this file for the decisions of a task and to record them in the log.

---

## 15. CONTRACT GAP

A config key, a `dpistack` verb, a metric, an EVE field or an endpoint is missing: work stops. Give the block and wait for an answer:

```
CONTRACT GAP
What is needed: <key/command/metric/field/endpoint>
Why: <which acceptance criterion is not met without it>
Proposed form: <the exact name, type, defaults>
What I do meanwhile: <a local stub in my task / wait>
```

Do not write code with an invented contract. Do not extend the key schema, the list of verbs of `dpistack`, the format of `health.json`, the list of metrics, the HTTP API on your own.

---

## 16. Rules of behavior in a session

- Think before code: name the assumptions, ask on ambiguity, show options instead of a silent choice.
- Simplicity: no features beyond what was asked, no abstractions for one-off code, no handling of errors that cannot happen.
- Surgical edits: do not improve or refactor neighboring working code. Every changed line follows from the current task.
- One task per session. Do not roll out everything at once.
- Run commands that change the system (`apt`, `dnf`, `iptables`, `systemctl`) only on a test machine or in `--dry-run`. Never change network rules or switch IPS on a host where the work goes over SSH without a rollback timer.
- The review goes in a second pass, after the task is ready, not in the same message in which the code was written.

---

## 17. Assumptions that need checking (not frozen)

The tasks are not listed here: the index of tasks, with what is done and what remains, is 18.0, and every task has its own entry in section 18 in the style of 18.20. This section keeps only the assumptions.

| # | assumption | confirmed in task |
| --- | --- | --- |
| A1 | The name of the bundle `dpistack` and all the derived paths of 4.2 | agreed by the owner before task 1 |
| A2 | Rechecked with Suricata 8.0.8 (D495) | closed |
| A3 | The `distro` and `oisf` packages may not contain `ndpi.so` | 0, 4 |
| A4 | The way to set the ntopng administrator password at install; until it is found, ntopng listens on `127.0.0.1` only and the installer prints a warning | 0, 5 |
| A5 | A full render of `suricata.yaml` instead of `include` additions (lists in `include` may be replaced, not merged) | 0, 2 |
| A6 | The Docker images `jasonish/suricata`, `jasonish/evebox`, `ntop/ntopng`, `victoriametrics/victoria-metrics`, `prom/prometheus` and their paths and volumes. For task 27 the accepted ones are `jasonish/suricata` (the command `--af-packet`, the config, rules and logs on the same paths as on the host), `jasonish/evebox` (the command `server -c /etc/evebox/evebox.yaml`), `ntop/ntopng:stable` (the config `/etc/ntopng/ntopng.conf`), `redis:7-alpine`; neither the image, nor the entry point, nor the volume path was checked against the image itself | 27 (accepted, not confirmed), 28 |
| A7 | The presence of the ntop and EveBox repositories for every supported OS | 5, 6, 26 |
| A8 | Closed (v5): EveBox and ntopng have no check mode, non-emptiness is checked (4.5) | closed |
| A9 | The retention mechanism of EveBox (`EVEBOX_RETENTION_DAYS`): a built-in setting or a periodic cleanup | 0, 6 |
| A10 | The source of the VictoriaMetrics and Prometheus binary for `native` and the check of the checksum. **Closed in v26:** the GitHub releases of the projects (`VictoriaMetrics/VictoriaMetrics`: `victoria-metrics-linux-<arch>-<version>.tar.gz` and `_checksums.txt`; `prometheus/prometheus`: `prometheus-<version>.linux-<arch>.tar.gz` and `sha256sums.txt`); the file names and sums were taken from the real releases, v1.153.0 and v3.15.0 are pinned (older than two weeks on 2026-10-18, a newer one is not taken). node_exporter (v1.12.1, taken the same way on 2026-10-25) follows the same rule; Grafana has no GitHub release, so its tarball sum is read from the vendor file next to it | 28 |
| A11 | The type of the license is chosen by the owner: GNU General Public License v3.0 (said by the owner on 2026-11-08; before that the repository held MIT). `LICENSE` holds the full GPLv3 text, Copyright (C) 2026 FlexEbat. Phosphor Icons stay MIT and are listed in THIRD_PARTY.md | 25 |

---

## 18. Review after every task

A separate session, after a task is ready and the gate is green. The task of the session is to look for problems, not to praise what was written.

The checklist:

1. The config keys, the `ctl` commands, the fields of `health.json`, the metrics, the endpoints match section 4 word for word. There are no extra ones.
2. Steps do not call system commands past `run`, package and service operations go through `os.sh` and `runtime_*.sh`.
3. All paths are built through `lib/paths.sh`.
4. Every step of the installer is idempotent, `--dry-run` does not change the system, `reconfigure` touches only the steps of table 5.3.
5. `dpistack-ctl` checks every argument against a list before acting. There is no `eval`, no substitution of user input into a command string.
6. Secrets (the panel password, `METRICS_TOKEN`, the Telegram token, SMTP) are printed nowhere and written to no log, except the single display in the final report.
7. The panel runs nothing except `sudo -n dpistack-ctl`, reads no files outside the list of section 3.
8. No false errors in normal situations: the rotation of `eve.json`, a reset of the `stats` counters, a quiet interface with no events.
9. The tests check the acceptance criteria, not repeat the implementation. For every criterion with a refusal there is a test of the refusal.
10. There is no dead code: unused functions, templates, schema keys, JS modules, CSS selectors with no markup.
11. No files and abstractions beyond section 3 have appeared.

The findings are fixed in the same session, then the gate is run again.

*A note: the reviews below record what was found and fixed at the time. `dpistack-ctl` in them is the name of the verbs program of that time (today the verbs of `dpistack`), and some limits mentioned (for example `MemoryMax=64M` of the panel unit) were removed later (v0.23.0).*

### 18.0 Index of tasks: done and remaining

One row per task. **Done** means the Definition of Done of section 14 was met; a task that is only partly done lists what is done and what remains, and the same two lists are in its entry below. The order is strict, from the top down, one task per session. A task is vertical: from a config key to a visible result. Task 31 was never used. Every task has an entry in the style of 18.20: `### 18.NN Task N: name (version)`, a table of findings (No, Severity, Finding, Fix) and an `Open:` paragraph for what is left. The entry of a task not yet done holds its specification and is filled in with the review when the task is done. The detail of the tasks without an entry is in the sections 4 to 12 (contracts) and in the git history.

| Task | Name | Status | Version | Detail |
| --- | --- | --- | --- | --- |
| 0 | the manual prototype | done | v0.1.0 | sections 4 to 12 |
| 1 | the skeleton | done | v0.1.0 | sections 4 to 12 |
| 2 | Suricata (IDS) from packages, EVE, systemd, logrotate | done | v0.1.0 | sections 4 to 12 |
| 3 | rules | done | v0.1.0 | sections 4 to 12 |
| 4 | nDPI and Suricata from source | done | v0.1.0 | sections 4 to 12 |
| 5 | Redis and ntopng | done | v0.1.0 | sections 4 to 12 |
| 6 | EveBox | done | v0.1.0 | sections 4 to 12 |
| 7 | access (localhost, lan, nginx), firewall | done | v0.1.0 | sections 4 to 12 |
| 8 | reconfigure, upgrade, uninstall | done | v0.2.0 | sections 4 to 12 |
| 9 | the install and reconfigure menu | done | v0.2.0 | sections 4 to 12 |
| 10 | `dpistack-ctl`, status, control, logs | done | v0.3.0 | sections 4 to 12 |
| 11 | `dpistack-ctl`, configs, rules, iface, reconfigure | done | v0.3.0 | sections 4 to 12 |
| 12 | the BitTorrent and HTTPS tests | done | v0.3.0 | sections 4 to 12 |
| 13 | the watchdog | done | v0.3.0 | sections 4 to 12 |
| 14 | alert channels | done | v0.3.1 | sections 4 to 12 |
| 15 | the persistent command `dpistack` and the control menu | done | v0.3.1 | sections 4 to 12 |
| 16 | the panel, the server, sign-in, security | done | v0.6.0 | 18.6 |
| 17 | the panel, the install and Overview | done | v0.7.0 | 18.7 |
| 18 | components and logs | done | v0.8.0 | 18.8 |
| 19 | the config editor | done | v0.9.0 | 18.9 |
| 20 | rules in the panel | done | v0.10.0 | 18.10 |
| 21 | EVE events | done | v0.11.0 | 18.11 |
| 22 | metrics, charts | done | v0.12.0 | 18.12 |
| 23 | the `/metrics` export | done | v0.13.0 | 18.13 |
| 24 | tests, alerts, interfaces in the panel | done | v0.14.0 | 18.14 |
| 25 | README and LICENSE | done | v0.15.0 | 18.15 |
| 26 | the RHEL family and SELinux (a required platform) | done | v0.16.0 | 18.16 |
| 27 | the Docker runtime | done | v0.17.0 | 18.17 |
| 28 | the metrics backend, VictoriaMetrics and Prometheus | done | v0.18.0 | 18.18 |
| 29 | IPS mode | done | v0.19.0 | 18.19 |
| 30 | the single file | done | v0.20.0 | 18.20 |
| 32 | no panel budget | done | v0.28.0 | sections 4 to 12 |
| 33 | runtimes, the matrix and the links | done | v0.28.0 | sections 4 to 12 |
| 34 | users, roles and permissions | done | v0.29.0 | sections 4 to 12 |
| 35 | the audit log and login history | done | v0.30.0 | sections 4 to 12 |
| 36 | backup and restore | done | v0.33.0 | 18.36 |
| 37 | the shell of the panel | **done.** Done: the corner, Build info, the look, readable Audit actions, the menu in groups, routes by hash, the folded menu. Top bar (host, state, mode, user menu, theme) in v0.38.0. The alert bell came with task 43 | v0.32.0, v0.32.1, v0.34.0, v0.38.0 | 18.35, 18.37, 18.49 |
| 38 | Overview v2, system health and topology | **done.** `GET /api/system`, host cards, interfaces table, state cards, warnings, alerts by severity, latest alerts, traffic graph, watchdog warnings, and the Network screen (the capture chain and the interfaces table); docker and systemd state is decided in D70 | v0.35.0 to v0.37.0, v0.39.0 | 18.38, 18.50 |
| 39 | Traffic Explorer | **done.** The Traffic screen: devices, applications, domains, connections, a text filter, one device in detail, a link to ntopng; built in the browser from `/api/eve` (flow, dns, tls), no new endpoint | v0.40.0 | 18.39 |
| 40 | the Events workspace and exceptions | **done.** Events: filters (address, rule, category, protocol, severity, domain, time), grouping, the events of one flow, the history of one rule, JSON and CSV export, Create exception; Exceptions screen; `dpistack exceptions`; `EXCEPTIONS_DEFAULT_DAYS` | v0.41.0 | 18.40 |
| 41 | Rules v2 | **done.** Counts per rule source, the history of updates, rule search by category, source, state and text, a check and editor of `local.rules`, the history of changes of a config file with a comparison | v0.42.0 | 18.41 |
| 42 | the IPS page | **done.** The IPS screen: readiness checks (mode, Suricata, queue rules, a listener on the queue, the confirmation timer), packet counters, drop rule counts, the latest blocked events, and the rule test (an offline replay in simulated IPS mode); `dpistack ips status\|test` | v0.43.0 | 18.42 |
| 43 | the Alert Center | **done.** Alerts of the watchdog and of Suricata with the states new, acknowledged, snoozed until, resolved; decisions with who and why; filters; the bell of the top bar; `dpistack alerts`, `alerts-state.json` | v0.44.0 | 18.43 |
| 44 | Settings v2 | **done.** Three columns, search, the standard and advanced levels, dimming of the keys that do not apply, details for every key, the staged change with a diff and a gated Apply, profiles; `settings profile`, `profiles.json` | v0.45.0 | 18.44 |
| 45 | security of the panel | **done.** The Security screen: the security check, your sessions (end one, end the others, sign everyone out), API tokens (read only or by role, expiring, shown once), the history of sign ins; `dpistack tokens` and `security check`, `api-tokens.json` | v0.46.0 | 18.45 |
| 46 | redesign of the panel | **done.** A new look ("Aurora NOC") for every screen, the chart kit, the new Overview, the shell; the lite edition removed | v0.47.0 | 18.53 |
| 47 | menu and help review | **done.** The install screen says what is wrong and what to do next; every key of a section has a hint; the control menu has submenus for what was command line only; `help`, `<command> --help`, `info`, the two-word spelling, "did you mean" and bash completion | v0.48.0 | 18.54 |
| 48 | input checks | **done.** Busy ports are found while the answers are given; the base tools come before the menu; a typed value is checked for its meaning, a saved file is not held to it | v0.49.0 | 18.55 |
| 49 | panel pass of 2026-11-15 | **done.** The Redis output, the period choice in Metrics, the Rules tabs, the custom rule templates, the Components cards, the note at the top, the quieter design and the colours | v0.50.0 | 18.56 |
| 50 | gate time | **done.** The bats suite runs as four parallel shards (`scripts/bats-shard.sh`, dealt out by file size) beside a `checks` job; `gate (ubuntu-24.04)` is a small job that needs both, so the name that the branch protection requires did not change. The whole CI run took 9 minutes on `24acb57` (16:52 to 17:01) against 39 on `fb997c6`; the release workflow has the same split | v0.51.0 | 18.58 |
| 51 | bounds of the Redis output | **done.** A stream bounded by `EVE_REDIS_MAXLEN`, the health check `redis.eve_stream`, the migration 0.51.0 that deletes the old list. A separate Redis database is not offered: Suricata has no such option | v0.51.0 | 18.59 |
| 52 | upgrade from the last release | **done.** An upgrade from a REAL earlier release in the test sandbox (`tests/upgrade_from_release.bats`, the CI job `upgrade`): the last published release is installed, then this tree migrates it through `migrate --yes` and through `update --yes`. | v0.51.0 | 18.60 |
| 53 | safer migration | **done.** A backup before an install that rebuilds a part (`migrate_backup`, the archive of `dpistack backup`), a progress line every minute during a source build (`heartbeat_start`), and the plan of the new version in the panel's Update dialog (`self-update plan`, `GET /api/update/plan`) | v0.51.0 | 18.60 |
| 54 | pending work in the panel | **done.** The watchdog check `migrate.pending` (warn while `migrate_needed`); the Overview shows it, and the check `redis.eve_stream`, as warnings | v0.51.0 | 18.58 |
| 55 | design pass, part two | **done.** Every screen opened at 390, 768 and 1440 px (a CI job `ui` and `scripts/ui-check/`, with sample events), the sideways scroll of Components on a phone fixed, the note kept at the very top and the floating menu below it on a phone, reduced motion was already in place; then the screens looked at one by one: Network, Traffic, Events and Backups (v0.51.1, 18.61), IPS and Settings (v0.51.2, 18.62) | v0.51.2 | 18.60, 18.61, 18.62 |
| 56 | small things | **done.** The selected Rules tab is kept for the session; three more templates (a file type over HTTP, a JA3 hash, many outward connections); `scripts/dev-tools.sh --check|--install` for the CI versions of shellcheck 0.9.0 and shfmt 3.8.0; Metrics keeps one day because the ring holds one day (the hint on the screen says so) | v0.51.0 | 18.60 |
| 57 | detection alerts leave the panel | **done.** A Suricata alert of a chosen severity reaches the delivery channels: the new channels `webhook` (JSON, Slack, Discord, ntfy) and `syslog` beside `log`, `tg` and `mail`, a severity threshold, a de-duplication window and an hourly limit | v0.52.0 | 18.73 |
| 58 | block from the program | **done.** `rules-sid` and `rules-group` `drop\|alert`, the verb `ips block\|allow` with its lists, the API routes, the lists and form on the IPS page, "Block source/destination" on Events, the Drop and Alert only buttons on Rules. The Rules screen switches a rule (search results) or a group to drop and back, and lists what drops (v0.53.1) | v0.53.0 | 18.73 |
| 59 | capture performance | **done.** `CAPTURE_THREADS`, `CAPTURE_TPACKET`, `CAPTURE_RING_SIZE`, `CAPTURE_BLOCK_SIZE`, `CAPTURE_CPUS`, `FLOW_MEMCAP`, `STREAM_MEMCAP`, `STREAM_REASSEMBLY_MEMCAP` and the offload switch `NIC_OFFLOADS_OFF`; the drop alert names the keys | v0.54.0 | 18.73 |
| 60 | your own pcap | **done.** `dpistack pcap analyze FILE` and an upload on the IPS screen show the alerts and the application protocols of a capture you bring | v0.55.0 | 18.73 |
| 61 | history and traffic intelligence | **done.** The daily roll-up, `report daily\|weekly`, `devices`, the new device message and the History screen; IP and domain blocklists are the `suricata-update` sources that `rules-sources` already enables; GeoIP is left out on purpose (D197) | v0.58.0 | 18.73 |
| 62 | alert state that does not lose alerts | **done.** `alerts-index.json` keeps one entry per rule, the Alert Center reads it with the tail of `eve.json`, `events.jsonl` is rotated | v0.57.0 | 18.73 |
| 63 | backup that looks after itself | **done** (v0.59.0). A schedule, retention, age encryption, a directory outside the state that `uninstall` keeps, a restore onto an empty root in a test; the upload in the panel is not done (18.76) | v0.59.0 | 18.73, 18.76 |
| 64 | TLS of the panel, self-signed certificates | **done** (v0.60.0). The panel serves HTTPS itself (`PANEL_TLS`) with a self-signed certificate that the program makes, renews and shows the fingerprint of; the nginx certificate is made the same way | v0.60.0 | 18.73, 18.77 |
| 65 | two-factor sign-in | **done** (v0.63.0). TOTP for the accounts of the panel with recovery codes, set up by the person in Account, taken off by the person or by a manager; opt-in per account (18.80) | v0.63.0 | 18.73, 18.80 |
| 68 | two-factor sign-in can be required | **done** (v0.64.0). `PANEL_2FA_REQUIRED=yes`: an account without a second factor sets it up at sign-in and has no session before; no way for the person to turn it off (18.81) | v0.64.0 | 18.81 |
| 69 | two-factor policy for the privileged accounts | **done** (v0.65.0). `PANEL_2FA_REQUIRED=privileged` covers only the accounts that may change the system (18.82) | v0.65.0 | 18.82 |
| 70 | the security check names accounts without a second factor | **done** (v0.66.0). A `two-factor` item in `security check` and on the Security screen (18.83) | v0.66.0 | 18.83 |
| 71 | HTTPS notice in the dashboard | **done** (v0.67.0). A pop-up with a blurred background, shown at each load of the page when it was not opened over https, closed only by a button after three seconds (18.85) | v0.67.0 | 18.85 |
| 72 | a grace period for the second factor policy | **done** (v0.68.0). `PANEL_2FA_GRACE_DAYS`: days after an account is created in which it may sign in without the factor the policy asks for (18.87) | v0.68.0 | 18.87 |
| 73 | "Why?" for a part that does not run | **done** (v0.69.0). `GET /api/diagnose/{id}` and a button on a stopped or failed card of Components (18.89) | v0.69.0 | 18.89 |
| 74 | a new design, a new Overview, a new sign-in page, a code editor for Configs | **done** (v0.70.0). Graphite and one accent, traffic by application, the system metrics folded behind a button, CodeMirror 6 for the config files (18.90) | v0.70.0 | 18.90 |
| 75 | the monitoring screens read by severity and size | **done** (v0.71.0). Events, Traffic and Metrics (18.91) | v0.71.0 | 18.91 |
| 76 | the Alert Center by severity, the phone width | **done** (v0.72.0) (18.92) | v0.72.0 | 18.92 |
| 77 | a way out from each warning, Network by size and state | **done** (v0.73.0) (18.93) | v0.73.0 | 18.93 |
| 78 | the review of the admin screens | **done** (v0.74.0). Logs by level, Settings list, one accent action, fixtures (18.94) | v0.74.0 | 18.94 |
| 79 | IPS and History with data | **done** (v0.75.0) (18.95) | v0.75.0 | 18.95 |
| 80 | Rules, Audit and Security with data, sign-in steps, interface and traffic history | **done** (v0.76.0) (18.96) | v0.76.0 | 18.96 |
| 81 | The traffic history in a directory of the panel, warnings by kind, config marks checked against real Suricata output | **done** (v0.77.0) (18.97) | v0.77.0 | 18.97 |
| 82 | The stored traffic history by device | **done** (v0.78.0) (18.98) | v0.78.0 | 18.98 |
| 83 | The interface history across restarts, a stop that waits for every save | **done** (v0.79.0) (18.99) | v0.79.0 | 18.99 |
| 84 | A Russian interface with a language switch | **done** (v0.80.0) (18.100) | v0.80.0 | 18.100 |
| 85 | A new design: Material Design 3 and liquid glass | **done** (v0.81.0) (18.101) | v0.81.0 | 18.101 |
| 86 | Multi-user panel: the gaps of task 34 | **done** (18.102): candidates 1 (ending another account's session) and 5 (lock) done in v0.84.0, 7 (concurrent edits) in v0.85.0, 3 (assigning) in v0.86.0, 6 (preferences) in v0.87.0 | v0.87.0 | 18.102 |
| 87 | GeoIP | **done** (v0.93.0) (18.103): the keys and sources in v0.88.0, the step, timer and watchdog in v0.89.0, the lookup and the Overview in v0.90.0, the databases card, Events and Traffic in v0.91.0, Update now, Countries in History and the day file `remotes` in v0.92.0, the files for ntopng and Suricata and `suricata_geoip` in v0.93.0 | v0.93.0 | 18.103 |
| 88 | Capture of a whole network: capture modes | **done** (18.104): visibility checks, gateway, bridge, tunnels and sender | v0.115.0 | 18.104 |
| 89 | The top bar with five controls and a menu of languages | **done** (v0.82.0) (18.105) | v0.82.0 | 18.105 |
| 90 | A menu of themes, like the menu of languages | **done** (v0.83.0) (18.106) | v0.83.0 | 18.106 |
| 99 | Metrics v2 | **done** (18.115). Host and four collapsible groups | v0.133.0 | 18.115 |
| 100 | Flow and alert store | **done** (18.117). Daily databases, retention and history queries | v0.134.0 | 18.117 |
| 101 | Events | **done** (18.118). EveBox parity for a single sensor | v0.135.0 | 18.118 |
| 98 | Tests v2 | **done** (18.114). Catalogue, history, daily schedule and custom probes | v0.132.0 | 18.114 |
| 96 | Alerts v2 | **done** (18.112). Inbox, ATT&CK matrix, rule coverage and notification delivery | v0.130.0 | 18.112 |
| 95 | Rules v3 | **done** (18.111). Templates, editor, live checks, per-rule counts and offline draft replay | v0.129.0 | 18.111 |
| 94 | Mode and Visibility | **done** (18.110). Mode, drop rule review, detection coverage, capture history, visibility checks and IDS presets | v0.128.0 | 18.110 |
| 93 | Account, Security and Settings: the moves of point 10, the health strip and impact chips | **done** (18.109): the sessions, tokens and sign ins are tabs of Account (v0.100.0) and so are the preferences (v0.101.0); Users and roles is a tab of Security (v0.102.0) Security has a standing HTTPS note (v0.103.0), Settings has About and updates (v0.104.0), a health strip and impact chips (v0.105.0), Account has a Profile tab (v0.106.0), Settings keys have a changed dot and Reset to default (v0.107.0), links to the screens (v0.108.0), category icons (v0.109.0) and the My activity tab (v0.110.0) | | 18.109 |
| 92 | Panel v2, the shell: the menu groups, the top bar, the pivot menu, the tooltip dictionary, the guided tour | **in progress** (18.108): the menu groups are done (v0.94.0), the tooltips and the help menu (v0.95.0), the search box (v0.96.0) and the first pivot menu (v0.97.0), the guided tour with the account preferences `tips` and `tour` (v0.98.0) and the one time range (v0.99.0) are done on `dev`; `main` stays at v0.94.0 for now | | 18.108 |
| 91 | Panel v2: a SIEM layout, tooltips, a tour, AI access, the migration of ntopng and EveBox | **planned** (18.107): wireframes and decisions D370 to D410; the work is proposed as tasks 92 to 108 | | 18.107 |

**Rules for the tasks not yet done.** Decided on the request of 2026-10-31 (`todo.md`), "choose yourself". General rules for all of them: (1) Nothing is shown that the program cannot really do: the IPS page does not say "dry run" unless a drop is really tested (task 42 calls what it does a "rule test"). (2) Every change of the system goes through a verb of section 4.5; the panel never writes outside `/var/lib/dpistack`. (3) Every action that changes something is written to the audit log (task 35) with the user, the time, the address and the result. (4) The permission of the user is checked in the panel for every route (task 34), the verbs trust the panel. (5) There are no resource budgets for the panel. (6) New screens follow the design of 9.1 and work in both themes.

### 18.1 The result of the full review (v7)

The review followed the checklist above: automatic passes (dead code, paths past `paths.sh`, system commands past `run`, unused keys and templates), fuzzing of the arguments of `dpistack-ctl` (metacharacters, empty values, unicode, numbers on the borders), reading the alert code, `common.sh`, `state.sh`, `schema.sh` and the workflows. Every finding is closed by a test from `tests/hardening.bats` or `tests/ci_config.bats`; the new tests were checked on the code before the fix, where they fail.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R1 | critical | `run` always returned 0: inside `if ! cmd` `$?` equals the result of the negation, so any `run ... \|\| return 1` in the steps did not fire and a failure of a package or service install passed silently | the return code is read right after the command |
| R2 | high | `atomic_write` on a write error (a full disk) still replaced the target with a truncated file | on an error the temporary file is removed, the target does not change |
| R3 | high | `state` was rewritten with no lock by the installer and the watchdog (lost updates: step marks, render hashes), keys were compared as regular expressions | writing under `flock`, keys are compared as text |
| R4 | high | free keys were not checked: `LAN_CIDR`, `NGINX_CERT`, `BPF_FILTER`, `HOME_NET`, `IFACES` could inject directives into the nginx config or YAML, and `TEST_HTTPS_URL` with `-o...` would become an option of `curl` (a file write as root) | the `SCHEMA_PATTERN` patterns (4.3), `curl` is called with `--` |
| R5 | medium | `config-write dpistack.conf` accepted secret keys and left them in a file with permissions 0644 | a refusal with code 3 |
| R6 | medium | `apt-get install -y` without `DEBIAN_FRONTEND=noninteractive` could stop at a debconf question | `os_detect` sets `DEBIAN_FRONTEND` and `NEEDRESTART_MODE` |
| R7 | medium | `ctl` changed configs without waiting for the installer lock | `ctl_lock` (waits up to 30 s) |
| R8 | medium | `NTOPNG_VERSION` and `EVEBOX_VERSION` are described in 4.3 but were ignored | `pkg_spec` pins the package version |
| R9 | low | `logs -n 08` was refused (octal notation), `-n 01750` passed the limit 1000 | decimal parsing, no more than six digits |
| R10 | low | alerts: the Telegram token was not escaped in the `curl` config, the list of recipients was expanded by a glob, `\r` was not stripped; the decimal values of the watchdog depended on the locale | escaping, `read -a`, `LC_NUMERIC=C` |
| R11 | high for CI | `trivy-action@0.28.0` does not exist (the tag `v0.28.0`): the job would fail; actions were not pinned by SHA; `actionlint` was downloaded and piped into `bash`; the release tag was not checked on `main`; SARIF from a fork would not upload | see 12.1 |
| R12 | low | three paths were defined past `lib/paths.sh` (`os-release`, the data directory of `suricata-update`, `libndpi`) | moved into `paths.sh` |

What stayed open:

- (closed in 18.3, R18) a common `apt-get update` once per run.
- A change of `*_VERSION` of an installed package does not reinstall it (4.3).
- (closed in 18.48, R203) the key `EVE_SYSLOG` was described in the schema but the code did not read it.
- `suricata.eve_fresh` relies on the modification time of `eve.json`, not on the mark of the last event: a quiet interface with `stats` on does not give a false alarm, with `stats` off the check gets `na`.
- The image of `actionlint` is given by a tag, not a digest.

### 18.2 The result of the repeated review (v8)

The gate before the fixes is green (223 bats). Every finding is closed by a test in `tests/hardening.bats`; the new tests fail on the former code.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R13 | high | `atomic_write` gave the target the permissions of the temporary file (0600): `evebox.yaml`, `ntopng.conf`, units, `logrotate`, the nginx and Suricata configs re-rendered by the installer lost their permissions; the packaged EveBox runs as the user `evebox` and could not read its config | an existing file keeps its mode and owner, a new one gets 0644, secrets and `state` pass the mode explicitly (`atomic_write <path> [mode]`, likewise `dry_run_write` and `write_rendered_file`); `sudoers` is written at once with 0440 |
| R14 | high | the steps did not pass on the error of `run`: a failure of `pkg_install`, of adding a repository, of `systemctl enable --now`, `git`, `openssl`, `ufw` passed, the step printed "done" or "partly applied", the install ended with code 0; `redis` wrote `done` after a failure | `\|\| return 1` in the steps `access`, `evebox`, `ntopng`, `redis`, `ndpi`, `suricata`, `rules`, `watch`; `run_apply` stops at a failed step |
| R15 | medium | `ntopng_repo_add` called `add-apt-repository -y universe` on Debian, which has no such component | the call only with `ID=ubuntu`; a failed download of `apt-ntop.deb` stops the step and removes the temporary file |
| R16 | medium | `config_snapshot_applied` rewrote `state` with no lock that `state_write_value` and the watchdog take (a lost update, R3 not fully closed) | the same `flock` on `state.lock` |

Not changed, stays open:

- `rules_register_sources`: `suricata-update add-source` for an already added source at a repeated `reconfigure` may return an error; so a failure is not made fatal.
- `suricatasc -c ruleset-reload-nonblocking` after a rules update: with a stopped Suricata the error is not fatal, left as it is.
- (closed in 18.3) the URL of the ntop.org repository for Debian.
- The window after R14: `check` after `apply` still allows "partly applied" for a hand-edited file (5.4).

### 18.3 Packages, build and CI (v9)

The open item of 18.1 about `apt-get update` is closed. Every finding is closed by a test in `tests/hardening.bats` (or `tests/ci_config.bats`); the new tests fail on the former code.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R17 | high | the defaults `SURICATA_SOURCE=source`, `NDPI_ENABLE=yes`, `NDPI_SOURCE=source` need a build, but no step installed compilers and libraries: on a clean image `autogen.sh` failed | `pkg_build_deps` before the build (5.5) |
| R18 | high | `apt-get update` was only in the steps `oisf`, `evebox`, `ntopng`: on a fresh image the `suricata` package of the distribution was not found; `upgrade` did not update the index and swallowed the `apt-get` error; a minimal image has no `curl`, `wget`, `gnupg`, `git` | `pkg_update_once` and `pkg_install_base` (5.1 step 4a) |
| R19 | medium | the ntop.org repository for Debian was built by number (`apt/12/...`), ntop.org has the path by the release name (`apt/bookworm/...`; Ubuntu by number, `apt/24.04/...`) | `VERSION_CODENAME` on Debian, an error on an empty value |
| R20 | medium | no package (`suricata`, `libndpi-dev`) or the OISF PPA not on Ubuntu: a failure in the middle of the install | a fall back to `source` with a message and a write into `dpistack.conf` (5.1 step 4a) |
| R21 | medium | Suricata from git needs Rust 1.85, Ubuntu 22.04 and 24.04 have 1.75 by default | `rustc-1.N` through `RUSTC` and `CARGO` (5.5) |
| R22 | medium for CI | four PRs from Dependabot (#4-#7) failed in `security` on `gitleaks-action` with no findings (the whole history of `main` and every branch are clean, checked locally with gitleaks 8.30.1) | a binary with SHA-256 instead of the action (12.1) |

Not changed, stays open:

- the ntop.org repository is taken from `apt` (development builds), not from `apt-stable`; there is no stable channel for Debian 13 and Ubuntu 26.04. The owner's decision. (Closed in 18.5, R33.)
- ntop.org needs the `contrib` component in `sources.list` for Debian; the installer does not add it (an edit of a system file), without it `apt` will not find `ntopng`. (Closed in 18.5, R34.)
- ntopng and EveBox from their repositories have no fall back to a build: Rust, Node and various dependencies are needed, building from source is not implemented; without a package the step stops with an error.
- the dnf family: `pkg_available` exists, the install and the build wait for task 26.

### 18.4 Real installs and the dnf family (v10)

The installer was run as root on Ubuntu 24.04 with a real `apt`, a build from source and a fake `systemctl`.

Checked on a real system: the path `SURICATA_SOURCE=distro` (Suricata 7.0.3, the rendered `suricata.yaml` passes `suricata -T`, `eve.json` is written); the default path (nDPI 4.14 and Suricata 9.0.0-dev from source with the nDPI plugin, the events `dns`, `tls`, `http`); a repeated `install` changes nothing; `status`, one pass of `dpistack-watch`, `uninstall --purge`.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R23 | high | a minimal image has no `ip`, and preflight called it before the packages were installed | 5.1 step 4a0 |
| R24 | high | `IFACES=enp2s0` by default, with another interface name `install -y` failed | auto detection, section 3 |
| R25 | high | the default build did not build: the nDPI plugin in Suricata master compiles only with nDPI 4.12 and 4.14, while by default nDPI master was taken (the document promised "a compatible version") | `NDPI_COMPAT_REF=4.14` |
| R26 | high | the nDPI plugin was installed into `/usr/local/lib/suricata`, while `suricata.yaml` points to `/usr/lib/suricata/ndpi.so`: "Bad plugin path" | `--libdir`, 5.5 |
| R27 | high | after `make install` there is no `classification.config`, `reference.config`, `threshold.config`: `suricata-update` and the start failed | `make install-conf`, 5.5 |
| R28 | medium | the pinned `NDPI_VERSION` and `SURICATA_VERSION` were compared with the SHA in the state as text and rebuilt at every run | a comparison of commits |
| R29 | medium | no `sudo`, `visudo` not found, the `panel` step failed | `sudo` in the base packages |
| R30 | low | `suricatasc` with a not yet running Suricata gave a false `ERROR` | reload only with a live socket |
| R31 | medium | on Debian 12 (Rust 1.63) the default did not build | a fall back to the package without nDPI, 5.5 |

Known limits:

- the whole dnf layer (section 5.1) was checked only by mocks in `tests/families.bats`: package paths, EPEL and CRB, `firewalld`, SELinux, the ntop.org repository. For `SURICATA_SOURCE=distro` on dnf it is unknown how the unit of the package picks the interface (in Fedora and EPEL it is `OPTIONS` in `/etc/sysconfig/suricata`), so on dnf the path `source` with an own unit is the reliable one;
- Debian 12 and 13, ntopng and EveBox on Debian: unavailable from the environment;
- an empty `SURICATA_VERSION` meant master (now `9.0.0-dev`, unreleased code); the decision about the latest release tag is the owner's (closed in 18.5, R32);
- the families `zypper`, `pacman` and `generic` (v0.22.0, section 18.23) work with the components in Docker only; a system without systemd is refused with code 3;
- after `uninstall --purge` the system user `dpistack` stays (closed in 18.5, R39).

### 18.5 The platforms Ubuntu, Debian, RHEL and stable versions (v11)

The approach changed: the project is a full one, not an MVP (section 1, item 11). The required platforms and the order of acceptance: section 2 and section 11 (in v12 by the owner's answers: Ubuntu LTS from 22.04, Debian from 12, Rocky and AlmaLinux from 8). The research (the documentation of OISF, ntop.org, EveBox, the packaging of Debian and Fedora) and builds on Ubuntu 24.04:

| No | Severity | Finding | Fix |
|---|---|---|---|
| R32 | high | by default Suricata `master` (9.0.0-dev) was built, unreleased code in a security system | `SURICATA_STABLE_REF=suricata-8.0.7`, checked by a build with nDPI 4.14 and the plugin on the stock Rust 1.75 |
| R33 | high | ntop.org was taken from the `apt` channel (nightly builds of `master`) | `apt-stable`, no fall back to `apt` |
| R34 | high | on Debian the ntop.org packages were not found without the `contrib` component | `apt_enable_component` |
| R35 | high | the RHEL family: the `oisf` path led to the Ubuntu PPA, the RPM unit took the interface from `-i eth0` | the COPR `@oisf/suricata-8.0` and `/etc/sysconfig/suricata` |
| R36 | medium | EveBox on the RHEL family: the repository was not added | `evebox-release.noarch.rpm` (source: the OISF tracker) |
| R37 | medium | `preflight` checked the Ubuntu PPA on any system and did not check ntop.org and EveBox | repository probes by the family and the chosen steps |
| R38 | medium | EOL releases and unknown systems started silently | `os_support_level`, `DPISTACK_ALLOW_UNSUPPORTED=1` |
| R39 | low | `uninstall --purge` left the panel user | `userdel` |
| R40 | high | a set of rules built for another version of Suricata (after changing master to 8.0.7) did not pass `suricata -T` ("Loading signatures failed"), and the `rules` step did not notice | the version of Suricata in the state (`rules.suricata_version`), on a change the step is applied again with `suricata-update --force` |
| R41 | medium | there was no way to quickly collect the output of a stand for analysis | the `diag` command (4.4) |

The actual behavior of the packaging that the code relies on (checked by the packages and the documentation): the unit of the Debian family runs `suricata -D --af-packet -c /etc/suricata/suricata.yaml`, the interfaces come from `suricata.yaml` (versions 6.0.4, 7.0.3 and 7.0.10); the RPM unit takes `$OPTIONS` from `/etc/sysconfig/suricata` and runs as the user `suricata`.

Known limits:

- Debian 12 and 13, Rocky and AlmaLinux 8, 9, 10: all the paths, `contrib` included, ntop.org `apt-stable/trixie` (the directory exists, the file `apt-ntop-stable.deb` is not confirmed), the OISF COPR, the EveBox rpm, `firewalld`, SELinux;
- Debian 12: Rust 1.63, so the package of Suricata 6.0 of the distribution without nDPI is chosen; a newer one can be had only from a backports package, and the installer does not connect backports;
- ntopng and EveBox from their repositories have no fall back to a build from source: with an unavailable repository the step stops, it can be skipped with `--skip`;
- `SURICATA_STABLE_REF` is raised by hand, but new releases are found and checked by a build by automation (12.4).

### 18.6 Task 16: the panel server (v13)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R42 | high | a password hash with `-m 16` is 64 MiB, while the panel has `MemoryMax=64M`: signing in would kill the process by the cgroup limit | `-m 14` in the installer and `ctl panel-passwd`, a ceiling of 32 MiB in the panel with a clear error, checks one at a time |
| R43 | medium | the pattern `GET /` conflicts with `/api/` in the Go 1.22 mux | the static files are registered as `/` with a method check inside |
| R44 | medium | `x/crypto` v0.33.0 was pinned because of the Go 1.22 minimum, but it is not the latest version | the minimum raised to Go 1.26, `x/crypto` v0.58.0, `x/sys` v0.49.0; `actions/setup-go` (pinned by SHA) added to `gate`, because Go on the runners may be older |
| R45 | low | a review of all 27 test files (300 bats tests and the Go tests of the panel): three tests checked nothing (`security.sh` on the repository itself, the first line of usage, the version format of `ctl version`), one looked for the URL `ntop.org` in the text of the sources although the same addresses are already checked through behavior, one panel test could not fail, and the Suricata choice test would break at every shift of the pin (it compared the literal `suricata-8.0.7`) | four tests removed, `ctl version` is compared with `lib/common.sh`, the Suricata choice test checks the format of the reference and the pair "pin and COPR series" with no literal. There are no tests with no checks and with `\|\| true` instead of a check |

Task 17 closed the unit (its budget check was removed in v0.28.0); gzip compression of the static files stays for the moment it becomes noticeable in size (9 KB now). `govulncheck` (12.2) is added as a separate step in `security.yml`, because it needs access to `vuln.go.dev`.

### 18.7 Task 17: installing the panel (v14)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R46 | high | the generated panel password was printed nowhere (criterion 1 of task 17): the flag `PANEL_PASSWORD_JUST_GENERATED` was set and not read, a person would not learn the password | printing next to `METRICS_TOKEN`, a test: shown once, lies nowhere in plain text, your own password is not printed |
| R47 | medium | the release archive did not contain `panel/`, so `PANEL_SOURCE=build` from the archive could not build the panel | `panel/` added to the archive in `release.yml` |
| R48 | high | in `nginx` mode nginx listened on the public port on all addresses, and ntopng, EveBox and the panel wanted the same port on `127.0.0.1`: the second `bind` fails with `EADDRINUSE`, the `nginx` mode could not work | the variant "the service on `PORT+10000` on loopback, nginx on `PORT`": needs no new key and does not depend on the IP of the host; the rule `access_backend_port`, the config check (a port no more than 55535), `preflight` checks both ports, the watchdog looks at the port of the service, tests. Rejected: `listen` on a specific address (the IP of the host changes, several interfaces) and new keys for the ports of backends (they bloat the schema) |
| R49 | medium | `PANEL_SOURCE=prebuilt` from the archive had nothing to rely on: the archive held no ready binary, and `build` needs Go 1.26, which is not in the packages of LTS distributions | the release archive carries binaries for amd64 and arm64; `PANEL_SOURCE=auto` (the default) takes a ready one, else builds: from the archive it works without Go, from a clone with Go it builds |

**Open questions:**

1. The `nginx` mode with the new ports is covered by tests on mocks and `nginx -t`.
2. The build of the release with binaries is checked only on a real tag `vX.Y.Z`; before a tag the step does not run.

### 18.8 Task 18: components and logs (v16)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R50 | high | `ctl logs --follow` cannot be closed by a signal: the panel is not root, and `sudo` keeps the process as root, `kill` gives `EPERM`, `journalctl` would keep running after the browser left (criterion 4) | closing stdin: the key `--until-stdin-closed`, the test is confirmed by a mutation (without closing stdin it fails) |
| R51 | medium | a background command in a non-interactive bash gets stdin from `/dev/null`: `cat` saw the end of input at once and cut the stream | an explicit `<&0`, a test on `ctl` |
| R52 | medium | stopping the panel from the panel would kill the process before the answer is sent | the command after the answer (202), a second confirmation is required for `restart` too |


### 18.9 Task 19: the config editor (v17)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R53 | medium | `ctl` had no "check only" mode, and the button "Check" needs a check with no write | `config-write --check`, a test on `ctl` |
| R54 | medium | a refusal of `ctl` lost the words of the checker: they go to stdout, while `ExitError` kept only stderr | `ExitError.Output`, `output` in the answer |
| R55 | low | saving with `suricata -T` takes longer than the common timeout of 15 seconds and longer than the `WriteTimeout` of the server | a separate write timeout of 3 minutes and extending the deadline of writing the answer |
| R56 | low | some of my first Go tests checked the behavior of the fake `ctl`, not the code of the panel | removed: the guarantees "the file is not changed" and "a rollback restores the backup" are checked by the bats tests of `ctl` |

Open: "Roll back" without a backup gives a `ctl` error with code 1, and the panel shows it as 500 with a clear text; there is no separate code for "no backup" in the `ctl` contract.

### 18.10 Task 20: rules in the panel (v18)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R57 | medium | `rules-sources list` does not show which source is enabled, and the screen needs the buttons "Enable" and "Disable" by state | `rules-sources list --enabled` (`list-enabled-sources`), a test on `ctl` |
| R58 | medium | `suricata-update list-sources` prints color codes into a pipe too: a source name with them can be neither shown nor sent back | the codes are stripped at parsing, a test with real codes |
| R59 | medium | the reason of a failure of `rules-update` was lost: `suricata-update` writes to stderr, while `ExitError.Message` keeps only the line that `ctl` itself printed | the output of the tools is collected into a temporary file and goes to stdout (the last 40 lines), tests of both failures (`suricata-update` and `suricata -T`) |
| R60 | medium | killing `ctl` when the browser leaves would skip the rollback of the set of rules | the update is started with no binding to the request, the result stays in the memory of the panel |
| R61 | low | `nginx` cuts an answer longer than 60 seconds, an update may take longer | the screen polls the state after a break and shows the result |
| R62 | low | the time of the file of the set is not the time of the update: with no changes `suricata-update` does not touch the file | the time and the result are kept in the panel |
| R63 | low | a screen error found in jsdom: after a failed search the query was remembered and repeated after every edit, wiping the message | only a successful search is remembered, the fields are cleared by the result of the edit, not by the text of the error |

Open: after a restart of the panel "the last update" is empty until the button is pressed (the panel does not see the updates of the timer; to see them a `ctl` command or writing the time into `state` is needed, this is a decision for the next task or a question to the owner). The list of groups shows only those written into `enable.conf`: `ctl` has no list of all the groups of the set, a new group is entered by name.

### 18.11 Task 21: EVE events (v19)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R64 | medium | one common ring would push the rare `alert` out with a stream of `flow`, and "the last 50 alerts" would be empty | a ring per type (500), no more than ten types, 5000 together |
| R65 | medium | a file renamed at rotation loses its tail if one goes to the new one at once | reading the old file to the end through the open descriptor, then the switch (a test with a new file whose size is larger than the old offset) |
| R66 | medium | a reader that stood idle for long would read gigabytes, violating "the file is not parsed whole" | catching up no more than 4 MiB from the end, a test on 8 MiB appended |
| R67 | medium | `EVE_FILE` in the schema did not affect the `panel` step: `reconfigure` would not render the unit again, and the panel would go on reading the file (or not reading it) the old way | the `panel` step added to the key, a bats test on `reconfigure` |
| R68 | low | with `EVE_FILE=no` an empty list would look like "no events" | the answer `available: false` with a reason, the screen writes it and turns the buttons off |
| R69 | low | a screen error found in jsdom: a stream event was inserted into the table twice | one insertion |

Open: event types beyond ten are not stored (the panel does not show them; the full parsing stays with EveBox).

### 18.12 Task 22: metrics and charts (v20)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R70 | medium | a point taken in the same second as the request stuck into the last bucket of the grid together with the previous one and got a double weight (found by the recovery test: the grid after a restart did not match the old one) | the grid covers `(now-period, now]`, a point at the end goes into its own bucket, nothing extra is glued |
| R71 | medium | the cumulative Suricata counters after a restart would give a negative rate | a reset skips the interval and redefines the base, a test on five cases (drops alone included) |
| R72 | high | the panel cannot write `metrics.json`: the state directory belongs to root, and giving it write access means letting it replace `health.json` and `state` | the installer creates one file for the panel user, nothing else is handed over (a bats test checks that the owner of the other files does not change); an in-place write |
| R73 | low | "zero CPU with no tabs" and a ring for a day are incompatible literally | the decision is recorded above: one tick per 30 seconds, no polls |
| R74 | low | an unreadable RSS would be drawn as zero | an unknown value is `null`, a test |
| R75 | low | an unavailable series looked like a flat line near zero | `available: false` with a reason in the answer, words instead of a chart on the screen (jsdom) |

Open: `cpu` and `rss` belong to the panel, not to Suricata (the panel has no right to read the Suricata process, section 3); a power loss in the middle of writing `metrics.json` costs an hour of history; on the 24-hour grid a bucket of 8 minutes smooths short peaks. The Prometheus metrics (task 23) are built from the same data.

### 18.13 Task 23: the `/metrics` export (v21)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R76 | high | `install.sh install --dry-run` printed `METRICS_TOKEN` in plain text: the line went before the `DRY_RUN` check, while the token did not exist on disk | the print is removed from the summary, the report shows the token only after a real install, a bats test on dry-run (neither the value, nor `credentials:`, nor a token file) |
| R77 | high | a bare token without the word `Bearer` was accepted: `CutPrefix` without a prefix returns the whole string (found by a test) | the scheme is required, the comparison ignores the case of the word `Bearer`, a test on seven wrong headers |
| R78 | medium | a `reconfigure` that turned `METRICS_EXPORT` on created a token and showed it nowhere | the report is called after `reconfigure` too, a bats test |
| R79 | medium | the token cannot be given to the panel by a flag (visible in `ps` and in the unit) and cannot be read from `secrets.conf` (it holds other secrets, `0600 root`) | a separate token file `0640 root:dpistack`; `METRICS_TOKEN` now affects the `panel` step, so that the file and the unit are updated on a change |
| R80 | low | a panel with an unreadable token file would silently serve `/metrics` unprotected or not serve it | the panel does not start while the requested token file is unreadable or empty |
| R81 | low | `install --dry-run` wrote `/etc/dpistack/panel.auth` and printed the generated panel password (so it was before task 23 too; `panel_password_apply` was called before the `DRY_RUN` check) | **fixed in v23**: with `--dry-run` `panel_password_apply` exits at once, the password is not generated, the file is not written, `argon2` is not installed; the bats test (neither `panel.auth`, nor the line "Panel password created", nor the given `DPISTACK_PANEL_PASSWORD` in the output) fails without the fix |

Open: the data of the metrics backend in `dpistack_disk_free_ratio` (task 26); `promtool check metrics` is not run in CI (the check is by an own strict parser of the format in `metrics_export_test.go`; if `promtool` is in `PATH` the test runs it too); `dpistack_eve_events_total` undercounts events for the periods when the panel did not read the file (more than 4 MiB at a time).

### 18.14 Task 24: tests, alerts, interfaces (v22)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R82 | high | `-tests-file` was passed by the unit only together with the `/metrics` token (task 23): with `METRICS_EXPORT=no` the Tests screen would not find the file and "the last result" would always be empty | `-tests-file` and the new `-events-file` are now always passed, a bats test checks them with `METRICS_EXPORT=no` |
| R83 | medium | `ctl test` returns code `1` when a test failed: the ordinary error parsing would give 500 instead of a line with `fail` and a reason | code `1` with an array in the output is an answer 200, a test with a failed test (the mutation "count `1` as an error" breaks it) |
| R84 | medium | a test or a `reconfigure` killed in the middle by closing the browser could leave a test rule or a half applied config | a start with no binding to the request, one at a time (409) |
| R85 | low | found by jsdom: after a request the "Remove" button of the only interface turned on again (`setBusy(false)` turned on all buttons) | the "last" mark is kept in the button and survives the blocking |
| R86 | low | found by jsdom: after a failed change of an interface, re-reading the list at once erased the error message | after a failure the list is re-read keeping the error |
| R87 | low | the Tests screen appended buttons to the container at every opening, they doubled | the container is filled anew |

Open: the interfaces block is on the Components screen, not a separate screen; `events.jsonl` grows with no limit (its rotation is not in the section, only the tail is read).

### 18.15 Task 25: README, LICENSE, the example config and R81 (v23)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R88 | medium | `dpistack.conf.example` lacked `SURICATA_VERSION`, `NDPI_VERSION`, `NTOPNG_VERSION`, `EVEBOX_VERSION`, and `NTOPNG_IFACES` had `enp2s0` instead of "as `IFACES`" (empty): the example diverged from table 4.3 and the schema (found by the new check script) | the keys added, the default fixed, `scripts/check-conf-example.sh` in the gate and in `tests/ci_config.bats` (mutations: a missing key, another default) |
| R89 | low | the description of the "quick install" in the README draft did not match the menu (no Suricata source and password, the install starts by a separate item) | fixed by section 5.0; the README does not promise what the menu does not do |
| R90 | low | an example `scrape_config` with `credentials` pushes toward a token in a config file | in the README `credentials_file`, in the report of the installer the former form (the token is shown there once) |

Open: A11 (the license) without an answer from the owner, stays MIT.

### 18.16 Task 26: SELinux, firewalld, COPR by OS version (v24)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R91 | high | with `Enforcing` nginx could not listen on `NTOPNG_PORT` (3000 is `ntop_port_t`), `EVEBOX_PORT` and `PANEL_PORT`: `httpd_t` may use only `http_port_t`; `setsebool httpd_can_network_connect` does not solve this | `semanage port` for the three ports in `nginx` mode, a test on the calls and on a repeat with no extra `-a` |
| R92 | high | in `nginx` mode ntopng listens on `PORT+10000`, while the policy lets `ntop_t` use only 3000 and 3001 | `ntop_port_t` for the service port if it is neither 3000 nor 3001 |
| R93 | medium | `FIREWALL_MANAGE=auto` with a stopped `firewalld` tried `--permanent` and `--reload`, and the `access` step failed in the middle of the install | the check `firewall-cmd --state`, a message and a skip, a test (the mutation of the check breaks it) |
| R94 | medium | a file moved by `mv` from another directory keeps a foreign label (this is how `ctl config-write` writes from the `staging` directory), and Suricata would not read it | `restorecon -F` after the replace in `atomic_write`, a pass `restorecon -RF` at the end of `install` and `reconfigure`, tests (the mutation of `atomic_write` breaks a test) |
| R95 | medium | `preflight` checked the page of the COPR project, not the build for the OS version: a new Rocky release with no chroot failed already at `dnf copr enable` in the middle of the install | a probe of the repo file of its own chroot, code 3 and a reason with the name of the chroot before the first step, three tests |
| R96 | low | the stub `curl` could not fail selectively, so no test checked a refusal of one repository | `MOCK_CURL_FAIL_MATCH`; the stub `firewall-cmd --state` is driven by `MOCK_FIREWALLD_STATE_EXIT` |

Open: criterion 1 (tasks 2-7 on Fedora and a RHEL-compatible host) is not done; services started before the final `restorecon` pass could have started with a wrong label; the probes of `ntop.org` and EveBox do not check by OS version (their repo files do not depend on the chroot).

### 18.17 Task 27: the Docker runtime (v25)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R97 | high | `suricata_check_set` in `dpistack-ctl` checked `suricata.yaml` and the rules with the host binary: with Suricata in a container there is none, and every edit from the panel answered "suricata is not installed" (code 4) | the check in the container with the check directory on `/dpistack-check`, a test on the call |
| R98 | high | `rules-update` and the `rules` step reloaded the rules with the host `suricatasc`: with a docker Suricata there is none, and the socket is in the container | `suricata_reload_now` and `docker_suricata_reload` (`exec -T`), a test |
| R99 | medium | the BitTorrent replay ran the host `suricata` and with a docker Suricata said "not installed" instead of a reason | a skip with a reason and a test |
| R100 | medium | by default `NDPI_ENABLE=yes`, while the nDPI plugin does not get into the container: a Suricata in docker would silently work without it | `preflight` with code 3 and the text `set NDPI_ENABLE=no` |
| R101 | medium | docker without the `compose` plugin would find the error only at `up -d` in the middle of the install | `docker compose version` in `preflight`, code 3 |
| R102 | low | `docker` creates missing volume directories as root, and a host service could not write there | the directories are created before `up -d` |

Open: a move of docker to native and back was closed in v0.20.2 (R139); the metrics backend in docker waits for task 28.

### 18.18 Task 28: the metrics backend (v26)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R103 | high | `METRICS_RETENTION=6m` and a bare number mean different things: VictoriaMetrics reads them as months, Prometheus `m` as minutes; "6m" would give a retention of six minutes | with a backend only `h`, `d`, `w`, `y` are accepted, a test |
| R104 | high | the data of the backend in `/var/lib/dpistack` would disappear at `uninstall` without `--purge`: it removes the state directory whole, against the requirement "`none` does not delete data without `--purge`" | the data in `/var/lib/dpistack-metrics`, `--purge` removes it separately, a test |
| R105 | high | the token file appears at the `panel` step, while the `metrics` step goes earlier: Prometheus does not start with a missing `credentials_file` | the user `dpistack` and the token file are prepared by the `metrics` step, a test on the content and the owner of the calls |
| R106 | medium | `install -d -o dpistack-metrics` fails while the user does not exist (in tests `useradd` is a stub); a common trick of the `panel` step | `install -d` and a separate `chown` |
| R107 | medium | `scrape.yaml` lies in the state directory: without the traverse right the backend user would not read it | `chmod o+x` on the directory (the listing stays closed), the file `0644` with no secrets |
| R108 | medium | in `lan` the backend port would listen on 0.0.0.0 but would not be opened in the firewall | the port added to the `LAN_CIDR` rules, a test |
| R109 | low | `shfmt` rewrites the key `[vm-amd64]` of an array as arithmetic, a key in the reference of checksums broke | keys `vm_amd64` and the like |

Open: VictoriaMetrics and Prometheus have no update through `upgrade` (the version is pinned in the code); with `ACCESS_MODE=nginx` the backend is reachable locally only, TLS and access to it from outside through nginx are not set up.

### 18.19 Task 29: IPS mode (v27)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R110 | high | the `suricata` step did `enable --now`, and a repeated run with a changed config or unit did not restart Suricata: a change from `IDS` to `IPS` would not take effect | a restart when the config already existed (`was_configured`); the first install stays with one `enable --now` |
| R111 | high | NFQUEUE rules without `--queue-bypass` would cut the network when Suricata stops (criterion 3) | the only rule of the `DPISTACK` chain goes with the flag, a test checks every NFQUEUE rule in v4 and v6 |
| R112 | high | the unit of the package starts Suricata with `-D` and `--af-packet` in `ExecStart`, for `-q` it cannot just be complemented | a drop-in with an empty `ExecStart=`, `Type=simple`, `PIDFile=` and `-q 0`; for `ids` and `afpacket` the drop-in is removed |
| R113 | high | an unconfirmed switch survived a reboot: the transient timer disappears, while the mode stays `ips` | `fw restore` at boot sees `mode.pending` and rolls back |
| R114 | high | if the timer could not be started, the host would stay in `ips` with no rollback | an immediate return to `ids` and code 1, a test |
| R115 | medium | a confirmation after the time would race with the rollback | `mode-confirm` after the time refuses with code 3 |
| R116 | medium | `IPS_NFQ_CHAINS` was checked only by a pattern: `FOO` would reach `iptables` | a membership check of `INPUT`, `OUTPUT`, `FORWARD` in `config.sh`, a test |
| R117 | medium | the panel API switched to IPS without a confirmation, the browser dialog could be bypassed by a direct request | `acknowledged: true` is required, a test |
| R118 | low | `ips` with Suricata in docker would configure nothing (NFQUEUE and `copy-mode` are not set in a container) | a refusal at the config check |

Open: Suricata under NFQ starts without `--user`, that is, as root; on systems without `iptables` (only `nft`) the mode is unavailable; the `drop` rules are written by the user (`drop.conf`), IPS without them behaves like IDS.

### 18.20 Task 30: the single file (v28)

| No | Severity | Finding | Fix |
|---|---|---|---|
| R119 | high | after unpacking `SCRIPT_DIR` points to a temporary directory, and the search for the panel (`dpistack-panel-linux-<arch>`, `panel/`) in `step_panel.sh` and `preflight` would stop seeing the files next to the downloaded `dpistack-install.sh` | `ORIGIN_DIR` (`SCRIPT_DIR` by default, for the built file the directory of the file itself), a test on finding the panel next to it |
| R120 | high | a heredoc with a terminator inside a source or with no final line break would silently change the embedded file | the build refuses, both cases in a test |
| R121 | medium | `tests/data/bittorrent.pcap` is binary: in a heredoc it would be spoiled | base64, a test compares the file after an install with the original |
| R122 | medium | `selfinstall` takes the copy from `SCRIPT_DIR`: without `tests/data` in the build the `verify` step would not find the pcap | `tests/data` is part of the content (as in the payload of `selfinstall`) |
| R123 | low | the temporary directory would stay after an exit or an error | `trap ... EXIT`, a test |
| R124 | low | the output of the file could depend on the build time and the path | the order `LC_ALL=C sort`, no times and no paths: two builds match byte for byte |

Open: `release.yml` does not put `dpistack-install.sh` out as a release asset; a run from a pipe gets no menu input; the size of the file is about 400 KB and grows with every task, it must be updated after any change of `install.sh`, `lib/`, `templates/`, `bin/` and `tests/data/` (the gate will remind).

### 18.21 The full review after task 30 (v29)

Checked in a sandbox: a real Ubuntu 24.04, a kernel with NFQUEUE, Suricata 7.0.3 from the package, two network namespaces, the real `ips_fw_apply` and `ips_fw_remove` of `lib/ips.sh`. `go vet` and `go test ./...` passed in a temporary copy with Go 1.22 and `golang.org/x/crypto` from the Ubuntu packages.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R125 | high | `install.sh install --set` (and `--config`, `--only`, `--skip`) without a value hung forever: `shift 2` with one argument left shifts nothing | `require_value`: code 2 and a hint; a test with `timeout` (fails on the old code) |
| R126 | high | `uninstall --dry-run` really deleted `dpistack.conf`, the secrets, the state and the copies of the program (`rm` without `run`) and printed "done" | in dry-run only the list of actions, nothing changes; a test |
| R127 | medium | `--dry-run` wrote the hash of a file it did not write: the next real run counted the existing file as hand-edited and did not update it | the hash is not written with `DRY_RUN=1`; a test |
| R128 | medium | the steps of `reconfigure` went in the order of an associative array, not of the pipeline (`access` could run before `suricata`) | `CONFIG_AFFECTED_STEPS` in the order of `STEPS_ORDER`; a test |
| R129 | high | `curl \| bash install` on a live terminal answered "no terminal for the menu": `have_input_source` looked only at `-t 0`, though the menu reads `/dev/tty` | a check of an openable `/dev/tty` (`DPISTACK_TTY_DEV` for tests); three tests, checked on a pseudo-terminal |
| R130 | medium | after a failed switch of the mode the screen re-read the mode at once and erased the error message (the same class as R86) | `load(keepError)`; 12 tests of the screen on `node --test`, a test fails on the old code |
| R131 | medium | a failed rollback service stayed loaded under the same name, and the next `systemd-run --unit=...` refused | `systemctl reset-failed` in `mode_cancel_timer`; a test on the order of calls |
| R132 | low | `tests/ctl_basic.bats` depended on the packages of the host: a real `suricata` package overrode the fake binary | a stub `dpkg-query` in the test |
| R133 | high | the unit of the periodic rules update ran only `suricata-update`: the file was updated, while the running Suricata held the old rules until a restart | `ExecStartPost=-.../dpistack-ctl reload suricata` (the same for native and docker), `step_rules_check` sees an old unit without this line; a test |
| R134 | high | a rebuild of Suricata from source (a new release) ran `make install-conf`, and the stock `suricata.yaml` wiped the rendered one; the protection against hand edits took the stock file for a hand edit and left it | `install-conf` only at the first build, when `suricata.yaml` does not exist yet; a test |
| R135 | medium | `PANEL_SOURCE=prebuilt`: `dpistack reconfigure` from the installed copy did not find the ready binary next to the script, `panel_bin_current` said "outdated", the install failed | without a ready file next to it the installed panel counts as current; a test |
| R136 | medium | a non-numeric choice in the menu (`zz`, `1 2`) reached the arithmetic `$((10#...))` before the check and broke the whole menu with a bash error | the number is checked by a regular expression before the arithmetic; two tests (fail on the old code) |
| R137 | medium | a new pinned version of the metrics backend was written into the state, while the binary was not downloaded again (only `-x` was checked): the old version ran as the new one | on a change of the marker (version or runtime) the binary is downloaded again; a test fails on the old code |
| R138 | high (for tests) | 51 checks of the form `! command` stood not as the last line of a test, and bats silently ignores such a negation: among others "the token and the password are shown nowhere" (alerts, ctl_config, metrics, panel), "nothing was downloaded", "other people's chains are not touched" were not checked | all turned into `if command; then false; fi`; a test in `ci_config.bats` does not let new ones appear; the checks `^curl ` in the metrics tests were narrowed to downloading the backend (before, the broken check itself rescued them, real `curl`s of repository checks fell under the pattern) |
| R139 | high | a change of the runtime (native <-> docker) for suricata, evebox, ntopng, redis did not stop the previous instance: a container survived the move to native (compose no longer describes it, `restart: unless-stopped`), a package unit survived the move to docker, and the new instance could not take the port | `runtime_release_docker` (`compose rm -fsv`, only if the container runs) and `runtime_release_native` (`systemctl disable --now`, only if the unit is active) before the new instance starts; three tests, two fail on the old code |
| R140 | low | the name of a rules source, group or interface that starts with `-` went to `suricata-update` and `ip` as an argument and would be read as an option (a trust border: the panel user calls `dpistack-ctl` through sudo as root) | the first character of a name is a letter or a digit only; a test |
| R141 | low | the log stream of the panel replaced only `\n` in a log line: a lone `\r` also breaks a line in an event stream, and a log line (text from the network gets into the journal) could start its own field `event:` or `id:`; the text of the error in an `error` event was not cleaned at all; the name regular expressions in the panel allowed a leading `-`, while `dpistack-ctl` after R140 refuses | `sseOneLine` for data and for the text of the error; the names in the panel with the same first-character rule; a Go test on five lines with `\r` and `\n` (fails on the old code) |
| R142 | medium | numbers with a leading zero in the menu (`08`, `09`) gave a bash arithmetic error "value too great for base", and `010` chose item 8 (an octal number): the section screen, the quick install (interfaces), the components screen | `10#` in all the places that parse a number; a test fails on the old code |
| R143 | medium | the value of an integer key with a leading zero (`WATCH_DISK_WARN_PCT=08`) passed the check (an arithmetic error in `(( ))` gave "false", that is, "in range"), was saved as `08` and broke later calculations (`dpistack-watch`), and `010` was checked as 8 | an integer with no leading zeros, otherwise a refusal with a clear phrase; a test |

**"Choose yourself" decisions:** Suricata in NFQ mode gets `--user suricata --group suricata` only when the user exists and owns the log directory (the RPM layout, where the unit starts with `--user` anyway); otherwise it stays root, like in the Debian and Ubuntu package where this user does not exist. The queue is bound before dropping privileges: checked with a real NFQUEUE (the process runs as an ordinary user, the queue is alive). `mode ips` warns when there is neither a `drop` or `reject` rule in `local.rules` nor a line in `drop.conf`: it was checked that an `alert` rule does not block traffic. `dpistack-install.sh` and the panel binaries are put into the release with SHA-256 sums and an attestation of the origin. The tests of the panel screens go through `node --test` with no dependencies (fake timers, plain objects instead of elements), in the gate when `node` is there.

**Checked with a real NFQUEUE:** a `drop` rule blocks, a rule without `drop` lets through, with a stopped Suricata `--queue-bypass` lets traffic through, `ips_fw_remove` leaves clean chains.

**Open:** on systems without `iptables` (only `nft`) the mode is still unavailable; the `ufw` and `firewalld` rules that `access` added are not removed at a change of the access mode and at `uninstall`; after `uninstall` a running Suricata stays in NFQ mode until a restart. (The items about `nft`, the firewall rules, and the NFQ mode after `uninstall` and the unit order were closed in 18.22.).

### 18.22 The review continued and closing the open items (v30)

Checked in a sandbox: a real Ubuntu 24.04, Suricata 7.0.3 from the package (a real NFQUEUE and a real `suricatasc`), a real logrotate, `nft`, `systemd-analyze verify`, Go 1.27.3 (from conda-forge, fits `go 1.26.0` in `go.mod`, the dependencies `x/crypto` v0.58.0 and `x/sys` v0.49.0 from GitHub).

| No | Severity | Finding | Fix |
|---|---|---|---|
| R144 | high | `logrotate.tpl`: `create 0640 root root` made the new `eve.json` `root:root 0640` after the first rotation: the panel and EveBox lost read access, and Suricata running as `suricata` (RPM) could not open the file again. Reproduced with a real logrotate | `create` with no parameters: the owner and permissions of the former file; a test |
| R145 | high | on Debian and Ubuntu there is no group `suricata`, while the panel and EveBox read `eve.json` through it (sections 4.2 and 9); the installer made `eve.json` `root:root 0640`, so only root could read it | `suricata_log_access`: the group is created (`groupadd --system`), the log directory, if it belongs to root, gets the group `suricata` and `2750` (setgid: files after rotation inherit the group), `eve-log` writes `filemode: 0640` (checked with a real Suricata); a directory of a user (RPM) is not touched; two tests |
| R146 | high | the command socket: the stock `suricata.yaml` creates `/var/run/suricata-command.socket`, while `dpistack-ctl reload` and the rules step waited for `/run/suricata/suricata-command.socket`: reloading the rules on the fly silently did not work (checked: a real Suricata created only the first socket). `postrotate` called a hard-wired `/usr/bin/suricatasc` and swallowed the error (a build from source installs into `/usr/local`), in docker there was no reopening at all, and Suricata kept writing into the renamed file | `unix-command.filename` is taken from `COMMAND_SOCKET` (native `/run/suricata-command.socket`, docker the path in the container); `postrotate`: `command -v suricatasc` with an explicit socket, in docker `compose exec -T suricata suricatasc`; three tests; checked with real `suricatasc -c uptime` and `reopen-log-files` |
| R147 | medium | in NFQ mode the `stats` event has no `capture` block (checked with a real queue: `decoder.pkts` and `ips.accepted` grow): the packets per second chart and `/metrics` showed zeros | `DecodeStats` takes packets from `decoder.pkts` and marks `NoKernel`; the drops are unknown (not zero), `/metrics` does not give the kernel counters and the drop share in NFQ; Go tests on the real form of the event |
| R148 | low | `firstLine` and the output of checks cut Russian text by bytes in the middle of a letter | `cutUTF8`; a test |
| R149 | low | `Save` into `metrics.json` refused forever with `+Inf` in a series (only NaN was filtered) | `Inf` is skipped too; a test fails on the old code |
| R150 | medium | the `ufw` and `firewalld` rules added by the `access` step were not removed at a change of `ACCESS_MODE`, `LAN_CIDR`, `FIREWALL_MANAGE` and at `uninstall` | the added rules are written into the state (`access.fw.rules`, pairs `network,port`); `access_firewall_sync` removes only them, the extra and the outdated; a rule that the administrator already had (`ufw show added`, `--query-rich-rule`) is neither recorded nor deleted; `uninstall` calls `access_firewall_forget`; 4 tests for ufw and 1 for firewalld on stubs with state |
| R151 | medium | after `uninstall` a running Suricata stayed in NFQ mode (`-q 0`) | if the drop-in of the mode existed, after its removal and `daemon-reload` the unit is restarted (except `SURICATA_SOURCE=source`, where the unit is stopped anyway); a test on the order of calls |
| R152 | medium | `dpistack-fw.service` stood after `network-pre.target`: the rules appeared after the network started | `DefaultDependencies=no`, `After=local-fs.target`, `Before=network-pre.target`, `Wants=network-pre.target`, `Conflicts` and `Before=shutdown.target` (as in `systemd.special(7)` for a firewall); `systemd-analyze verify` with no remarks (a static check, the real boot order was not looked at) |
| R154 | low | the panel screens with polling (Overview, Components, Metrics, Alerts): a request in flight at the moment of a click on a range, a change of a check or the return of the tab was not cancelled; an answer to an old request could lie on top of a new one (in Metrics: 24 h was chosen, then the answer for 1 h came), and every such request started its own polling loop, so the screen asked the server twice as often until it was closed | `tickets()` in `modules/poll.js`: only the last request may show the answer, the error and set the next poll; two JS tests fail on the old code |
| R153 | medium | IPS was unavailable on systems without `iptables` | `ips_backend`: `iptables` if there, otherwise `nft`. The table `inet dpistack` with a base chain per hook of `IPS_NFQ_CHAINS` (`priority -10`, `queue num 0 bypass`), created in one transaction (`add`/`delete`/the table), `fw remove` and `uninstall` remove only it; with `iptables` present a leftover `nft` table is removed so that a packet is not queued twice; four tests |

**"Choose yourself" decisions:** the native socket path was chosen to match the stock config and the default of `suricatasc` (not a new directory with `tmpfiles.d`): fewer parts. The priority of the `nft` chain is -10: after connection tracking, before the `filter` rules of the host, like a jump at position 1 with `iptables`. Firewall rules that the administrator already has are counted as theirs and are not deleted, even if they match ours.

**Really checked:** `filemode: 0640` and the socket `/run/suricata-command.socket` were accepted by Suricata 7.0.3 (`suricatasc` answers, `reopen-log-files` works); logrotate with `create` keeps the permissions, with `create 0640 root root` changes them; the syntax of the `nft` table was parsed by a real `nft` 1.0; `go vet` and `go test ./...` on Go 1.27.3; `shellcheck`, `shfmt`.

**Open:** (1) the keys of `evebox.yaml.tpl` were checked against the official `examples/evebox.yaml` of EveBox (all there), the Redis port 6379 in `ntopng.conf.tpl` matches the Redis unit and docker (`network_mode: host`), this is not a defect; what remains is that `suricata.yaml.tpl` was taken from 7.0 while a build from source takes 8.0 (`suricata -T` insures this); (2) the front end: `app.js`, four screens with polling, `events.js` (the start) and `mode.js` were read, in the other modules (`rules.js`, `configs.js`, `logs.js`, `tests.js`, `ifaces.js`, the end of `events.js`) dangerous XSS sinks, timer and listener leaks were searched for, but they were not read line by line.

### 18.23 One command, root, ports, the version of `suricata.yaml` (v0.21.0)

| No | Severity | What was | What was done |
| --- | --- | --- | --- |
| R155 | medium | `suricata.yaml.tpl` declared `suricata-version: "7.0"`, while a build from source gives 8.0 | the value is taken at render time (`suricata_conf_version`): the series of the installed binary, else the series of `SURICATA_VERSION`, else the series of `SURICATA_STABLE_REF`. The `suricata` step checks the rendered file through `suricata -T` before writing; a refusal stops the step and keeps the previous file |
| R156 | medium | a busy port was only a reason for the preflight to stop | preflight names the owner process and a free port for `--set`; the install and reconfigure menu warns and asks for another port (Enter takes the offered one, `q` keeps). The offered port is free both in the configuration and (with nginx) behind nginx |
| R157 | large | two files: `dpistack` and `dpistack-ctl` | one command `dpistack`; the ctl code is in `lib/ctl.sh`; `dpistack-ctl` stays as a link; sudoers names `dpistack`; the panel user does not get the installer commands through `SUDO_USER` |
| R158 | medium | the command could be run without root | `require_root` at the start of `main` |
| R159 | large | the panel edited `dpistack.conf` only as text, the schema of keys was unavailable | the verbs `settings list/check/set/secret/job`: the schema and values in JSON, a check with the weight of the change (`light` or `heavy`) and busy ports, applying a light change through `reconfigure --light`, a heavy one through the transient unit `dpistack-apply` (`reconfigure -y --force`), secrets from stdin into `secrets.conf` (0600); the `KEY=VALUE` pairs go on stdin (BPF and URL values contain characters that the argument check refuses) |
| R160 | large | no settings screen | the Settings screen: every key of the schema by groups, hints for every key (a test compares them with the schema), advanced keys behind a switch, a check before applying, a busy port with a "Use N" button, a confirmation of widening the access and of a heavy change, the progress of applying by `settings job`; a new stylesheet (side navigation, cards, a light and a dark theme) |
| R161 | medium | the panel has only one mode | `PANEL_MODE=limited` (a unit with `MemoryMax=64M`, `CPUQuota=20%`, 4 log streams) or `unlimited` (no unit budget, 32 streams, the flag `-max-streams`). **Replaced in v0.23.0 by `PANEL_EDITION=full\|lite` and the limits removed** |
| R162 | large | the panel only as a systemd unit | `PANEL_RUNTIME=docker`: the service `panel` in the compose project, the image is built on the host from the binary (`dpistack-panel:<hash>`), `network_mode: host`, `pid: host`, `privileged`, commands to the host through `nsenter` and `DPISTACK_CALLER=panel`; independent of the other `*_RUNTIME`, a test goes through all the 32 combinations |
| R163 | large | only `apt` and `dnf` were supported, other distributions were refused | the families `zypper`, `pacman` (the base tools are installed, the components only in Docker) and `generic` (any Linux with systemd: tools are checked, not installed); a system without systemd is refused with code 3; preflight names the `*_RUNTIME` keys that must be set |
| R164 | medium | documentation: the README and two reports of task 0 with caveats | `docs/`: install, platforms, deployment, the panel, operations, troubleshooting and the settings reference that `scripts/gen-config-doc.sh` builds from the schema (checked in the gate and in `tests/docs.bats`); the reports `prototype.md` and `real-test-guide.md` removed, the caveats about missing checks removed from the README, `docs/` and this file |
| R165 | small | no files for contributors | `AGENTS.md` (the map of the repository, the rules for agents) and `CONTRIBUTING.md` (the environment, branches, the gate, what a change contains) |

**Checking R155 with real binaries.** The template rendered by `suricata_render_yaml` was run through `suricata -T` on Suricata 7.0.3 (the Ubuntu 24.04 package, the series was detected as `7.0`) and on Suricata 8.0.7 built from the tag `suricata-8.0.7` (the series `8.0`): both accept the configuration ("Configuration provided was successfully loaded"), there are no remarks about outdated keys. Only environment-dependent messages remained: no `ndpi.so` plugin (this build has no nDPI), no `threshold.config` and no rules file. A side finding: Suricata does not compare the value of `suricata-version` with its own version (7.0.3 accepted both `8.0` and `6.0`), so `-T` catches incompatible keys, not the label; the label is set by the installed series for a human reader of the file and for tools.

**"Choose yourself" decisions:** instead of two binaries with common code one command with a restriction by `SUDO_USER` was chosen (the threat model is the same as before: a panel session must not install and remove, and full root on the host it would have anyway through the `sudo` rule on ctl). The panel in a container reaches the host through `nsenter` and names itself in `DPISTACK_CALLER`: this is a restriction for the mistakes of the panel, not a trust border (a process with the right to `nsenter` into the namespaces of the host is root anyway). The panel image is built locally from `alpine` (it has `nsenter` from busybox), so as not to depend on a registry with a project image. A heavy change from the panel is started with `--force`: hand-edited files are overwritten with a backup. The families without project packages (`zypper`, `pacman`, `generic`) get the components in Docker, not guessed package names: this path is the same on any distribution, and the source of truth about the images is one. The settings reference is generated from the schema, so as not to diverge from the program. The old name was left as a link, so as not to break the installed units `dpistack-fw.service` and `dpistack-watch` at `upgrade` (removed in v0.24.0, the `selfinstall` step deletes the leftover link). A free port is searched upward from the busy one, not random: predictable and repeatable.

### 18.24 The listen address, the metrics stack, one command only, the English release (v0.23.0 and v0.24.0)

| No | Severity | What was | What was done |
| --- | --- | --- | --- |
| R166 | medium | `PANEL_MODE=limited\|unlimited` was a way to a lighter panel by limits, which hurt (a killed process at the cgroup limit) or did nothing | `PANEL_EDITION=full\|lite`: the same features and API, a different look; the unit limits and `-max-streams` removed; the edition is chosen by the server by serving `full.css`/`fx.js` or `lite.css`/`nofx.js` (`edition_test.go`); an old `PANEL_MODE` in `dpistack.conf` is dropped at load (a bats test that fails without the drop) |
| R167 | medium | the panel and the program texts were Russian | the program is English only (the strings of the shell, Go and the interface); the tests were updated with the same phrase maps so that a message and its assertion cannot drift; the README and the guides come in two languages (`tests/docs.bats`) |
| R168 | medium | a user could not put the panels on one address of the host: only `127.0.0.1` or every address | `BIND_ADDR` (4.3): one `access_effective_bind_host` decides the bind of every web service, `access_policy` makes a non-loopback address count as `lan` for the panel, `config.sh` requires the access confirmation, `preflight` refuses an address that is not the host's (code 3), the quick install lists the host addresses from `ip -o -4 addr`; seven tests in `tests/access_step.bats` |
| R169 | medium | the metrics stack was only a storage | node_exporter and Grafana as separate optional components (`NODE_EXPORTER_*`, `GRAFANA_*`, steps `nodeexp` and `grafana`, native or docker); the storage scrapes node_exporter (`node` job), Grafana gets the storage as the default data source; binaries are checked with a sha256 (node_exporter pinned in the code, Grafana by the vendor `.sha256` file at install time); ten tests in `tests/monitoring_step.bats` |
| R170 | low | a part that was turned off kept running: the step compared only the marker | `nodeexp` and `grafana` stop an installed part when its `*_ENABLE` is `no` (a test fails without it) |
| R171 | low | the test hook that makes every argument a verb leaked into the child installer that `reconfigure` starts, which then refused its arguments | `DPISTACK_VERBS_ONLY` is read once and unset in `install.sh` |
| R172 | low | the old second command name `dpistack-ctl` stayed as a link | removed from the code, the tests, the guides and the sudoers rule; the `selfinstall` step deletes a link left by an earlier version (a test) |

Open (v0.24.0): the sha256 of the Grafana tarball (12.2.0) comes from the vendor file at install time, not from a pin.

### 18.25 Choosing parts and asking more (v0.25.0)

The owner asked for four things: every part (nDPI, Suricata and so on) selectable on its own, an exit in every item and sub-item, a confirmation before every action, and `sudo ./install.sh install` asking about everything that can be asked, not only the important keys. "Choose yourself" decisions:

| id | decision |
| --- | --- |
| C1 | One `*_ENABLE` key per part (`SURICATA_ENABLE`, `RULES_ENABLE`, `EVEBOX_ENABLE`, `NTOPNG_ENABLE`, `PANEL_ENABLE`), default `yes`, so an existing config and `install -y` behave as before. The steps of a switched-off part are wrapped in `install.sh` (`step_component_enabled`): `check` returns 0, `apply` does nothing, the plan prints `no changes`. No step file was edited. |
| C2 | Switching a part off does not remove it: removal of installed software stays with `uninstall`, so a mistaken keypress cannot delete data. The menu says so. |
| C3 | `SURICATA_ENABLE=no` with `NDPI_ENABLE=yes` or `RULES_ENABLE=yes` is a validation error with code 2 (nDPI is a plugin of Suricata, the rules are loaded by it); the menu switches both off by itself. |
| C4 | The questions of "install" are the guided setup, offered first on a fresh install and available as `w`; "Quick install" stays as the short path. Keys that cannot matter (a part is off, a mode is not chosen) are not asked, so nobody answers questions with no effect. |
| C5 | Confirmations are in the menu only; `-y`, `--set` and the verbs ask nothing. The test hook `DPISTACK_MENU_ASSUME_YES=1` keeps the older tests, which feed fixed input lines, valid; the new behavior has its own file. |
| C7 | The guided setup asks the `components` group too (runtime, source, version, `PIN_VERSIONS`); only the on/off switches are left to the component screen. A test checks that every group is reached (`tests/menu_confirm.bats`). |
| C8 | A part that is off leaves no trace in the rest of the system: `access` (nginx server blocks, self-signed certificates, SELinux ports, firewall rules) covers only the parts that are on (`access_services`), the preflight does not check their ports, `status`/`health` do not list them (`component_listed`) unless the unit is installed anyway, so the watchdog and the panel stay green. |
| C9 | `METRICS_BACKEND` other than `none` needs `PANEL_ENABLE=yes` (the backend scrapes the panel): validation error with code 2, the scrape file keeps its single panel job. |
| C6 | The first key of the `components` section is now `SURICATA_ENABLE`: two old menu tests that picked key 1 or key 9 by number were updated (the allowed list and a larger key count). |

### 18.26 Starting the installer and naming Suricata with nDPI (v0.25.1)

| id | decision |
| --- | --- |
| D1 | `sudo ./install.sh` with no command already opened the install menu on a terminal (the usage is printed only when there is no terminal, so that nothing is installed by accident). It stays; the `install` command stays for scripts and `curl \| bash -s -- install -y`. |
| D2 | An option may be the first argument: `install.sh --fast` means `install.sh install --fast`; `-h` and `--help` are still the help. |
| D3 | `--fast` is the short questionnaire (`menu_quick_install`: interfaces, Suricata source, access, metrics, panel) instead of the guided setup that asks every setting. Three ways in: the guided setup (default), `--fast`, `-y` (no questions). `--advanced` stays: it controls which keys the section screens list. |
| D5 | Issue 45 (the weekly check of the pinned Suricata failed): the build was fine, but `suricata -T` of Suricata 8.0.7 exits with 1 when the rule file does not exist yet, and `suricata_validate_render` ran without `-S /dev/null` while the rules step comes after the suricata step. A fresh install would have failed the same way, not only the CI check. Reproduced by building 8.0.7 with the installer, fixed by `-S /dev/null` (only the configuration is tested, the same as the last line of `scripts/suricata-build-check.sh`), test `issue 45` in `tests/suricata_step.bats` (it fails without the fix). |
| D4 | nDPI is a plugin of Suricata, so the menu shows it as a sub-item "with the nDPI plugin" of Suricata, the summary says "Suricata: source, with the nDPI plugin: yes". The keys `SURICATA_ENABLE` and `NDPI_ENABLE` and the step names `suricata` and `ndpi` are unchanged: a config, a script or the build check keeps working. nDPI cannot be on while Suricata is off (18.25 C3). |

### 18.27 The first real install on Debian 13 (v0.25.2)

The owner ran `sudo ./install.sh` on a real Debian 13 host (Go 1.24.4, Docker already running, a container on port 3000) with every component on the docker runtime and reported: there is no `dpistack` command, \"Configure\" in the control menu ends with \"configuration finished with code 1\", the screen says \"with the nDPI plugin: yes\" while the preflight says the plugin is missing, and the panel at `http://192.168.1.156:9800/` refuses the connection. The causes were found in the code and each has a test.

| id | finding and decision |
| --- | --- |
| D6 | **No `dpistack` command, no panel on 9800: one cause.** The install stopped in the preflight (exit 3: Go 1.24.4 is older than 1.26.0 and there is no ready panel binary; the docker runtime of Suricata cannot carry the nDPI plugin). The `selfinstall` step came after the preflight, so nothing was installed: no command, no panel, nothing listening on 9800. `ERR_CONNECTION_REFUSED` was correct. Fix: `install_command_early` runs `selfinstall` before the preflight (it depends on no component; a failure is only a warning), and a failed preflight prints that the answers are saved and the next command (`sudo dpistack install`). |
| D7 | **\"another dpistack instance is running\" in the control menu.** `install.sh install` takes the lock with `flock` and keeps it for the whole run; the control menu runs `cmd_reconfigure` in a subshell of that same process, which called `lock_acquire` again: a new open file description, so `flock -n` refused the process that owned the lock. Fix: the plain variable `DPISTACK_LOCK_HELD` (inherited by a subshell, never by another process) makes the second call a no-op. A real second instance is still refused, and the message now names its pid (the pid is written into the lock file as a hint; the `flock` decides). The path \"Installation found -> 1) Configure\" never hit this, only \"3) Control menu -> 1) Configure\". |
| D8 | **A config is not an installation.** `dpistack.conf` is written before the preflight, so after a failed preflight the next run said \"Installation found\" and the control menu showed \"no data\". Now `state_install_finished` (the marker `install.finished=yes`, written at the end of `install`; an install of an older version counts by a done `verify`, `suricata` or `panel` step) decides: without it the screen says \"Saved config found, the install did not finish\" and offers \"Install with the saved config\" in place of \"Apply the current config again\". |
| D9 | **The panel needs no Go on the host when Docker runs.** The Go of Debian 13 is 1.24, the panel asks for 1.26, and the owner had chosen `PANEL_RUNTIME=docker`. Decision: when the host Go is missing or too old and `docker info` answers, the panel is built by `docker run golang:<major.minor of go.mod> go build ...` (sources mounted read-only, caches and result in one scratch directory), then installed and put into the panel image as before. Without a usable Docker the preflight still stops with code 3 and names both ways (a Go of the needed version, or Docker, or a ready binary). Alternatives not taken: a ready binary downloaded from a release (no release carries one yet for a clone), a Go downloaded by `GOTOOLCHAIN` (needs the same network and runs unverified code on the host). |
| D10 | **nDPI with the docker runtime of Suricata.** The image has no plugin (5.1, 18.17), and the preflight said so only at the end. Decision: the conflict is settled where the key is set: choosing `SURICATA_RUNTIME=docker` in the menu or the guided setup switches `NDPI_ENABLE` to `no` and prints why; switching the plugin on while the runtime is `docker` is refused with the way out (`SURICATA_RUNTIME=native`). `install -y --set SURICATA_RUNTIME=docker` with `NDPI_ENABLE=yes` stays an error with code 3: a script that asks for both gets told, nothing is changed silently. Building a Suricata image with the plugin is not done: it would need the image build of Suricata from source on every host. |
| D11 | **The busy port 3000** (a container on the host) was handled correctly: the install asked for another port and took 3001. No change. |

Checked by tests: `tests/dpistack_cmd.bats` (the control menu opened from the install menu can Configure; the saved-config screen), `tests/panel_step.bats` (a failed preflight leaves the command and the saved config and names the next command; a Go older than `go.mod` passes with Docker and builds in `golang:1.26`; a failing container build installs no panel), `tests/menu_confirm.bats` (the docker runtime switches the plugin off). The mock `docker` answers `info` and the build container.


### 18.28 Uninstall, the version in the panel, updates from the panel (v0.26.0)

Requests of the owner: remove the whole program from the menu with every leftover and without touching anything else; show the version in the corner of the panel, make it glow when an update exists and ask on a click; change the same settings in the panel as in the menu and the terminal.

| id | decision |
| --- | --- |
| D12 | **Uninstall.** The removal already existed; the audit found what it left: every container of the docker runtime except the panel (the compose project was never taken down), the compose file, the images, the Grafana and EveBox data on `--purge`, the apt/dnf repository files, the nDPI plugin and the source builds, `metrics.token`, the Grafana files that kept `/etc/dpistack` from being removed, and the logs. All of it is removed now and the list of what is never touched is written in 5.7. The first screen of an existing installation got \"4) Uninstall\". Tested: the compose `down` call, the image `rm` of only `dpistack-panel:*`, no `prune`/`volume rm`/`network rm`/`docker rm`, a foreign file next to ours survives, a plain uninstall keeps data and logs. |
| D13 | **Where the update is checked.** In the panel (Go, `internal/update`), not by root: it reads the public \"latest release\" document of `FlexEbat/dpistack`, caches it for 6 hours, never fails a request (a failed check is a tooltip), and can be switched off with the flag `-update-url off`. A repository without a published release shows no update, so a version is published as a GitHub release with the tag `vX.Y.Z`. |
| D14 | **How the update is installed, and the price.** The panel threat model of 4.5 said that a stolen panel session cannot install anything. The Update button needs one exception, which is as narrow as it can be made: `self-update run` takes no argument, asks the release server itself, accepts only a tag that is higher than the running version, downloads the archive GitHub builds for that tag over https, refuses an archive with an absolute or `..` path or whose `lib/common.sh` does not carry that version, and then runs the NEW installer on the saved config (`install -y`, values kept) as the transient unit `dpistack-selfupdate`, because the panel restarts in the middle of it. `self-update apply` is refused to the panel user. What remains: a session that is signed in can start an update to a newer official release (the person confirms in the dialog; the request also needs the CSRF token), and the trust is in the repository owner and TLS, there is no signature check. Alternatives not taken: a signed archive (nothing signs the releases yet), an update only from the terminal (the owner asked for the button). |
| D15 | **The badge.** A pill in the top right corner of every screen: the version, quiet. With an update it glows (a slow box-shadow pulse; `prefers-reduced-motion` gets a plain bold outline instead). A click opens a dialog with the two versions and \"Update\" / \"Not now\"; \"Not now\" only closes it, the badge keeps glowing. After \"Update\" the dialog follows the unit and reloads the page when the panel is back with the new version. |
| D16 | **Settings in the panel.** Already there since v0.22.0 (the Settings screen is built from the schema that `dpistack settings list --json` serves, 85 keys with the secrets as write-only fields), so nothing new was built for it; the one gap found is closed: `settings check` now refuses `SURICATA_RUNTIME=docker` with `NDPI_ENABLE=yes` at the check (the menu already switched the plugin off, D10), where the panel used to find out at the end of a heavy apply. |

Checked by tests: `panel/internal/update` (versions, cache, failures, a foreign release page dropped, off), `panel/internal/api/version_test.go` (sign-in, CSRF, 409 when current, the verb is called only when newer, the job), `panel/web/test/version.test.mjs`, `tests/self_update.bats` (check, no download when current, apply keeps the saved values and installs the new copy, a wrong version and an unsafe path are refused), `tests/uninstall.bats`, `tests/ctl_settings.bats`.


### 18.29 Which confirmations stay (v0.26.1)

The owner asked in v0.25.0 for a confirmation before every action and now asked to re-examine them, since some are unnecessary: in a real run one setting cost two prompts (the value, then \"Set X = Y?\"), the guided setup asked \"Go through this group?\" eight times, and a read-only check asked \"nothing is changed, continue?\".

**Scope (the owner's correction).** Only the installer's menu and the control menu were reviewed. The panel's own confirmations (stop and restart, Save and apply, IPS and back to IDS, rules update, test run, reload, and the rest) are unchanged.

**Rule (decision, \"choose yourself\").** A question is asked only when the action (a) loses work that cannot be recovered, (b) interrupts a running service or traffic, (c) changes who can reach the host or what runs as root, or (d) removes or overwrites something that was there before. It is never asked when the person has just stated the intent (typed the value, pressed the button named for the action), when the action only reads, or when the change is a draft that is shown and confirmed once at Apply. One confirmation per commit, not one per keystroke.

| place | before | now |
| --- | --- | --- |
| menu: set a key, a secret, reset to default (two editors) | asked | not asked: a draft edit; `d` shows the diff, `r` drops it, Apply confirms |
| menu: switch a part on/off | asked | not asked; the side effect (\"nDPI and the rules go off with it\") is printed as a note |
| menu: panel password typed twice | asked \"use this password?\" | not asked, two equal entries are the confirmation; a mismatch is refused |
| menu: check the system, show the plan | asked \"nothing is changed\" | run at once |
| menu: load values from a file | asked | not asked: they become edits of the draft |
| menu: save the config to a file | asked | asked only when the file exists (`[y/N]`, overwrite) |
| guided setup: each group, and leaving with `x` | asked | not asked: `s` skips a group, `x` keeps the answers so far |
| control menu: run the check tests, change the panel password | asked | not asked: the item was chosen by number |
| **kept** | | install/apply summary, `q` with edits, `r` discard, uninstall (`remove`), upgrade, the first-screen question, continue the draft; the panel's confirmations, all unchanged |

The test hook `DPISTACK_MENU_ASSUME_YES` is unchanged. Tests: `tests/menu_confirm.bats` (the new behavior, 23 tests).

### 18.30 The install report on Debian 13 (v0.26.2)

The owner sent a report of an install on Debian 13 (x86_64, 2 CPUs, v0.26.1). Three defects were confirmed in the code and are fixed, each with a test.

| id | finding and decision |
| --- | --- |
| D17 | **nDPI silently off on Debian 13.** `pkg_rust_obtainable` counted only an installed Rust or versioned `rustc-1.N` packages; Debian 13 has neither on a fresh host but offers `rustc` 1.85 as the ordinary package. The source build was dropped for the distribution Suricata and `NDPI_ENABLE` went to `no`. Decision: for apt the candidate of `rustc` (`apt-cache policy`, an epoch is allowed) counts when it is at least 1.75, and `pkg_select_rust` installs `rustc cargo` then (the default package is preferred to a `rustc-1.N`). Tests: `families.bats`, `hardening.bats`. |
| D18 | **Suricata started before any rules existed.** The Debian package ships no `suricata.rules`, `suricata.yaml` lists it, so the service exited and systemd stopped retrying; the `rules` step comes after the `suricata` step and needs the installed Suricata, so the order stays. Decision: before `enable --now` the step creates a placeholder rules file (a comment line) when there is none; a real file is never touched; `step_rules_check` treats the placeholder as "no rules yet", so `suricata-update` always replaces it. The mock `systemctl` can now fail a start while a file is missing (`MOCK_SYSTEMCTL_NEED_FILE`). Tests: `suricata_step.bats`, `rules_step.bats`. |
| D19 | **The BitTorrent self-test could not pass without nDPI.** The sample pcap is a flow between two private hosts; the ET P2P rules are `$HOME_NET -> $EXTERNAL_NET`, so with the default (or the real) `HOME_NET` they cannot match. Decision (the production ruleset stays under test, no private fallback rule): the offline replay config sets `HOME_NET` and `EXTERNAL_NET` to `any`. Checked with a real Suricata 7.0.3: the same rule gives 0 alerts with the default networks and 2 with `any`. Test: `test_cmd.bats`. |

Not done, open for the next task: the HTTPS self-test with empty `tls` events (the report's hypothesis about a post-quantum ClientHello is not confirmed), a busy `NTOPNG_PORT` that only warns, the non-interactive saved-config option 2 (`ACCESS_CONFIRM`), the installed copy of `dpistack` that has no `panel/` for a re-run, and a wait for the dpkg lock (a flag on every `apt-get` call changes the commands the tests match, so it needs its own change).



### 18.31 The remaining items of the Debian 13 report and the design (v0.27.0)

| id | finding and decision |
| --- | --- |
| D20 | **A busy `NTOPNG_PORT` was only a warning**: pressing `q` ("keep") let the menu start an install that the preflight stopped on anyway. Decision: a kept busy port does not start the install; the menu says so and returns to the main screen. Test: `menu.bats` |
| D21 | **Saved config, option 2, failed on `ACCESS_MODE=lan`** until `--set ACCESS_CONFIRM=yes` was added. Decision: the menu asks once ("reachable from more than this machine"); declining changes nothing; an access that was already applied is not asked again. Test: `menu.bats` |
| D22 | **The dpkg lock** (another apt process) failed the ntopng step. Decision: `apt-get install` and `update` wait up to 5 minutes through a temporary `APT_CONFIG` with `DPkg::Lock::Timeout "300"` (the command lines stay as they were); an `APT_CONFIG` of the owner is not touched; the file is removed after the call. Tests: `hardening.bats` |
| D23 | **A re-run from the installed copy** (`/usr/local/sbin/dpistack`) had no `panel/` next to it. Decision: the message now says to run `install.sh` from the clone or to set `DPISTACK_ORIGIN_DIR`. The installed copy stays a controller; `/usr/local/sbin` is not in a user's PATH on Debian, so `sudo dpistack` is the documented way |
| D24 | **The design** follows the owner's `SKILL.md` (9.1). Tests: `design.test.mjs` (the rules), `chrome.test.mjs` (the menu and the reveal), `static_test.go` (the fonts) |

The first push of v0.27.0 failed the gate at `scripts/panel-budget.sh` (212 KB against 150 KB): the script counted everything under `panel/web`, fonts and tests included. Decision: it now counts what the panel serves (no tests) and checks the fonts against their own 64 KB limit; the code is about 127 KB. `go vet` and `go test ./...` were run locally (Go 1.27.3) and pass.

Still open: the HTTPS self-test with empty `tls` events (the hypothesis about a post-quantum ClientHello is not confirmed) and a branded 404.

Tests to run for v0.27.0: `bats tests` (or `scripts/gate.sh`: shfmt, shellcheck, the security checks, the bundle check, the bats suite, `go vet` and `go test ./...` in `panel/`, `node --test panel/web/test/*.test.mjs`); the focused ones are `tests/menu.bats`, `tests/hardening.bats`, `tests/families.bats`, `tests/rules_step.bats`, `tests/suricata_step.bats`, `tests/test_cmd.bats`, `panel/internal/api` (`static_test.go`, `edition_test.go`) and the three `.mjs` design and chrome tests. By hand on the host: the panel in both editions at 1440 and 390 px wide (the floating bar, the menu, the reveals, the focus ring by keyboard), with `prefers-reduced-motion` on, and a font load check (`/fonts/geist.woff2` answers `font/woff2`).

### 18.32 The install log and CI/CD review of 2026-11-02 (v0.30.1)

The owner asked to read the whole log of a real Debian 13 install and to review all CI/CD, fix every error first, check on the stand, and only then continue development.

| id | finding and decision |
| --- | --- |
| D25 | **The log is of v0.29.1, not of the current code.** The directory `dpistack` already existed (`git clone` said so), so the run used an old copy. Its three failures (Suricata printing its usage and exiting with 1, EveBox `unable to open database file` (code 14), `TEST_BT_LIVE=yes, but tcpreplay is not installed`) are exactly the causes fixed in v0.29.2 and are present in the tree (`--af-packet` in `templates/suricata.service.tpl`, `evebox_prepare_data_dir`, the `tcpreplay` install in `step_verify.sh`). The HTTPS self-test failure (no `tls` event) followed from Suricata not running; it is not counted as a separate bug until it repeats on v0.30.1 with Suricata up. The old EveBox lines `Failed to load configuration ... /etc/evebox/evebox.yaml` and `Failed to write bookmark` in the journal come from boots of earlier installs and do not occur in the run of 2026-11-02 |
| D26 | **A dropped connection stopped the whole install.** `git clone https://github.com/ntop/nDPI.git` failed with `curl 92 HTTP/2 stream ... CANCEL` after 4 minutes and the `ndpi` step failed. Decision ("choose yourself"): `git_clone_retry` in `lib/common.sh`: `git -c http.version=HTTP/1.1 clone`, 3 tries, a pause of 5/10 s (`DPISTACK_RETRY_DELAY`), the half-made directory removed between tries; used for nDPI and Suricata. Tests: `tests/ndpi_step.bats` (a clone that fails once and then works, a clone that never works returns the git status after exactly 3 tries) |
| D27 | **Pins.** The weekly check built `suricata-8.0.8` and opened issue 60 ("verified: raise SURICATA_STABLE_REF"). Decision: raised to `suricata-8.0.8`, the nDPI pin is unchanged (4.14) |
| D28 | **Messages left as they are** (not errors): `Bindings changed` from `cbindgen --verify` during the Suricata build (the make rule ends with `|| true`, the build and `suricata -T` pass); `Source index does not exist, will use bundled one` from `suricata-update` before `update-sources`; `FIREWALL_MANAGE=auto, but neither ufw nor firewalld was found` (Debian 13 has neither; with `ACCESS_MODE=lan` the ports are then limited by the bind address only) |

CI/CD review (all runs through the GitHub API, 2026-11-02): the last runs of `ci`, `security`, `release` and `suricata-watch` on `main` (`a25cf00`) are green; code scanning has no open alerts; `main` is protected. The only red runs in the recent history are `ci` on `dev` for `77604ba` (v0.29.1, 2026-10-31) and `7ca3217` (v0.29.0), both fixed by the next commit and green since; cancelled runs are the ones replaced by a newer run of the same branch (concurrency) and one `release` of v0.29.2 that was re-run green. Open: issue 60 (done here) and Dependabot PR 54 (`upload-sarif` 4.39.0 -> 4.39.1).


### 18.33 `LAN_CIDR` as a list (v0.31.0)

The owner connected from a mobile network through a WireGuard server that runs in Docker on the dpistack host and got `{"error":"access from this address is forbidden"}` from the panel, while another panel on a neighbouring port opened. The cause is by design: the panel checks the client address itself (section 8) and the client was the WireGuard container (a Docker bridge address such as `172.x.x.x`, or the tunnel address), outside the single network `LAN_CIDR` held. The other panel has no address check of its own, and this host had no firewall tool (`FIREWALL_MANAGE=auto` found neither ufw nor firewalld).

| id | decision |
| --- | --- |
| D29 | **A list, not a second key.** `LAN_CIDR` is `auto`, one CIDR, or a comma-separated list (`auto,172.18.0.0/16`); the schema pattern `^(auto\|cidr)(,(auto\|cidr))*$` refuses an empty or bad element (code 2). Everything that used the one network follows the list: `-lan-cidr` of the panel (`auth.NewPolicy` parses every element, `Allowed` is true for any of them, spaces around a comma are ignored), one `allow` line per network in the nginx blocks, one ufw/firewalld rule per network and port (the state keeps `cidr,port` pairs, so dropping a network from the list takes its rules out), the access plan line |
| D30 | **`auto` inside the list** is the network of the default-route interface, so the usual setup stays `auto,<the Docker or tunnel network>`. A list where `auto` cannot be resolved keeps the other elements; with nothing left the closed fallback of 4.8 applies (the panel lets in `127.0.0.1` only) |
| D31 | **Which network to add.** The one the panel sees as the client: for WireGuard in Docker the bridge network of the container (`docker network inspect` of its network) or, when the container does not translate addresses, the tunnel subnet. A wide range such as `0.0.0.0/0` is not recommended: the panel then accepts every address and, without a firewall, so do ntopng and EveBox |

Tests: `panel/internal/auth/auth_test.go` (a list, spaces, outside every network, a list in nginx mode, an empty or bad element), `tests/access_step.bats` (one `allow` per network, bad list code 2), `tests/panel_step.bats` (the unit gets the list, `auto` resolved), `tests/firewall_rules.bats` (a rule per network and port, a dropped network is taken out).

### 18.34 The Update button on a `lan` installation (v0.31.1)

The audit log of 2026-11-03 showed `POST /api/update` and then `cli self-update apply` ending with `error` (exit 2), after which the owner restarted every component by hand. The watchdog had also reported `ntopng.process: inactive` and `ntopng.port: port 3001 is not listening` about half a minute before the update; the update never reached any step, so it did not stop ntopng (the cause of that stop is not in the files sent: the journal of `ntopng` is needed).

| id | decision |
| --- | --- |
| D32 | **Cause.** `selfupdate_apply` ran the new installer as `install.sh install -y`. In non-interactive mode `config_validate` refuses `ACCESS_MODE` other than `localhost` (or a non-loopback `BIND_ADDR`) without `--set ACCESS_CONFIRM=yes` and the installer exits with 2 before the preflight. `reconfigure` already handled this (`ctl_cmd_reconfigure` passes the confirmation when the mode is the applied one); `self-update` did not, and its test ran only on `localhost`, so it passed |
| D33 | **Fix.** `selfupdate_access_unchanged` compares `ACCESS_MODE` and `BIND_ADDR` of the saved config with `applied.ACCESS_MODE` and `applied.BIND_ADDR` in the state; equal means already confirmed and `--set ACCESS_CONFIRM=yes` is added. A mode that was edited by hand after the last apply (or a state without a record) is not confirmed: the update still stops with exit 2 and the message, because an update must not widen access |

Tests: `tests/self_update.bats` (an update on a `lan` installation passes; a mode edited after the last apply stops with 2). The new test fails on v0.31.0 and passes now.

### 18.35 Task 37 (first part): the corner, Build info and the look (v0.32.0, v0.32.1)

**Status:** a part of task 37, done. The rest of task 37 is in 18.37.

The owner sent screenshots of the panel (nine, all reviewed), mockups of the corner (`NEED.png`) and of the Build info window (`NEED2.png`), and asked to follow the unslop rules (github.com/heydamir/unslop) and to write only in English.

What the review found, and what was done:

| id | finding | decision |
| --- | --- | --- |
| D34 | The menu labels were centered, so the icons stood in different columns (the shared `button` rule centers, the menu rule did not override `justify-content`) | `justify-content: flex-start` and the 8px radius in the menu; a test pins it |
| D35 | Pills everywhere (inputs, buttons, menu), gradient heading, a drifting point field behind the content | Controls and menu use the 8px radius, the heading is a solid colour, the canvas is removed from the page. `fx.js` and `nofx.js` stay because the edition switch (`api.go`) and its test serve them; with no canvas `fx.js` does nothing. The old rule "a gradient fills the heading" (9.1) is replaced by "no gradient anywhere" in `design.test.mjs` |
| D36 | The same sentence under every page title | Removed: the title is enough |
| D37 | The Rules screen showed `file missing: disable.conf` on an installation that never disabled a rule | A list file that does not exist is an empty list (`rules.js`) |
| D38 | Dates used the `ru-RU` locale | `en-GB` |
| D39 | The corner clipped "Sign out" at a medium width | The header wraps and the corner may wrap; on a narrow screen only the icons of the chips remain |
| D40 | **The corner.** Choose yourself: Translation (a placeholder: a button that says "Translation is not available yet"), the version chip (lit with a coloured border when an update exists, no glow), GitHub (a link to the repository, no star count: the panel does not call out), Exit (an icon button). Telegram, the crown, the heart and the sparkles of the mockup are not in dpistack and are not added |
| D41 | **Build info.** A click on the version always opens the window: the update banner (with Update and Not now, the confirmation of before) only when a newer release exists, then Version, Build time, Commit (12 characters, copy button), Runtime, Latest release, and the links to GitHub and the releases. The backend and frontend commits of the mockup are one commit here (one repository, one binary). `GET /api/version` returns a `build` object (`commit`, `time`, `go`, `platform`; empty fields are left out) |
| D42 | **Where the commit comes from.** `BUILD_INFO` (`commit=`, `date=`) is substituted by git in `git archive` tarballs (`.gitattributes`: `export-subst`), written by the release workflow into the archive, and read from the checkout when there is a `.git`. `panel_ldflags` (`lib/step_panel.sh`) turns it into `-X main.buildCommit` and `-X main.buildTime` for the host build and the container build; the release workflow stamps the ready binaries. A missing or unsubstituted file stamps nothing and the window shows fewer rows |
| D43 | **No external address in the page.** `tests/settings_ui.bats` forbids `href="https://..."` in `index.html`; the GitHub and Releases links carry `data-repo` and `app.js` sets the address from the constant `REPO_URL` (the first v0.32.0 commit put the addresses in the HTML and the gate failed) |
| D44 | **Audit in words.** `describe` (`modules/audit.js`) turns the recorded action (a route template such as `POST /api/components/{id}/{action}`) and the target path into "Restart ntopng", "Stop suricata", "Sign in", "Sign out", "Update the panel", "Change password"; an entry it does not know keeps the recorded action. The filter "action contains" still searches the recorded text |
| D45 | **Forms.** A form used as a toolbar (Account, Audit) has its own padding, and its text and password fields grow (`flex: 1 1 12rem`), so a placeholder is no longer cut |

Not done yet, on purpose: the audit screen shows route templates (`/api/components/{id}/{action}`) as the action, the Account and Audit forms still sit in one rounded toolbar each, and the Overview has no chart. They are the next pass (the owner has not seen the first one).

Tests: `panel/web/test/version.test.mjs` (the rows, the time), `panel/web/test/design.test.mjs` (no gradient, controls not pills, menu left aligned), `panel/internal/api/version_test.go` (the `build` object), `tests/panel_step.bats` (`panel_ldflags`).

Summary of 2026-11-03 (v0.31.1, v0.32.0, v0.32.1): the Update button works on `lan` installations (D32, D33); the corner has Translation (placeholder), the version chip, GitHub and Exit, and the Build info window shows the build and the update banner (D40 to D42); the look follows the unslop rules (D34 to D39); the Rules screen works on a fresh install; the Audit screen is readable (D44). Not done: a chart on the Overview, the review of the look in a real browser, the cause of the ntopng stop seen in the log (the journal of `ntopng` is needed).

### 18.36 Task 36: backup and restore (v0.33.0)

**Status:** done.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R173 | high | `suricata -T` would have checked the restored `suricata.yaml` and `local.rules` one at a time, so two files that are valid alone and wrong together could pass | `suricata_check_set` takes the candidate `local.rules` as a third argument and a restore checks the pair; a test (`restore that fails suricata -T leaves every old file`) |
| R174 | high | a hand-made archive could carry an absolute path, `..`, a link or a name outside the list and write elsewhere when unpacked | the entries are listed and refused (exit 3) before anything is unpacked, only `manifest.json` and `files/<known name>` as plain files are accepted, the manifest is checked against the sums; tests |
| R175 | high | the panel could name any path and so make root read or write it | for the panel `--out` and any argument that is not a bare `*.tar.gz` name give exit 5; tests in `backup.bats` |
| R176 | medium | the dry run diff of `users.json` would show password hashes in the panel | it is shown as `changed: users.json (not shown)`; a test |
| R177 | medium | a bare `POST .../restore` would replace the configs without a preview or a confirmation | the body must say `dry_run` or `acknowledged`, otherwise 400, ctl is not called; a test |
| R178 | medium | the download could follow a symlink out of the archives directory | `Lstat` and a regular file only; a test with a link to a secret |
| R179 | low | a failed write in the middle of a restore would leave a mix of old and new files | the previous files are copied first and put back on a failure; a test of the refusal path |

Open: a restore onto another host was not tried (`IFACES` may name an interface that is not there, `users.json` carries the old accounts); the panel cannot upload an archive; `reconfigure` after a restore is a manual step; the archives live in the state directory that `uninstall` removes (copy one away with `--out` or Download); a restore replaces several files one after another under one lock, it is not one atomic step.

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D46 | **What is in the archive.** `dpistack.conf`, `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`, `users.json`: the files that exist. `secrets.conf` is not in it (the tokens are the owner's own and should not travel in an archive that the panel can download); enter them again after a restore on a new host. Exceptions and panel state of the task text do not exist yet |
| D47 | **Format.** `manifest.json` (`format 1`, `program`, `created`, `files[{name, sha256, mode, size}]`) and `files/<name>`; owner 0, no extended attributes. Only these names are accepted on read; an entry that is not a plain file, an absolute path, `..` or a name outside the list gives exit 3 before anything is unpacked into place |
| D48 | **Where.** `/var/lib/dpistack/archives/` (0750 `root:dpistack`, archives 0640), apart from `backups/` which holds the single copies made before a file is replaced. `uninstall` removes the state directory, so the documentation says to copy an archive away (`--out`, Download) |
| D49 | **Restore.** Verify the archive, then check what would be left: the schema for `dpistack.conf`, `suricata -T` on the restored `suricata.yaml` and `local.rules` together (`suricata_check_set` takes the second candidate), a non-empty `evebox.yaml` and `ntopng.conf`. Suricata not installed: the check is skipped with a line saying so (a restore onto a bare host is a normal case). Then under the installer lock each file is copied to `backups/`, replaced atomically; a failed write puts every replaced file back. A restore leaves the render hash alone (as `config-write` does), so the installer treats the files as hand-edited; it applies nothing, the next step is `dpistack reconfigure` |
| D50 | **Dry run** prints `new:`, `same:` or `changed:` per file and a unified diff; `users.json` is shown as changed without a diff because it holds password hashes |
| D51 | **The panel cannot choose a path.** For the panel (`sudo` as `dpistack` or `DPISTACK_CALLER=panel`) `--out` and any argument that is not a bare `*.tar.gz` name give exit 5, so a stolen session cannot make root read or write elsewhere. Download is read by the panel itself from `-backups-dir` (the archive group is `dpistack`), refuses a link and a name that is not a bare file name. A real restore from the panel needs `acknowledged:true`; the screen always runs the dry run first and asks |

Tests: `tests/backup.bats` (20), `panel/internal/api/backups_test.go` (9) and the Backups rows of the route table in `users_test.go`, `panel/web/test/backups.test.mjs`, `-backups-dir` in `tests/panel_step.bats`.

### 18.37 Task 37 (second part): the shell of the panel (v0.34.0)

**Status:** task 37 is done except the alert bell (task 43); the top bar is in 18.49. **Done here:** the menu in groups, routes by hash, the folded menu, the permission-aware hiding of groups and entries; the corner, Build info and the look are in 18.35.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R180 | medium | the rule `#overview[data-collapsed]` (an id and an attribute) beats the narrow layout, so a user who folded the menu on a desktop and then narrowed the window got a broken grid | the folded rules are inside `min-width` media in both stylesheets and the fold button is hidden on a narrow screen |
| R181 | medium | reading `window.localStorage` can itself throw in some browsers, and a first load would stop | the read is inside `try` and the menu starts expanded |
| R182 | low | an address naming a screen the user has no permission for would show an empty screen | it opens Overview, by the same rule that hides the entry; `hashchange` is ignored while signed out |
| R183 | low | a group heading would stay when every entry under it is hidden | `syncGroups` hides the group; a test |

Open: the top bar; Traffic, IPS, Exceptions, Health and Security join the menu with their tasks.

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D52 | **Only screens that exist are in the menu.** Rule 1 of the tasks 38-45 (nothing is shown that the program cannot do) applies to the menu too, so there are no greyed entries for later tasks. Groups: Monitoring (Overview, Events, Metrics, Alerts), Protection (Rules), System (Components, Logs, Tests, Backups, Configs), Admin (Settings, Audit, Account). `app.js` and a test keep every screen in exactly one group |
| D53 | **Routes are `#<screen>`.** `showView` sets the hash, `hashchange` shows the screen (back and forward work), the first load opens the screen of the address. A name that is not a screen, or a screen the user has no permission for (the same rule that hides its entry), opens Overview. The hash holds nothing else, so no value reaches the history |
| D54 | **The folded menu** is an attribute on the signed-in page and the choice is kept in `localStorage` (`dpistack.nav.collapsed`), read and written inside `try`, because some browsers refuse storage. It applies only on wide screens: the narrow layout has its own menu |

Tests: `panel/web/test/shell.test.mjs` (5).

### 18.38 Task 38: Overview v2, system health and topology (v0.35.0 to v0.37.0)

**Status:** done; the last part (the Network screen) is in 18.50. **Done here:** `GET /api/system`; on the Overview the host cards and the interfaces table, four state cards, warnings, alerts by severity, the latest alerts, the traffic graph and the watchdog warnings.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R184 | medium | `/` and `/var/log` on one filesystem were reported as two disks | the disks are deduplicated by filesystem id, the first path is shown; a test |
| R185 | medium | the first CPU sample has no rate and would have shown 0 % | `percent` is `null` on the first answer and the screen says "measuring"; a test |
| R186 | medium | a failing extra source (a 404 of `/api/system`, a 503 of the metrics) would have been shown as an error of the whole Overview, or have signed the user out | an extra part that fails is left out; only a 401 signs the user out; tests for each source |
| R187 | low | the existing poll test counted the new extra requests as status polls and failed | it counts only the status polls |
| R188 | low | D60 said the stale rules update warning needed a new endpoint, but the watchdog already has `rules.age` | the Overview repeats `rules.age` and `suricata.eve_fresh` when they are warn or crit (D62) |
| R189 | medium | the state and host cards had no layout: no padding, and the label, value, badge and note ran together in one line (seen in a screenshot from the user, then reproduced in headless Firefox). The look had been reported as "not checked in a browser" three times | `.stat` is a grid with padding in both stylesheets, `#glance-box` and the `Latest` heading have spacing; the page was rendered in headless Firefox against a mock API and looked at |

Open: the interface counters are totals since boot (no rate); `docker_socket` and `systemd_present` only say that a file or a directory exists, not that the daemon is healthy; "Alerts, 24 h" counts the latest 200 alerts only.

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D55 | **Nothing is run for `/api/system`.** It reads `/proc/uptime`, `loadavg`, `stat`, `meminfo`, `/sys/class/net/*` and statfs. The CPU share needs two samples, so the first answer has `percent: null` and the screen says "measuring"; the reader keeps the previous sample, so the share is the average since the last call (the Overview calls every 10 s) |
| D56 | **Honest names for what is only a hint.** `systemd_present` is the directory `/run/systemd/system`, `docker_socket` is the file `/var/run/docker.sock`. They do not say that the daemon is healthy; the state of the parts stays in `/api/status`. In the docker panel the numbers are those of the host (`pid: host`), the disks are those of the container's mounts |
| D57 | **The host part is extra.** When `/api/system` fails (switched off, not readable) the Host section hides and the Overview shows the rest; only a 401 signs the user out. A card for data the host did not give is left out, not shown as 0 |

Tests: `panel/internal/system/system_test.go` (5), `panel/internal/api/system_test.go` (3) and the `/api/system` row of the route table, `panel/web/test/system.test.mjs` (5), two cases in `panel/web/test/poll.test.mjs`.

Second part (v0.36.0), decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D58 | **No new endpoint: the cards are made in the browser from answers that exist.** The Overview asks `/api/status`, `/api/system`, `/api/mode` and `/api/eve?type=alert&limit=200` together every 10 s. A part whose source fails (the viewer off, `ctl` unavailable) is left out, never shown as zero; only a 401 signs the user out. The model is `panel/web/modules/overview-model.js`, pure functions |
| D59 | **Honest windows.** "Alerts, 24 h" counts the alerts of the latest 200 whose time is within 24 hours; when 200 were read the screen says "of the latest 200 alerts". Alerts without a time are not counted. Severity is the EVE number: 1 high, 2 medium, 3 low, anything else unknown |
| D60 | **What counts as a warning:** a component that failed; one that is stopped but set to start on boot; Suricata running with no interface set to capture; packets dropped on the capture interfaces since boot; a disk at least 90 % full. Each is a sentence about a fact the screen has. The stale rules update warning needs the date of the last update, which no endpoint gives yet |

Tests: `panel/web/test/overview-model.test.mjs` (8), three cases in `poll.test.mjs`.

Third part (v0.37.0), decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D61 | **The traffic graph reuses the Metrics screen.** The Overview draws the `pps` and `drops` cards of the last hour with the same `seriesCard` as `/metrics`, from `GET /api/metrics?range=1h` (the server samples every 30 s). Without metrics (503) the block hides; a series that cannot exist stays a note with its reason, never a flat line |
| D62 | **The stale rules update warning is the watchdog's own check, not a new one.** `rules.age` (`WATCH_RULES_WARN_DAYS`, `WATCH_RULES_CRIT_DAYS`, mtime of `suricata.rules`, off with `RULES_UPDATE=off`) and `suricata.eve_fresh` are repeated in the warnings of the Overview when they are `warn` or `crit`, with the check's own detail line as the sentence. The process, port, drop and disk checks are not repeated: the screen says those from its own data. So there is no "last rules update" endpoint; this supersedes the remark in D60 |

Tests: three more cases in `overview-model.test.mjs` and `poll.test.mjs`.

### 18.39 Task 39: Traffic Explorer (v0.40.0)

**Status:** done. The screen is called Traffic (menu group Monitoring, between Network and Events, the permission `view`). It only reads.

**What it does:** four tabs over the newest events. Devices: one row per address with connections, sent, received, application names, the number of other addresses and the last time seen; a click on a row opens that device (its totals, its applications, its domains) and switches to its connections. Applications: connections and traffic per `app_proto`, a connection with none is counted as `unknown` and not hidden. Domains: what DNS queries asked for and what TLS handshakes named (the SNI), with the hosts that asked. Connections: the flow events as rows. One text filter works on every tab (address, port, protocol, application, domain). A link opens ntopng for per host history. Where the data is not there the page says exactly that: the event view is off, no `eve.json` yet, no `flow` in `EVE_TYPES`, no flow ended yet, no `app_proto`, no DNS events, no TLS events, and that MAC addresses are not in the events.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R213 | medium | the ntopng link fell back to port 3000 when `/api/settings` did not answer or had no `NTOPNG_PORT`, so the link could point at a port nothing listens on; found by the test of `ntopngUrl` written for the task | `ntopngUrl` returns no link unless `NTOPNG_PORT` is in the answer and valid; `NTOPNG_ENABLE=no` gives none either |
| R214 | low | a screen that adds listeners to elements that stay in the page (the tabs, the filter, the switch) stacks them every time the user comes back to it | the stop function of the screen removes the three listeners, and the filter and the switch start empty |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D74 | **No new endpoint.** The screen reads `GET /api/eve?type=flow|dns|tls&limit=500` and `GET /api/settings` (for the ntopng port), polls every 10 s while it is open, and builds every table in `panel/web/modules/traffic-model.js`. The server keeps 500 events per type (4.8), so every figure means "in the newest events", never "all time"; the screen does not claim more |
| D75 | **A device is a private address.** The panel does not read `HOME_NET`, so private, link local and loopback addresses are devices and a switch ("External addresses") adds the rest. Traffic is counted from each end's own side: in a flow event `src_ip` started the flow, so `bytes_toserver` is what it sent and `bytes_toclient` what it received, and the other end gets the opposite |
| D76 | **No MAC addresses.** Suricata writes them only with the `ethernet` option of `eve-log`, which the installer does not set; turning it on changes the rendered `suricata.yaml` and is a decision for the owner, not part of this task. The page says that devices are told apart by IP address only. If the option is switched on later the model can read `ether.src_mac` and `ether.dest_mac` |
| D77 | **Application names come only from `app_proto`.** There are no separate nDPI fields in EVE (A2, 4.7); a flow whose `app_proto` is empty or `failed` is `unknown`. nDPI categories and risks are not shown on this screen |

Tests: `panel/web/test/traffic.test.mjs` (15): the local address ranges, the flow rows (a flow without both addresses, a failed `app_proto`, bad byte counts), the direction of the bytes at both ends and the external switch, the order of the devices, applications and peers without repeats, the `unknown` application, domains (DNS answers do not count, TLS joins the same name, case and the trailing dot), the filters, the detail of one device, every message of `availability`, `ntopngUrl` (host, https, IPv6, disabled, bad port, no settings), the view with text, device and switch, and the page (view, menu entry in Monitoring, route, element ids). The menu test "every screen is in exactly one group" covers the new entry.

Open: a flow event is written when the flow ends, so a long connection shows up late; the tables show 100 rows and ask for the filter beyond that; with Suricata in a container or the events view off the screen shows the reason and nothing else.

### 18.40 Task 40: the Events workspace and exceptions (v0.41.0)

**Status:** done. Two screens and one command, and the command is the only writer, so the CLI and the dashboard cannot differ.

**Events workspace (Events screen):** filters by address, rule number, category, protocol, severity, domain and time (15 minutes to 7 days, sent to the server as `since`); grouping by rule, source, destination or category (a click on a group filters by it); for one event, the events of the same flow (`flow_id`), the history of its rule (how often, first and last time, the most frequent addresses) and Create exception (for an alert); export of what is shown as JSON or CSV. The line above the list says how many of the loaded events pass; the filters other than type, text and time work on the loaded events (at most 500), and the screen says so.

**Exceptions (Exceptions screen, group Protection; `dpistack exceptions list|add|remove|prune`):** an entry is a line of Suricata's own `threshold.config`, with one comment line before it that holds when, by whom, until when and why:

```
# dpistack: added=2026-11-08 expires=2026-12-08 by=admin note=printer scans
suppress gen_id 1, sig_id 2001219, track by_src, ip 10.0.0.5
```

Kinds: `suppress` for one address (`--track src|dst --ip ADDR`) or, with no address, for every address; `limit` (at most N alerts per S seconds for each address of one side). A change is checked with `suricata -T` on the candidate file before anything is written, backed up, and a running Suricata is reloaded. The file is created by the Suricata step (a header only), named in `suricata.yaml` (`threshold-file`), part of backups and an editable name in Configs (ten files now). Lines that are not entries (hand written) are kept as they are and listed as `not managed`.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R215 | **high** | the CSV export carries text an attacker controls (the rule name, a DNS name, an SNI): a value that starts with `=`, `+`, `-` or `@` is run as a formula when the file is opened in a spreadsheet | `cell()` of `events-model.js` puts an apostrophe before such a value (and before a tab or a carriage return) and quotes commas, quotes and line breaks; the test feeds `=cmd|' /C calc'!A0` and `=HYPERLINK(...)` |
| R216 | low | a `flow_id` above 2^53 loses digits in the browser, so the server's text search for it can find nothing | Related events adds the events already on the screen to the answer of the search, and the limit is stated in Open |
| R217 | low | `tests/exceptions.bats` used a bare `! command` before its last line, which bats ignores; the repository test R138 caught it in CI (Ubuntu 22.04) and the check of `config-write` piped into `run`, so its status was never asserted | each negation is `run` plus a status check; the `config-write` check asserts exit 3 |

Decisions (\"choose yourself\", and the owner's answers of 2026-11-08):

| id | decision |
| --- | --- |
| D78 | **One writer, Suricata's own format.** Exceptions live in `threshold.config` in Suricata's syntax; nothing is rendered, so there is nothing to drift. The CLI, the panel (through `/api/exceptions`) and the watchdog all call `dpistack exceptions`. Settings parity: the one setting, `EXCEPTIONS_DEFAULT_DAYS`, is in the schema, so Settings, `dpistack settings` and the install menu all have it |
| D79 | **Expiry is optional.** `--never` (the screen: Expiry, never) or `EXCEPTIONS_DEFAULT_DAYS=0` make an entry that stays until removed; `--days N` is 1 to 3650; with neither the key decides (30 out of the box). An expiry is a UTC date and that day is the last one in force. Suricata does not know dates, so the watchdog runs `exceptions prune` on every tick; until then an expired entry still works. An entry whose comment is missing or damaged never expires: it is not dpistack's to drop. `prune` writes one audit line, only when it removed something |
| D80 | **A bare SID is allowed.** `suppress` with no `--ip` silences the rule for every address; the CLI prints a warning and the screen asks for a confirmation. The narrowest scope is what Create exception offers first: the rule and the source address of the alert |
| D81 | **No new endpoint for the workspace.** Events are read with `GET /api/eve` (type, text, `since`, limit up to 500); everything else is the browser's. The exceptions routes are in 4.8; reading needs `view`, changing needs `rules.edit`, and `--by` is the signed in user, never a field of the body |
| D82 | **No interactive menu entry for exceptions.** The install menu builds its sections from the schema, so the key is there; the entries are managed with the verb, as `rules-sid` is. The audit log records `add` and `remove` (and a `prune` that removed something) |
| D83 | **Hand written lines stay.** A line of `threshold.config` that is not a suppress or limit entry of the form above is listed as `not managed`, never removed by `remove` or `prune`, and kept by every rewrite |

Tests: `tests/exceptions.bats` (19): the file and the yaml line after install, a second install keeps edits, the syntax and data of suppress, a bare SID, a limit, `--never`, `EXCEPTIONS_DEFAULT_DAYS` 0 and 7 and the default 30, list as text and JSON, prune (only the expired, hand lines kept, the last day still in force), remove, a duplicate, every refused argument with its exit code (5 for a value, 2 for a combination), a file that fails `suricata -T` is never written (3), the check sees the candidate file, a running Suricata is reloaded and a stopped one is left alone, backup and `config-read`/`config-write` of the file, the usage text and the audit log, the watchdog pruning on its run and logging only then. `panel/internal/api/exceptions_test.go` (5): the list, the exact arguments the verb receives (the user from the session, never from the body), every value checked before ctl, every exit code mapped (400, 500, 422 with the output, 409), permissions (401, 403 for a viewer and an analyst, 200 for operator, admin and a custom role with `rules.edit`). `panel/web/test/exceptions.test.mjs` (12) and `events-workspace.test.mjs` (13): the words for scope and expiry, the order, the summary, the form checks and warnings, the defaults taken from an alert, every filter, grouping, related events, the history of a rule, CSV quoting and the formula guard, the export names, the page and its element ids, no `innerHTML` and no browser storage. `devnote.test.mjs` (4): the under development sentence is the same everywhere (rule 12).

Open: the filters work on the newest 500 events, not on the whole file, and a `flow_id` above 2^53 can lose digits (R216); the history of a rule reads the newest 500 alerts that contain the number; a threshold entry written by hand with `type threshold` or `both` is kept but shown as `not managed`; the interactive CLI shows no list of exceptions (the verb does).

### 18.41 Task 41: Rules v2 (v0.42.0)

**Status:** done. It is a part of the Rules screen (same view, its own module `rules2.js`); every number is the answer of a `dpistack` verb, so the CLI shows the same.

**What it does:** the rule sets with their counts (the rules in use, `local.rules`, every enabled source: total, enabled, disabled, not loaded, when downloaded); the history of the last 10 updates (time, updated or failed and restored, the numbers); a rule search by category (`classtype`), source, state and text, with disabled rules included; an editor for `local.rules` with Check (a line that is no rule, a rule with no sid, a sid used twice, a sid the rule set already uses, what `suricata -T` says) and Save or Save and apply through the same `/api/config/local.rules` as Configs; the saved versions of the file with a comparison against the editor and a way to put one back in the editor.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R218 | medium | the description of a rule was cut at the first `"` inside `msg`, but a rule writes a quote in its text as `\"` and a semicolon as `\;`; found by the test of `rules-find` with such a rule | the extraction in `rules-describe`, `rules-find` and the conflict message of `rules-local check` reads escapes and shows the text unescaped; `rules-search` (older, documented in 4.5) has the same limit and is left as it is, see Open |
| R219 | low | `rules-search` skips every rule that is commented out, so a rule disabled by default or by `disable.conf` can never be found from the screen, and that is exactly the rule one looks for to turn on | `rules-find` searches disabled rules too and says the state of each |

Decisions (\"choose yourself\"):

| id | decision |
| --- | --- |
| D84 | **Counts per source come from what suricata-update itself keeps.** It stores each source in `<data dir>/update/cache` as `<md5 of the URL>-<file name of the URL>` and writes the merged set with a disabled rule as `# alert ...`; the URL comes from the source index (`cache/index.yaml`) or from the `url` of a custom source file, and the newest cache file with that file name is counted. The state of each rule is read from the merged set by sid, so a rule turned off in `disable.conf` counts as disabled. A source that was never downloaded has no numbers and says so (not zero). All of this was checked by running suricata-update 1.3.3 offline on a built cache |
| D85 | **The history is written by `rules-update`.** One JSON line per update in `/var/lib/dpistack/rules-updates.jsonl`, the last 100 kept, with the numbers of the line `Writing rules to ...: total: N; enabled: N; added: N; removed N; modified: N` and `parsed:false` when the tool did not print it; a failed update (rolled back) is recorded as `failed`. The history starts with the first update after the upgrade; nothing is invented for the past. A history that cannot be written never makes an update fail |
| D86 | **The check of `local.rules` is strict on the screen and the CLI keeps the old rule.** `rules-local check` reports problems (no rule, no sid, duplicate, conflict with the rule set, `suricata -T` refusing) and warnings (a sid outside 9000000 to 9999999, Suricata not installed). The screen enables Save only after a check with no problems of the exact text in the editor; `config-write` itself still needs only `suricata -T` to pass, so a script can save what the screen would stop. The verb never writes |
| D87 | **The history of changes is the backups that already exist.** Every change of a config file makes `backups/<file>.<time>`; `config-history` lists them and prints one, and the screen compares a version with the editor in the browser (up to 2000 lines, a longer file is said not to be compared). Nothing new is stored |
| D88 | **`rules-find` is a new verb; `rules-search` is not changed.** The text of 4.5 for `rules-search` and its tests stay true. Category is the `classtype` of the rule, provider is the source |
| D89 | **One screen, two modules.** The Rules view starts `rules.js` (sources, groups, one rule) and `rules2.js` (the rest) and stops both when it is left |

Tests: `tests/rules_v2.bats` (24): the counts of the merged set, `local.rules` and each source by the state in the merged set (a tar.gz and a plain cache file named as suricata-update names them), a source never downloaded, a custom source with its own url and a rule the set lacks, the newest cache file and a checksum file ignored, text output; `rules-describe` from both files, JSON safe messages, every refused argument; `rules-local check` for a sound file, each kind of problem with its line, the warning for the sid range, what `suricata -T` says, nothing written, the size limit and bad arguments; the history after an update with the numbers, a failed update, the cap of 100 lines and the text form; `config-history` newest first, one version, refusals; `rules-find` by category (case, disabled rules), source (and an unknown one), the combination of filters, the cap of 50, every refusal; `rules-facets`; the usage text and that none of these reads is audited. `panel/internal/api/rules_v2_test.go` (10): the JSON of each verb passed on unchanged, an answer that is not JSON is a 500, the arguments built from the filters, every value checked before ctl, the body of the check on stdin, the 1 MiB limit, the refusal mapped, the permissions (401, 403 for a viewer, an analyst and an operator on config history). `panel/web/test/rules2-model.test.mjs` (12) and `rules2-page.test.mjs` (4): the rows and words, no numbers for a source never downloaded, the query of the search, the report of the check and when Save is allowed, the line comparison and its limit, the page wiring, no `innerHTML`, the save request identical to Configs.

Open: a source whose URL has a file name shared with another enabled source can be counted from the wrong cache file; `rules-search` still stops a description at the first `\"` (R218) and still skips disabled rules (R219) and the screens use `rules-find` instead; the history of updates starts empty after the upgrade; the comparison is line by line, so a moved block shows as removed and added.

### 18.42 Task 42: the IPS page (v0.43.0)

**Status:** done. It is a screen of its own (menu group Protection); every number is the answer of `dpistack ips status` or `dpistack ips test`, so the CLI shows the same. Switching between IDS and IPS stays on Components, where it is confirmed and counted down.

**What it does:** the readiness of IPS as a list of checks (the mode, `suricata.service`, the queue rules in iptables or nft, whether a process listens on the queue, the confirmation timer), the packet counters of the newest stats event (accepted, blocked, rejected, replaced), the number of active and disabled drop rules in the rule set and in `local.rules`, the latest blocked events, and the **rule test**: it replays a shipped pcap through Suricata offline with the chosen rules and says which would drop. It never touches live traffic: the replay writes into a private temporary directory and the main `eve.json` is not opened for writing.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R220 | medium | nothing said whether IPS was really inspecting: `mode status` showed the mode, the method and the countdown, and with `--queue-bypass` a Suricata that is not bound to the queue lets all traffic through while the page says IPS | `ips status` checks that the queue rules exist and that a process listens on queue 0, and `ready` is false when a check fails |
| R221 | low | the first version of `ips test --sid` built a jq expression that does not compile (`elif` with a binding in its condition), so the verb printed an error instead of JSON for every named sid; found by the test of named sids before the commit | the expression is rewritten with `//` and a binding after it; the test asserts every state |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D90 | **One verb `ips` with two sub-verbs.** `ips status` and `ips test`, both read only, so neither is audited by the CLI (4.5: only verbs that change something are); the code lives in `lib/ips.sh` next to the firewall helpers, no new file |
| D91 | **The queue is checked in `/proc/net/netfilter/nfnetlink_queue`.** A line whose first field is the queue number (0) means a process listens; the path comes from `paths.sh` (`path_proc_nfqueue`). With `IPS_METHOD=afpacket` the firewall and the queue checks are `na`, and in IDS mode they are `na` too: a failing check is reported only where IPS needs it |
| D92 | **Counters and blocked events are read from `eve.json`.** The counters are `stats.ips.{accepted,blocked,rejected,replaced}` of the newest stats event in the last 4 MiB (`null` when there is none); a blocked event is an `alert` event with `alert.action` `blocked` in the last 8 MiB, the newest 20 first. The watchdog reads the file the same way |
| D93 | **The rule test replays a shipped pcap with `--simulate-ips`.** Only a pcap by name from `tests/data` (a short word, never a path; now `bittorrent`) is accepted, so the page cannot be made to read a file. Without `--sid` the active drop-type rules (`drop`, `reject*`) are replayed, with `--sid` up to 20 sids from `local.rules` and the rule set, as written: an `alert` rule is reported as `alert_only`, it is not turned into a drop. A rule that needs the nDPI plugin when it is not installed is `needs_ndpi`. `HOME_NET` is `any` in the replay, as in the BitTorrent test. A Suricata in a container or none is `ran:false` with a reason, not an error |
| D94 | **The routes are `GET /api/ips` and `POST /api/ips/test`.** The page needs the permission `view`, the test `tests.run` (an analyst has it, a viewer has not). One test runs at a time (409), because loading the rule set is heavy; the bodies are checked in the panel with the same patterns as the verb (numbers only, 20 at most, a short lowercase pcap name) before the verb is called, and the panel does not audit the test (it changes nothing) |
| D95 | **The screen polls every 5 s and keeps the test apart.** `ips.js` reads `/api/ips` like the mode block does; a failing read shows its message and leaves the rest, a 401 signs out; the test button is disabled while a test runs and says that loading the rules can take a minute |

Tests: `tests/ips_page.bats` (17: 16 at v0.43.0 and the cut line of R222; the audit check was corrected in v0.44.0, R223), `panel/internal/api/ips_test.go` (6: the JSON passes through unchanged, a verb that printed text is a server error, the arguments reach the verb, every bad body is refused before the verb, exit code 5 is a 400, the permissions), `panel/web/test/ips.test.mjs` (12: the headline, the levels, the counters, the rule numbers, the test summary, drawing, a failing read and a 401, the test refusing a bad number before any request, an empty field testing all drop rules, a failing test freeing the button, the page and the route). The full gate (shfmt, shellcheck, security, bundle, bats, gofmt, vet, go test, the panel scripts) was run on the final tree.

Open: The names `stats.ips.*`, the action `blocked`, the flag `--simulate-ips` and the format of `nfnetlink_queue` come from the Suricata and kernel documentation, not from a run on a host; the tests use a stub that writes what the code expects, so a difference in a real version would show only on a host (the first thing to check on a test machine is `dpistack ips status` in IPS mode and `dpistack ips test` on a host with Suricata). The only shipped pcap is the BitTorrent one, so most drop rules answer `no_match`: the test shows that a rule loads and would drop when it matches, not that it matches the traffic of this network; a pcap of the person's own cannot be given (D93). The counters and the blocked events depend on `EVE_TYPES` having `stats` and `alert`; with `EVE_FILE=no` the page says there are none. Whether the queue is really bound is read, not tested with a packet.

### 18.43 Task 43: the Alert Center (v0.44.0)

**Status:** done. It is the top of the Alerts screen; the feed of status changes that the screen had stays below it, unchanged. The bell of the top bar, the one piece of task 37 that waited (D66), is done here.

**What it does:** every alert of the watchdog and of Suricata, with a state a person gives it: **new**, **acknowledged**, **snoozed** until a time, **resolved**; who decided and why; a list of the decisions; filters by state, source and level. The same through `dpistack alerts` on the command line.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R222 | medium | the `ips status` readers of task 42 (`ips_last_stats`, `ips_last_blocked`) piped the tail of `eve.json` straight into `jq`, which stops at the first line that is not JSON, and `tail -c` cuts the first line: one cut line could hide every counter and every blocked event; found while writing the same reader for alerts | both read with `jq -cR 'fromjson? ...'`, which skips a line that is not JSON; a test with broken lines in the middle of the file |
| R223 | low | the test of task 42 "ips test and ips status are not audited" looked at `var/lib/dpistack/audit.jsonl`, but the audit file is `audit/audit.jsonl`, so it passed whatever the verbs did | the right path, and a control: an audited verb must write to that file before the empty check means anything; the alert test checks the same way |
| R224 | medium | the first draft of the panel route took `/api/alerts` and overwrote `internal/api/alerts.go`, which already served the feed of status changes to the Alerts screen; `go vet` found it (an existing test named something the draft no longer had) before anything was committed | the file is restored; the Alert Center has its own file and its own routes, `/api/alert-center`; a test that `GET /api/alerts` still answers |
| R225 | low | a query with a `;` (`?state=new;rm`) is dropped silently by Go's parser, so a bad filter was ignored and the full list came back with 200 | the query is parsed with `url.ParseQuery` and a query that does not parse is 400 |
| R226 | low | after a refused change the screen read the list again and that wiped the server's message from the page; the node test found it | the message is put back after the read |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D96 | **One verb `alerts` with six sub-verbs** (`list`, `history`, `ack`, `snooze`, `resolve`, `reopen`) in a new file `lib/alerts.sh`, sourced by `install.sh`; the path comes from `paths.sh` (`path_alerts_state`). The four that change a state are audited (`audit_wanted`), reading is not. The panel is only a layer over the verb, as on the IPS page, so the CLI and the page cannot disagree |
| D97 | **What an alert is, and what is stored.** A watchdog alert is a check of `health.json` that is `warn` or `crit` (key `watch:<id>`, the level is the status). A Suricata alert is the alert events of the last 8 MiB of `eve.json` grouped by rule (key `sid:<number>`; severity 1 is `crit`, 2 `warn`, 3 and more `info`; the count, the first and the last time). **Nothing about an alert is stored, only what people decided**, in `/var/lib/dpistack/alerts-state.json`: the decision, the time, who, the note, the time of a snooze, and the title and level the alert had, so a decided alert can still be shown after it cleared |
| D98 | **The states.** No decision is **new**. **Acknowledged** stays until it is reopened, resolved or cleared. **Snoozed** (1 h, 4 h, 24 h or 7 d, nothing else) turns to new at the second it ends. **Resolved** stays until the alert is newer than the decision: a Suricata event with a later time, or a status change of the check after it (compared on the first 19 characters of the UTC time, so the two formats of Suricata and of the watchdog compare). An alert with a decision whose condition is gone is listed as resolved with `cleared:true` (its button is "Dismiss"); an alert nobody touched that cleared on its own is not listed, it is in the history as a status change of the watchdog |
| D99 | **Retention.** On the next change, decisions of resolved or cleared alerts older than 30 days are dropped and the history is cut to the last 500 entries. They are constants in the code, not config keys: the schema of 4.3 is not extended |
| D100 | **One writer, a lock, an atomic file.** Only the verb writes the file, as root; `flock` on `alerts-state.lock`, a temporary file in the same directory and `mv`, mode 0644. A damaged file counts as empty and the next change rewrites it. The panel passes `--by` with the panel user (the account that runs the verb through sudo is the panel's, not a person). The panel needs `events.ack` for a change (it existed in the roles, analysts and operators have it, and no route used it until now) and `view` for reading |
| D101 | **The routes are `/api/alert-center`, beside `GET /api/alerts`.** The old route is the feed of status changes of `events.jsonl` and the Alerts screen uses it; it is not touched. The screen shows the Alert Center first, then the Decisions, then the feed under "Status changes". The **bell** is a link chip `N new alerts` (or `No new alerts`) in the top bar, red with a critical new alert, yellow with others, green with none, to `#alerts`; it is read with the other chips every 15 s from `/api/alert-center?state=new` and is hidden while that read fails |
| D102 | **Notes use the pattern of the exceptions** (80 characters of letters, digits and `. _ : / @ + , = -`), checked by the screen, the panel and the verb. A decision changes only what the page shows: the page says so, and sends a person who wants Suricata to stop alerting to Exceptions |

Tests: `tests/alerts.bats` (18), `panel/internal/api/alertcenter_test.go` (8: the JSON passes through, the filters reach the verb as arguments, bad filters and bodies are refused before the verb, the history limit, the user goes to `--by`, exit code 5 is a 400, the permissions, the old feed still answers), the five new routes in the table of `users_test.go` (checked against every role), `panel/web/test/alertcenter.test.mjs` (17: the actions per state, the words, the query, the body and its note, the screen drawing, no buttons without `events.ack`, a click posting the note and reading again, the snooze time, a bad note refused before a request, a failing read, a refused change and a 401, the filters and the removed listeners, the bell and its failure, the page and the wiring). The full gate (shfmt, shellcheck, security, bundle, bats, gofmt, vet, go test, the panel scripts) was run on the final tree.

Open: A Suricata alert exists only as far as the last 8 MiB of `eve.json` goes: on a busy sensor an old rule falls out of the window and its count is the count of the window, not of all time; an alert nobody decided on that falls out simply vanishes. Acknowledging or snoozing does not silence Suricata and does not stop any notification (there is none: no mail or webhook, the spec had none). The bell and the screen poll, so a change by someone else shows after up to 10 or 15 s. The permission to change a state is `events.ack`, which every operator and analyst has: a finer split (who may snooze for 7 days) was not asked for.

### 18.44 Task 44: Settings v2 (v0.45.0)

**Status:** done. The Settings screen of 18.22 keeps its checks, its apply, its heavy job and its secrets; what is new is how it is laid out and what it tells you.

**What it does:** three columns: **categories** with a **search** and the standard or advanced level; the **keys** of the category (or the search results); and the **details** of the key in focus with the **staged change** and the **profiles**. For every key it shows the default, the allowed values, what it depends on and what a change touches. A key that does not apply with the values as they are (for example `LAN_CIDR` while `ACCESS_MODE` is not `lan`) is dimmed with the reason, and that follows each edit at once. The staged change is a diff, old to new, with the weight; **Apply opens only after a check of exactly these values has passed**. A profile is a named set of keys saved and loaded into the staged change.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R227 | medium | nothing told a person which settings mean anything now: the rules existed only as code of the guided setup (`menu_key_skipped`), so the screen showed `NGINX_CERT` to someone on `localhost` as a thing to fill in | the rules are data in the schema (`SCHEMA_DEPENDS`) that `settings list --json` serves and the screen evaluates live; a test compares the table with `menu_key_skipped` over every value of every switch, alone and in pairs, and was checked to fail when a rule is broken |
| R228 | low | the screen let you press Apply at once after an edit; the check ran inside the apply, so the person never saw the diff or what restarts before it started | Apply opens only after a check of exactly the staged values passed; any later edit closes it again; the staged change is a table of old and new values with the weight and the components touched |
| R229 | low | the first wording of the search note said "1 more matches"; the node test found it | the plural is right, and both forms are asserted |
| R230 | low | the `gate` jobs ran close to their 30 minute limit: in task 43 the PR run was cancelled at the limit (the same commit passed on the push in 24 to 26 minutes, no test failed) and only a re-run got it through | the limit is 45 minutes, as `release.yml` already has (D103) |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D103 | **The gate may run 45 minutes.** `timeout-minutes` of the `gate` job is 45 (it was 30); the gate grows with every task and a slow runner must not cancel a green commit; with the 24.04 job gone (D109) the slow one is gone too, the limit stays as a margin. The other jobs keep their limits |
| D104 | **When a key applies is data in the schema.** `SCHEMA_DEPENDS[KEY]` holds conditions, all of which must hold: `OTHER=a\|b` (one of), `OTHER!=a\|b` (none of), `OTHER~item` (a comma list that has it). They are exactly the rules of `menu_key_skipped` and nothing more: for example `EVE_MAX_SIZE_MB` is not tied to `EVE_ROTATE=size`, although 4.3 says it is needed there, because the guided setup would then change what it asks. `schema_depends_ok` evaluates a key against a getter of values. The generated config reference (EN and RU) is not changed by this (see Open) |
| D105 | **What a change touches is the steps that the schema already had**, given a label (`SCHEMA_STEP_LABEL`: Suricata, the nDPI plugin, the rules and their updater, the test checks, EveBox, nginx and the firewall and the listen addresses, Redis, ntopng, this panel, the watchdog, the metrics storage and export, node_exporter, Grafana). The words "light" and "heavy" are those of 5.3 |
| D106 | **Profiles are `profiles.json` and one verb.** `/var/lib/dpistack/profiles.json` (`path_profiles_json`), written only by `dpistack settings profile` as root, under `flock` on `profiles.lock`, replaced atomically, mode 0644; a damaged file counts as empty. A profile has a name (1 to 32 of `a-z 0-9 - _`), who saved it and when, and up to 100 `KEY=VALUE`; at most 50 profiles. A secret never goes in. A save is checked with `settings check` against the config as it is now, so a profile that would be refused is not stored; that check can pass here and fail on another host, where the usual check of an apply stops it. `apply` is `settings set` with the pairs of the profile, so the checks, the weight and the confirmation of a wider access are not bypassed. `save`, `delete` and `apply` are audited. The code is `lib/profiles.sh`, sourced by `install.sh` |
| D107 | **The routes only pass the verbs on, and nothing applies a profile.** `GET /api/settings/profiles` and `/{name}` need `view`; `PUT` and `DELETE` need `settings.edit`; the body of a save is `{values}` like the other settings routes, the pairs go on stdin and the panel user on `--by`. Loading a profile on the screen puts its values into the staged change (after asking, when something is already staged), so a profile goes through the same diff, check and apply as a hand edit |
| D108 | **The screen.** Three columns that become one below 70 rem; the standard and advanced levels are the existing level of the schema behind the switch "Show advanced settings"; the search matches a key name, a description or a group title and reports the advanced matches it hides; a key that does not apply is dimmed, not hidden, so it can still be set; the details follow the focus; "Save staged changes" and "Save all values" are two buttons because they are two different things to want. The check, apply, job and secret code of 18.22 is kept |
| D109 | **The CI gate runs on Ubuntu 22.04 only** (the owner's decision, 2026-11-11; replaced by D110 the same day). `ci.yml` has `os: [ubuntu-22.04]`, so the check is `gate (ubuntu-22.04)`; the required checks of `main` no longer name `gate (ubuntu-24.04)` (changed on GitHub before this was merged, because a required check that no longer exists would block every merge). The matrix stays a list of one, so the name of the check does not change and a second system is one line. What this gives up: the tools of the 24.04 runner (shellcheck, shfmt, bats, Go) are no longer run against the code; Ubuntu 24.04 stays a supported platform, confirmed by a run on a stand as section 11 asks, not by the CI. The other jobs (`lint workflows`, the security jobs, the release and the Suricata watch) still use the `ubuntu-24.04` runner image |
| D110 | **The CI gate moves to Ubuntu 24.04** (the owner's decision, 2026-11-11, replacing D109). `ci.yml` has `os: [ubuntu-24.04]`, so the check is `gate (ubuntu-24.04)`; the required checks of `main` name it instead of `gate (ubuntu-22.04)` (changed on GitHub before the workflow, so no merge was ever left waiting for a check that does not exist). It is still a list of one. What it gives up is the mirror of D109: the tools of the 22.04 runner are no longer run against the code, and Ubuntu 22.04 stays a supported platform, confirmed by a run on a stand (section 11). The other jobs already use the `ubuntu-24.04` runner image, so after this every job of the CI runs on one image |

Tests: `tests/settings_v2.bats` (14), `panel/internal/api/profiles_test.go` (6: the JSON passes through, the pairs go on stdin sorted with the user on `--by`, every bad name and body is refused before the verb, delete, the exit codes, the permissions against every role), the four routes in the permission table of `users_test.go`, `panel/web/test/settings2.test.mjs` (22). The full gate (shfmt, shellcheck, security, bundle, bats, gofmt, vet, go test, the panel scripts) was run on the final tree.

Open: The config reference generated from the schema (`docs`, EN and RU) does not yet list dependencies or what a key touches; they are in `settings list --json` and on the screen. The rules are the guided setup's, so a dependency that 4.3 states but the guided setup never had is not on the screen (`EVE_MAX_SIZE_MB` and `EVE_ROTATE`). "Save all values" stores machine specific keys such as `IFACES` and `HOME_NET`, and a profile is checked only against the config of the host that saves it. There is no way to rename a profile (save under the new name and delete the old) and no export or import of a profile between hosts. Search looks at names, descriptions and group titles, not at values.

### 18.45 Task 45: security of the panel (v0.46.0)

**Status:** done. The last of the tasks of 18.0.

**What it does:** the list of your own sessions with a button to end one; API tokens that are read only or hold a role; a way to make every session worthless at once (the owner asked for "rotation of the session secret", and there is none: see R231); the history of sign ins; and a security check of the access mode, TLS, default ports, accounts that do not sign in, and the permissions of the rule files, shown as a list with a hint for each fix.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R231 | medium | the spec asks for "rotation of the session secret", but **there is no session secret**: a session is a random 256 bit token that lives in the memory of the panel (a restart ends all of them), and a cookie is not signed, so there is nothing to rotate and a key would add a thing to lose | the same protection another way: an administrator can **sign everyone out**, which ends every session and so every cookie ever given out; the page says there is no key and why. Nothing was invented to match the word |
| R232 | medium | a person could not see or end their own sessions: a stolen cookie lives until it expires (12 hours) and was invisible | sessions keep where they were opened from (the address the panel saw and the client string, cut to 120 characters, control characters dropped); the page lists them, marks the current one, ends one or all the others; a session is named by a handle (a hash of its id), so the id never reaches the page |
| R233 | low | `tokens create --days 08` would have been an octal error in the bash arithmetic (shellcheck pointed at the condition, the cause was one line away) | the value is read with `10#`; a test makes a token for `08` days |
| R234 | low | after a refused token the screen read its lists again and that wiped the server's explanation, the same fault as R226 in the Alert Center; the node test found it | a refused request returns before it reads anything again |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D111 | **Sign everyone out takes the place of rotating a secret** (R231). `POST /api/security/sessions/revoke-all`, `users.manage`, a session only, asks for a confirmation on the page, clears the cookies of the browser that sent it, and is audited with the number of sessions ended. API tokens are not touched by it (they are revoked one by one), and the page says so |
| D112 | **A token is a secret that is shown once and kept as a hash.** `dpt_` and 43 characters of base64url from 32 random bytes; `api-tokens.json` holds its SHA-256, an id of 8 hex digits, a name, the owner, the scope, and the times of making and expiry. A plain SHA-256 is enough because there is nothing to guess; the panel compares every entry in constant time. The file is beside `users.json` (0640 root:dpistack), so the panel finds it without a new flag or a change to the unit (the path is the directory of `-users-file` and `api-tokens.json`); it is written only by `dpistack tokens`, under a lock, replaced atomically; a damaged file counts as no tokens and lets nobody in. The secret goes to the standard output of `tokens create` and nowhere else: a test searches the whole tree for it |
| D113 | **A scope is `read` or a role, and a token never holds more than its owner.** `read` keeps what the owner may read and the API refuses every method that is not GET, HEAD or OPTIONS; `viewer`, `analyst`, `operator`, `admin` hold that preset role's permissions, and only those the owner also holds **at the time of each request** (so a user who loses a permission takes it from the tokens at once, and a disabled account kills them). `tokens create` refuses a scope that holds more than the owner may do. Every token expires: 1 to 365 days, 90 by default, and there is no "never". Any signed in user may make tokens for themselves (least privilege is in the cap, not in a new permission); at most 10 an account and 100 in all |
| D114 | **Tokens do not manage tokens or sessions.** The routes `/api/security/sessions*` and `/api/security/tokens*` refuse a request that came with a token (403), so a leaked token cannot make another one that outlives its own revoking, and cannot end the sessions of its owner |
| D115 | **Only wrong tokens are counted.** An address that sends 30 wrong tokens in the 5 minutes of the sign in window gets 429 for every token, a right one included, until the window passes; a right token is not counted, so a busy script is never locked out by its own traffic. The cap and the window are not config keys. A token also never falls back to a cookie: a request with an `Authorization` header is judged by it alone. The `Bearer` word is case-insensitive, as in the metrics export |
| D116 | **The sign in history is the audit log.** Every sign in, right or wrong, already has a line (`POST /api/login`, the name typed, the address, `ok`, `denied` or `error`); nothing new is stored. One's own history is for any user; another user's or everyone's needs `audit.view`; 1 to 200 entries. As before, the name typed for a failed sign in is recorded as typed |
| D117 | **The security check is six items with a level and a fix.** `access-mode` (a LAN or nginx exposure is named; localhost is fine), `tls` (plain HTTP over a network is a warning), `default-ports` (the `*_PORT` keys of components that are on, at their defaults, **only when the network can reach them**; it uses the same rules as the Settings screen to know that a component is on), `stale-users` (accounts, not disabled, with no right sign in in the audit log and its rotated files for 90 days, an account newer than that is not stale; with no audit log the item is `na`, not ok), `rules-files` (the rule set, `local.rules` and its directory: writable by everyone is critical, owned by someone other than root is a warning), `secret-files` (`secrets.conf`, `users.json`, `api-tokens.json` open to everyone is critical). 90 days is a constant. It runs as root, changes nothing, and is shown to users with `audit.view` |
| D118 | **The screen.** A Security entry in the Admin group; the lists refresh every 30 seconds and the check only when asked, because it runs a command on the machine; the controls that need a permission are hidden without it and their requests are not made; the form offers all five scopes and shows the server's words when one is refused; the secret box is cleared by its button and when the screen is left; the confirmations are plain `confirm` questions as elsewhere |

Tests: `tests/panel_security.bats` (20), `panel/internal/auth/security_test.go` (9), `panel/internal/api/security_test.go` (24), the nine routes in the permission table of `users_test.go` (against every role), `panel/web/test/security.test.mjs` (16). The full gate (shfmt, shellcheck, security, bundle, bats, gofmt, vet, go test, the panel scripts) was run on the final tree.

Open: `last_used` of a token is only since the panel started, because the panel writes no file; a restart forgets it. A session is in memory, so the list is what this process knows, and a restart ends them all (as before). The "client" of a session is the string the browser sent, shown as it is. Access to the API is by address: behind nginx the address is the one that `X-Forwarded-For` gives, as in 18.16, so the 30 wrong tokens are counted for that address. The security check does not look at the strength of passwords, at the TLS certificate (its age or issuer), at sudoers, or at who can read the audit log; the spec named five things and a few more were added (secret files), nothing else. A token stops working at once when its owner is disabled, but is not deleted from the file until someone revokes it. `tokens` and `security` have no sudo rule of their own: the panel runs them as every other verb (`sudoers` names `dpistack`, which checks its own arguments).

### 18.46 Field report of 2026-11-05: EveBox "code 14" and a panel that stayed on v0.32.1 (v0.37.3)

**Status:** closed by 18.47 (the cause was an AppArmor profile). This entry records what was known, what was ruled out and what was added so the next run finds it. Source: `dpistack_log.txt` and two screenshots from a Debian 13 host (`debian-home`).

| No | Severity | Finding | Fix |
|---|---|---|---|
| R190 | high | After an update at about 17:00 EveBox exits at every start with `ExecuteMigration(... code 14 "unable to open database file", 3)` (`src/sqlite/connection.rs:212`, the events database) and keeps failing after a reboot. Before that it ran for days (last good start 12:48, bookmark found). The unit runs as `User=evebox` (the package unit). Ruled out in the lab: a fresh database does go through migrations 1 to 3 as an unprivileged user, also with an unusable temp directory; the installer never runs `evebox` itself as root; there is no hardening drop-in for EveBox; the data directory fix of v0.29.1 (`evebox_prepare_data_dir`) is in the code. Code 14 is the answer to any failed `open()` (owner, a directory the user cannot write, a full file system or no inodes, a file system without the locking SQLite's WAL needs), and the journal does not say which | `diagnose evebox` prints the environment after the journal: unit user and group, owner and mode of the directory and of every file in it, whether the service user can create a file there (the probe is made with `runuser`), file system type, free space and inodes, whether the user can write to `/tmp`, and ends with `found:` lines for each cause it can name, or says that the environment looks fine. Six bats cases. **Still open:** the output of that command on the host |
| R191 | high | Any failed step stops the installer (`step <id> failed`), and `panel`, `watch` and `verify` come after `evebox` in `STEPS_ORDER`. If the EveBox step fails during an update, the panel is neither rebuilt nor given its new `-version`, which is one way to see "v0.32.1, latest v0.37.0". It does not explain why the screenshot of the Overview shows the new design while Build info says v0.32.1 | not changed: the owner asked for the cause to be fixed, not hidden by letting later steps run past a failure. To decide once the cause of R190 is known |
| R192 | low | the panel takes its version from the installer that wrote its unit (`-version`), so a stale value means the unit was not re-rendered by a newer installer | none; noted for the next report |
| R193 | low | the setup prompts show nine optional settings as `<empty>` (`BPF_FILTER`, `NTOPNG_IFACES`, `SURICATA_VERSION`, `NDPI_VERSION`, `NTOPNG_VERSION`, `EVEBOX_VERSION`, `EVE_REDIS`, `EVE_MAX_SIZE_MB`, `RULES_URLS`); it means "not set" and the prompt does not say what that does | closed in 18.48: `schema_empty_meaning`, shown under the prompt as `empty means: ...` |
| R194 | medium | the write probe of `diagnose evebox` used a file named with `$$`; the shell security check of the push (`scripts/security.sh`, no `$$`-named temp files) failed on it. Found by the CI, not by the gate that was run before the push, because that run was cut short | the probe is made with `mktemp` run as the service user (`runuser -u <user> -- mktemp`), so the name is not predictable and the file belongs to the user it tests; `scripts/security.sh` is clean and the six bats cases pass |

Open: ask the owner for `sudo dpistack diagnose evebox` (or, with the old version, the commands in the answer of 2026-11-05) and for the text of the update error; the slow disk is a second suspect (EveBox needed 25 s to open its databases at the boot of 07:26, a commit took 6 s at 16:07, and the first start after the boot of 10:14 ended with `pool timed out`).

### 18.47 Field report of 2026-11-06 and 07: the cause of EveBox "code 14", the empty `tls` event, a log review (v0.37.5)

**Status:** done (R202 closed in 18.48). Source: `dpistack_log.txt` of a Debian 13 host (`debian-home`, btrfs on `md0`) and the output of the commands run on it one by one. Every cause below was proven on the host, not guessed.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R195 | high | EveBox exits at start with `ExecuteMigration(... code 14, 3)`. `strace` showed `open("/var/tmp/etilqs_...", O_CREAT\|O_EXCL) = -1 EACCES` and the kernel log `apparmor="DENIED" operation="mknod" profile="evebox" name="/var/tmp/etilqs_..."`. SQLite writes a temp file there when a transaction is big (the migration of a fresh events database is). A shell probe as the same user succeeded because it ran under another profile. After a reboot with AppArmor off EveBox started | the profile on that host did not come from this installer (no file in `/etc/apparmor.d`), so the installer is not changed for it. A host that keeps the profile can set `SQLITE_TMPDIR=/var/lib/evebox` in a drop-in of `evebox.service` (not tested on the host). `diagnose` should show the denial: R202 |
| R196 | medium | `diagnose evebox` said "almost no free inodes" on btrfs. btrfs has no fixed inode table; `df -i` shows 0 | the inode count is judged only where the file system reports a total; otherwise the line says `no fixed number of inodes` |
| R197 | medium | the temp directory check tested `/tmp` only, while SQLite tries `$TMPDIR`, `/var/tmp`, `/usr/tmp`, `/tmp` in this order | the first directory the service user can use is shown with its file system and free space; none usable, or less than 50 MiB free, is a finding |
| R198 | high | the HTTPS self-test failed on a host where Suricata saw the traffic (319370 packets, no drops, no checksum errors, offloading off). The `tls` events had `"tls":{}` or only the certificate: no `sni`, no version. Replaying one capture: without the nDPI plugin the same; with `extended: yes` under `- tls:` the event has `sni`, `version`, `ja3` | `suricata_render_eve_types_block` renders `tls` as `- tls:` with `extended: yes` (bats cases added) |
| R199 | medium | every `suricata-update` call warned `Source index does not exist`, and three times `does not exist` for `disable.conf`, `modify.conf`, `drop.conf`, which the update command names. D28 of 18.32 had left these as they are | `update-sources` runs before the sources are enabled (a failed download is a warning, the bundled index is used); the three list files are created empty with one comment line when missing and never touched when they exist; `rules check` is not up to date while one is missing |
| R200 | low | the lock message said "wait for it to finish" for a holder suspended with Ctrl+Z (a build stopped at 242 of 243), which never ends | a holder in state `T` is named as suspended, with `fg` and `kill` |
| R201 | low | the HTTPS failure said only "check that Suricata sees the interface" | it counts the other events that appeared in `eve.json` meanwhile: none points to the capture, some point to the parsing and the offloading |
| R202 | low | `diagnose evebox` does not read the kernel log for AppArmor denials | closed in 18.48 |

Messages left as they are, with the reason: `ERROR: Bindings changed` (cbindgen `--verify` in the Suricata Makefile ends in `|| true`), the JSON-C note of the nDPI configure (unit tests only), the libtool note on a static library, `libunwind not found` (stack traces on a crash only).

### 18.48 R202, R193 and two keys that were never read (v0.37.6)

**Status:** done. The first items of the open list of 18.46 and 18.47, taken before the remaining parts of tasks 37 and 38. Decisions on the two unread keys were left to the assistant ("choose yourself") and are recorded here.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R202 | low | `diagnose evebox` did not read the kernel log, so an AppArmor denial like R195 stayed invisible | `evebox_kernel_denials` takes the last five lines of `journalctl -k` (or `dmesg`) that hold `apparmor="DENIED"` or `avc: denied` and name evebox; they are printed and a `found:` line names the cause, with the `SQLITE_TMPDIR` drop-in as the way out for a SQLite temp file. The `SQLITE_TMPDIR` advice is still not tested on a host. Two bats cases (a denial of evebox is shown, a denial of another program is not blamed on it) |
| R193 | low | the prompts showed `<empty>` for nine optional keys and not what it means | `schema_empty_meaning` (lib/schema.sh) gives one line per key, shown by both prompts as `empty means: ...`. Two bats cases (the text, and that every one of the nine has it) |
| R203 | medium | `EVE_SYSLOG` was offered in the menu, the panel and the docs and nothing read it (known since 18.1, left open); checking R193 showed `EVE_REDIS` was the same. A setting that does nothing breaks the rule of 18.0 that nothing is shown that the program cannot do | `EVE_SYSLOG=yes` renders a second `eve-log` output (`filetype: syslog`, facility `local5`, level `Info`, identity `suricata`) with the same `EVE_TYPES`; the file output stays, EveBox and the panel read it. Two bats cases. Decision for `EVE_REDIS`: the Redis output needs a Suricata built with hiredis, which neither the build step (`libhiredis` is not among the build dependencies) nor the packages of every platform are known to have, and no host was available to check it, so a value was refused with exit code 2 (superseded in 18.51: a value is now ignored with a warning, because the refusal stopped an update) |
| R204 | low | in `step_suricata.sh` the size rotation had a fallback of 100 MB that could never run, because the config check already refuses `EVE_ROTATE=size` without `EVE_MAX_SIZE_MB` | not changed (surgical edit); the prompt hint says what really happens |

Open: the facility is not configurable; the Redis output (needs hiredis in the build and in the package check).

### 18.49 Task 37 (third part): the top bar (v0.38.0)

**Status:** task 37 is done except the alert bell, which waits for task 43 (rule 1: nothing is shown that the program cannot do, D52). *Revised in task 89 (18.105): the host, state, mode and bell chips were removed; the corner holds five controls.*

What is in the corner of every screen, left to right: the host name, the overall state of the watchdog, the mode (IDS or IPS), the translation note, the version pill, the GitHub link and the user menu. The three chips only show what the server says and have no controls (the switches stay on their screens). The user menu holds Account (hidden for a user without permission, the same rule as the menu), Theme (only where the page has both palettes) and Sign out; the `logout` element kept its id.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R205 | medium | `GET /api/system` had no host name, so a top bar could not name the host | `Info.Hostname`, read from `proc/sys/kernel/hostname` under the configurable proc root like every other field, empty when unreadable; Go tests for the name and for a missing file (run in a throwaway module here, the CI runs them in the real one) |
| R206 | medium | the theme override would have hidden the switch by itself: a chosen theme changes the `color-scheme` the page reports, and the check "does the page have both palettes" reads it | the check runs once, before any theme is applied |
| R207 | low | a failing source (404 of `/api/system`, 503 of the mode) must not sign the user out or blank the other chips | each chip is painted from its own answer; only a 401 is passed on; tests for a failing source and for a 401 |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D65 | **The theme switch exists only in the lite edition.** The full edition is dark by design (a short list of flat dark backgrounds, 9.1), so offering "light" there would need a second palette outside the design rules; the item stays hidden (`color-scheme` of the page is `dark` only). In lite the choice is system, light or dark, kept in `localStorage` (`dpistack.theme`, read and written inside `try`), applied as `data-theme` on the root; two rules in `lite.css`, placed after the media block, win over the system colours |
| D66 | **No bell yet.** It waits for the alert store of task 43 (done there, D101) |
| D67 | **The chips poll on their own every 15 s** (`/api/status`, `/api/system`, `/api/mode`), independent of the screen shown, and stop when the user signs out |

Tests: `panel/web/test/topbar.test.mjs` (13), `TestReadHostState` and `TestMissingHostnameIsEmptyNotFailure` in `panel/internal/system`.

Open: the first request of the chips duplicates the Overview's own polls while the Overview is open.

### 18.50 Task 38 (last part): the Network screen (v0.39.0)

**Status:** task 38 is done. What was left was the interfaces page and the topology; the docker and systemd state is decided in D70 and needs no new code.

What the screen shows (menu group Monitoring, next to Overview, the permission `view`): the capture chain as boxes in order (host, capture interfaces, Suricata with the mode, eve.json with the freshness the watchdog already measures, EveBox), then the other installed parts with their own state and no arrow, then the table of the interfaces (the same rows as the Overview: state, speed, received, sent, dropped, errors, capturing). It reads only; adding or removing a capture interface stays on Components, where it is confirmed and applied. The Overview keeps its own interfaces table.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R208 | medium | a topology can lie by drawing a line that does not exist: ntopng captures on its own and the panel does not know on which interfaces, so a line from the interfaces to ntopng would be a guess | the chain holds only what the stack guarantees (capture feeds Suricata, Suricata writes `eve.json`, EveBox reads it); every other installed part is listed with its state and no arrow (D68) |
| R209 | low | a stage built from a source that failed would look healthy if drawn with defaults | `topology` leaves a stage out when its source did not answer (no host name, no capture flag, no Suricata, no freshness check); with nothing left the screen says so; tests for each omission |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D68 | **The chain is the guaranteed path only** (R208). The stages come from `/api/status` (components, the check `suricata.eve_fresh`), `/api/system` (host name, interfaces with `capture`) and `/api/mode`; no new endpoint, in the pattern of D58. A component that is not installed is not drawn; a stopped one that starts on boot is a warning, one that does not is shown without a level |
| D69 | **The screen is read only and polls on its own** every 10 s while it is open; a failing source is left out and only a 401 signs the user out; when both `/api/status` and `/api/system` fail the screen says that the host state could not be read |
| D70 | **No new docker or systemd probe.** `systemd_present` and `docker_socket` stay what D56 says they are (a directory and a file). Whether a part is healthy is the state of the part in `/api/status`, which the chain and the Overview already show, so a second, weaker probe would only add a way to disagree with it. The panel never runs `docker` or `systemctl` itself |

Tests: `panel/web/test/network.test.mjs` (14): the order of the chain, the capture stage, no capture interface, an unknown capture flag, IDS and IPS wording, the freshness check, a part that is not installed, a missing source, the levels, the other parts, a failing source, a 401, both sources failing, the page and the route. The menu test "every screen is in exactly one group" covers the new entry.

Open: the interface counters are totals since boot, no rate; the Overview and this screen both read `/api/system` while each is open; ntopng's own interfaces (`NTOPNG_IFACES`) are not shown on the screen.


### 18.51 R210: the update stopped by `EVE_REDIS` (v0.39.1)

**Status:** done. A field report of 2026-11-07: the Update button of the panel failed, the audit said `self-update apply error (exit 2)`, and `sudo dpistack self-update apply` printed `The config failed validation: EVE_REDIS is not supported yet`.

| No | Severity | Finding | Fix |
|---|---|---|---|
| R210 | **high** | v0.37.6 (18.48, R203) made a non-empty `EVE_REDIS` a validation error. The key had been in the menu, the panel and the docs since task 1 and did nothing, so a saved config could hold a value; the update runs the new installer with `-y` on that saved config, so every such stand was stopped at validation (exit 2) and could not take any later release, the update button included. My test only checked that a fresh `--set EVE_REDIS=...` was refused and never asked what an old config would do | the refusal is removed from `config_validate`. `suricata_warn_redis_unused` (step_suricata.sh) logs `EVE_REDIS=<value> is ignored: ...` as a warning when the value is not empty, `no`, `off`, `none` or `false`, and the value changes nothing in `suricata.yaml`. Hints (panel and Russian), the prompt text and the generated docs say "ignored with a warning". Bats cases: a value does not fail validation (`install --dry-run -y --set EVE_REDIS=...`), the warning and the silent off values, and the rendered `eve-log` is the same with and without a value |

Decision (D71): **a setting that does nothing is a warning, never a validation error, when it can already be in a saved config.** A new refusal is allowed only for a key that is new or for a value the program could not have accepted before; anything else must not be able to stop an update or a reconfigure. This applies to the next time a dead key is retired.

Until the fix is installed, a stand in this state can empty the key by hand (`EVE_REDIS=` in `/etc/dpistack/dpistack.conf`) and run `sudo dpistack self-update apply` again.

Open: no other validation added in 18.46 to 18.50 was re-checked against the configs of older releases; a test that feeds the validation a config written by an old release (the example file of an earlier tag) is not there yet. The panel's update dialog and the audit line still show only the exit code, not the refusal line.

### 18.52 The live BitTorrent check and a drop-in on the panel unit (v0.39.2)

**Status:** done. From a field report of 2026-11-07 (Debian 13, clean reinstall of v0.39.1). Two findings; the stand itself was healthy (13 of 13 health checks ok, the HTTPS test passed).

| No | Severity | Finding | Fix |
|---|---|---|---|
| R211 | **high** (a test that fails on a healthy stand) | `dpistack test bittorrent` with `TEST_BT_LIVE=yes` failed: "the offline check passed, but the live eve.json has no event after tcpreplay". Measured on the stand: the replay sent 53 of 53 packets, the capture counter of `enp2s0` rose by 523 packets with no drops, 15 BitTorrent rules were loaded, and the same pcap run through the live config and live rules gave 0 alerts. The offline check passes only because, with the nDPI plugin, the test adds a rule of its own (`any any`, sid 9000001) to a temporary config; the live Suricata never had it, and the Emerging Threats rules do not match a pcap whose two hosts are both private (`10.10.10.22` and `.23`, both inside `HOME_NET`). The live part had been written as "the same test, live" and was never able to pass without luck | the live Suricata gets its own rule: `dpistack-test.rules` (one rule, sid 9000100, `any any -> any any`, on `|13|BitTorrent protocol`), written by the Suricata step before `suricata -T` and listed in `suricata.yaml` (`@@RULE_FILES_EXTRA@@`) only while `TEST_BT_LIVE=yes` and Suricata is native; the check on the step also compares the file. The key's step in the schema is now `suricata` (it was `verify`), so changing it re-renders the yaml and restarts Suricata, which a rule file needs. The failure text names the interface, the file and `dpistack reconfigure`. Bats cases: the yaml lists the file for `yes` and not for `no` or for a container, the rule text matches the handshake that is in the pcap (read from the file), the file is written only for `yes` |
| R212 | medium | a hand-written drop-in `dpistack-panel.service.d/10-bind-lan.conf` replaced the `ExecStart` of the unit with an old command line (`-version 0.32.1`, no `-backups-dir`). After a clean reinstall of 0.39.1 the corner and the update notice said 0.32.1, the Update button said "no newer release than 0.39.1", and the Backups download was off; the installer never said that its unit was not the one that ran | `panel_warn_unit_overrides` (step_panel.sh) logs a warning that names the file when a drop-in sets a non-empty `ExecStart=`; the file is never touched; a drop-in that only resets `ExecStart=` or sets other things says nothing. Two bats cases |

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D72 | **The live check proves capture, rules and `eve.json`, not nDPI.** It uses a content rule, so a stand where the nDPI plugin is broken still passes the live part; the plugin is covered by the offline check (the plugin rule) and by `ndpi_plugin: loaded`. A live check that relied on `ndpi-protocol` would need the plugin on every stand, and one that relied on Emerging Threats would depend on addresses |
| D73 | **A foreign drop-in is warned about, not removed or merged.** The file belongs to the owner. The warning says what to use instead (`BIND_ADDR`, `LAN_CIDR`); `LAN_CIDR` takes a comma list, so the extra Docker network of the report fits |

Open: the warning for a foreign `ExecStart` is only for the panel unit; `diagnose` does not report it, only the installer run does; with Suricata in a container the live check is still skipped; the rule also alerts on a real BitTorrent client, which is stated in section 10.

### 18.53 The complete redesign of the panel and the end of the lite edition (v0.47.0)

**Status:** the look, the chart kit, the Overview and the shell are done and checked in a headless browser against a mock of the API. The other screens take the new look through the shared stylesheet and the classes they already used; they were not each redrawn.

**What it does:** the owner asked for a complete redesign and gave three reference dashboards; everything else was left to the author. The old stylesheet was not used as a source of the look (the markup contract, that is the element ids and class names the scripts rely on, was kept so the screens keep working). New: `app.css` (the design system, 9.1), `modules/charts.js` (the chart kit), the Overview of 9 (banner, state cards, gauges, interface cards, traffic charts, alerts radar, components donut, checks), a new shell (a grouped sidebar that collapses, a top bar with a Live chip). The Metrics charts use the kit and show the time on hover. The owner also asked to remove the lite edition completely: `PANEL_EDITION`, the panel flag `-lite`, `lite.css`, `nofx.js`, `edition()` and its test, the theme switch, the question in the quick install, the lines of the docs.

**Compatibility:** an old `dpistack.conf` with `PANEL_EDITION` loads (the key is dropped, as `PANEL_MODE` was). The installer renders the unit again on every run, so a unit with `-lite` is replaced; a unit that still has `-lite` and is started with the new binary would fail on an unknown flag, which is why the installer, not a hand edit, must install a new panel.

**Checks:** `design.test.mjs` was rewritten for the new rules (tokens, fonts, type scale, spacing and radius, motion, states, no network, every class in the page is styled); `charts.test.mjs` covers the pure geometry; `topbar.test.mjs` says the panel is dark only; a bats test checks that an old file with `PANEL_EDITION=lite` loads and passes no `-lite`.

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D119 | **One panel, no editions.** The owner asked for it. The option, the flag, the files and the theme switch are removed; the retired key is dropped on load instead of rejected |
| D120 | **Dark only.** All three references are dark; a light palette would be a second design to keep. The theme switch existed only for lite (D65) and is gone with it |
| D121 | **Fonts stay Geist and Geist Mono.** They are already bundled and licensed, work offline under `default-src 'self'`, and fit the references; no new binary file was added |
| D122 | **No chart library.** The kit is about 300 lines of SVG with the geometry tested in node; a library would be a runtime dependency and would need to pass the CSP. Colours come from classes because the CSP forbids inline styles |
| D123 | **`full.css` became `app.css`.** With one look the name of the edition is wrong, and the page already asked for `app.css`, so the server no longer rewrites the path |
| D124 | **The markup contract was kept.** Element ids and class names that the scripts and tests use stay; the redesign is the stylesheet, the shell, the Overview and the chart kit, not a rewrite of every screen |

**v0.47.1:** every screen was then captured in a headless browser against a mock of the API; that found a blank band above each screen (the grid row of the top bar stretched to the height of the sidebar; now `grid-template-rows: auto 1fr`), which is fixed. Open: the Network screen could use the radar or ring components.

### 18.54 The review of the menus and the help (v0.48.0)

**Status:** done. The owner asked for a review of the install menu and the whole command line menu, with ideas to make them clearer and easier to use without cutting any function, and then said to go ahead. Four steps, each with tests; the numbers and letters of the existing menu items did not change.

1. **The install screen.** The missing panel password is a counted problem with the next step named; `e` lists all problems; `?` has a help; the note "under development" is printed once; item 1 is aligned; the markers are explained; a wrong answer says what to type.
2. **The sections.** One hint line under every key, a count of the advanced keys, "not used with the current settings" for a key that another setting switches off. The hints are not a second text: `scripts/gen-key-hints.sh` copies them from `panel/web/modules/settings-model.js` into `lib/key_hints.sh` (the installed `dpistack` has no `panel/`), and `--check` is a gate stage that also fails when a key has no hint.
3. **The command line.** `help`, `help --all`, `help settings`, `help ids`, `<command> --help`, the two-word spelling, "did you mean", `info`, the right command name in `--help`, and bash completion (`templates/dpistack.completion.bash`, placed in `/etc/bash_completion.d/dpistack` by the `selfinstall` step and removed by uninstall).
4. **The control menu.** The submenus of 5.2 and the mode in the header.

Decisions ("choose yourself"):

| id | decision |
| --- | --- |
| D125 | **Old strings stay as prefixes.** `Quick install`, `Guided setup`, `unclear choice: X` and the numbering are matched by tests and by habit; new words are added after them, not instead of them |
| D126 | **The hints are generated, not copied by hand.** One source (the Settings screen) feeds the panel, the reference and the menu; a hand copy would drift |
| D127 | **Keys that do not apply are marked, not hidden.** Hiding them would shift the numbers that a person types and that the tests send, and would make a key hard to find; the marker says why it is idle |
| D128 | **The "Components and sources" section keeps its keys.** `m` is the shortcut for the same switches; the section says so in a tip instead of dropping keys, because the guided setup and the tests reach every key through it |
| D129 | **Letters for the new control menu entries.** The numbers 1 to 7 are used by tests and by people; letters keep both, and `q` stays the way out |
| D130 | **No pause after status, tests and logs.** A "press Enter" after items 2 to 4 would take the next line of a scripted session; the new submenus redraw only their own short list, so the output stays on screen |
| D131 | **Hyphenated commands stay, two words are added.** The panel, the sudoers file, the audit log and the scripts of users use the hyphenated names; a rewrite of the verbs would break them, so the new spelling is normalised to the old one before the audit and the dispatch |
| D132 | **`help` is grouped, `help --all` stays flat.** The flat text is what tests and people grep; the grouped text is what a person reads first |
| D133 | **Completion is a static file.** Tab never runs `dpistack`, so it is instant and works for a user who may not run it; a test keeps its word list equal to the verbs of `ctl.sh` plus the installer commands |
| D134 | **`mode ips` from the menu asks for `yes` in the same session.** The rollback timer is the safety net; asking in the terminal that the switch may have cut is the check the timer exists for |

**Not done, on purpose:** a table with colours for `status` and the tests, a state next to each component in the logs list, and the list of packages before an upgrade. They change output that scripts read, or need a new verb, and are left for a later task.

Tests: `tests/menu.bats` (14 new), `tests/cli_help.bats` (15), `tests/menu_manage.bats` (13). The gate has the new stage `key hints`.

### 18.55 Input checks, early ports and early tools (v0.49.0)

**Status:** done. A real install on Debian 13 (the owner pasted the log) showed three things: a busy port (3000, held by docker-proxy) was found only when Install was pressed; `jq` was used by the panel password step before anything had installed it, so the install died with `jq: command not found`; and free-text fields took any text (a number into a Redis field, an address with octets above 255, a made-up eve type).

1. **Ports.** `menu_ports_check [KEY]` runs the existing conflict search and its question (the next free port is the default, `q` keeps the port) before the first screen and right after a port key or `ACCESS_MODE` is typed, in the guided setup and in a section. Nothing is asked when nothing is busy.
2. **Tools.** `ensure_preflight_tools` now also needs `jq` and runs before the menu, so `ss`, `curl` and `jq` are there for the first question; on the other families it calls `pkg_install_base`. `panel_password_apply` installs `jq` and then `argon2`, and stops with a message that names the one that failed.
3. **Values.** `schema_validate_entry` adds the meaning to `schema_validate_one`: addresses and networks (octets 0..255, prefix up to 32, IPv6 up to 128, `BIND_ADDR` an IPv4 address), `EVE_TYPES` from the Suricata outputs, `ALERT_CHANNELS` from `panel log tg mail`, `RULES_UPDATE_CALENDAR` by `systemd-analyze calendar` when it exists, and `EVE_REDIS` refused. The menu also refuses an interface that is not on the machine and lists the ones that are.

| id | decision |
| --- | --- |
| D135 | **Two levels of checking.** A saved file is held to the shape and to the addresses only; a typed value (menu, `settings check`, `settings set`) is held to its meaning. `--set` stays lenient: it replays saved values, and a refusal there stopped an update before (R210) |
| D136 | **The lists are in `schema.sh`.** The eve outputs and the alert channels are the names the code understands; a saved file with another name still loads, a typed one is refused |
| D137 | **The interface check is in the menu only.** A configuration may be prepared for another machine; the preflight stops on a missing interface at install time as before |
| D138 | ~~`EVE_REDIS` is not asked and a typed value is refused.~~ **Superseded by D143**: the output exists since v0.50.0 |
| D139 | **`EVE_MAX_SIZE_MB` depends on `EVE_ROTATE=size`.** The dependency table that the panel reads and `menu_key_skipped` agree, and a test compares them over many configurations |
| D140 | **The early port search is a question, not a silent change.** The same prompt as at Install, so nothing is changed without an answer; the preflight is still the last check |
| D141 | **Tools come before questions.** The menu asks for ports and interfaces, so `ss` must be there; installing `jq` and `iproute2` first costs a few seconds on a minimal image |
| D142 | **The calendar is checked by systemd, not by a pattern.** A ready tool that knows every form the timer accepts; skipped when the host has no `systemd-analyze` |

Tests: `tests/input_checks.bats` (14), changes in `tests/menu.bats` (the busy-port test has one more answer for the early question) and `tests/settings_v2.bats` (the dependency comparison also walks `EVE_ROTATE`).

### 18.56 The panel pass of 2026-11-15 (v0.50.0)

**Status:** done. The owner asked for eight changes after looking at the panel: the Redis output that said "not yet supported", a period choice in Metrics, a Rules screen with the search and the rule sets at the bottom, templates for custom rules, a Components layout, the "Under development" note at the very top, a pass over the design with two skills (`ui-ux-pro-max`, `unslop`), and colour in the menu and the reports. The wording `<empty>` in the setup prompts is replaced by `not set` and `none`.

1. **Redis.** `EVE_REDIS` is a real output: a second `eve-log` with `filetype: redis`, the same event types, `mode: lpush`, `async: no`. The file output stays, EveBox and the panel read it. The installer's own Redis (installed in every case) is the default target.
2. **Metrics.** The period buttons are 1, 6, 12 and 24 hours, and a field takes any whole number of hours from 1 to 24. The API accepts `range=Nh` for the same numbers.
3. **Rules.** Four tabs: Rule sets (with the update history and the disabled rules), Search (both searches), Sources and groups, Custom rules. The element ids did not change, so the existing handlers work in a hidden tab.
4. **Custom rules.** A template list (`modules/rule-templates.js`) with seven rules, each with a description of what it matches, what to change and what to expect. A template is added at the end of the file with the next free sid.
5. **Components.** A card for each component (state, what it is for, version, actions); Suricata mode and Capture interfaces are in a column beside them.
6. **The note.** "Under development" is the first element of the signed-in page, above the top bar, and no longer in the menu.
7. **Design.** From `unslop`: no gradient text, no glow, no colour washes behind content, no tracked capitals, the stars dimmed. From `ui-ux-pro-max`: status is never colour alone (every dot has a word), keyboard arrows in the tabs, visible selected state, labelled fields, a hint with the allowed values.
8. **Colour.** Each menu group has a hue (Monitoring cyan, Protection violet, System blue, Admin grey); test status words and the rule check report have the status colours (green, amber, red) with a badge.

| id | decision |
| --- | --- |
| D143 | **`EVE_REDIS` is `no`, `yes` or `host[:port][/key]`.** A single key keeps old saved files valid; `yes` means the Redis of this host with key `suricata`. A value that an older version ignored is now active |
| D144 | **No hiredis, no block.** If `suricata --build-info` says `hiredis support: no`, the block is left out with a warning, because Suricata would stop at `filetype: redis`. With no binary yet the block is written and `suricata -T` checks the file |
| D145 | **The source build always asks for hiredis.** `--enable-hiredis` and `libhiredis-dev` (`hiredis-devel`) cost almost nothing and make a later switch of `EVE_REDIS` work without a rebuild |
| D146 | **The own period is whole hours, 1 to 24.** The ring holds one day. Other periods get about 180 points, the step rounded up to 30 seconds (12 hours: 4 minutes); the three old periods keep their grids |
| D147 | **Tabs, not a longer page.** The Rules screen groups its tasks; a small `tabs.js` (roles, arrow keys) is used, no library |
| D148 | **Templates start at sid 9001000.** Clear of the installer's own test rule (9000100); the next sid is the highest local one plus one, and the panel check still looks at the whole file |
| D149 | **The note is in the page grid, not in the menu.** It is above the top bar so that it is the first thing on every screen and does not disappear when the menu is collapsed |
| D150 | **Colour keeps its meaning.** Green, amber and red are only status. The menu groups use the non-status hues (cyan, violet, blue) and grey |

Verified: the panel was built and run with a stub `dpistack`, and every changed screen was opened in headless Chromium (login, Components, the four Rules tabs with a template added, Metrics with 12 hours and with 3 hours served by the Go code). Tests: `panel/web/test/rule-templates.test.mjs`, `tabs.test.mjs`, `metrics-range.test.mjs`, the changed `devnote.test.mjs`; Go tests for the new periods in `internal/metrics` and `internal/api`; bats tests for the Redis block in `tests/suricata_step.bats` and `tests/input_checks.bats`.

### 18.57 Migrations, build recipes, `dpistack update` and the empty settings (v0.50.0)

**Status:** done. The owner asked for three things after 18.56: a real implementation wherever a setting is shown as `<empty>`; a migration process so that an upgrade rebuilds the parts that need it, resolves the saved configs and applies what is new; and an update from the command line. `dev` is not merged into `main` yet.

1. **Empty settings.** Nine optional keys showed `<empty>` in the setup prompts and `(empty)` in the panel. `schema_effective` (lib/schema.sh) now gives the value in effect, from the layered config of an install run or from the saved file in the verbs: `none: all the traffic is analysed`, `same as IFACES (enp2s0)`, `latest stable release (installed: 8.0.8)`, `off: the events go to eve.json only`, `none: only the rule sources et/open are used`. The menu prompts, `settings list --json` (field `effective`) and the Settings screen use it. `EVE_MAX_SIZE_MB` has the default 100, so `EVE_ROTATE=size` no longer needs a value (the refusal of 18.46 is gone). The hints of `BPF_FILTER` and `RULES_URLS` give examples and say what empty does.
2. **Build recipes.** `SURICATA_BUILD_RECIPE` and `NDPI_BUILD_RECIPE` (lib/state.sh) number the configure flags and build dependencies of a source build. A build writes `build.<part>.recipe` to the state; the step check refuses a build of another recipe, so the ordinary install builds the part again, after `git clean` so that old objects are not linked. A build with no recorded recipe is recipe 1. Suricata is recipe 2 (`--enable-hiredis`).
3. **Migrations.** lib/migrate.sh. `install.version` is the version that finished the last install; a finished install without it counts as `0.0.0`. `migrate_run` is called by `install` right after the config is layered and before it is validated and written: each migration of a version above the recorded one and not above the running one edits the config in memory (so the written file is the migrated one) and says what it did; then the builds that will be repeated are named. `migrate_record` writes the version after the install finished. A migration may run twice without harm. The list is `MIGRATION_VERSIONS`; a new release that changes a saved meaning adds `migrate_<x_y_z>` and a line of text.
4. **`dpistack update [--check|--dry-run|--yes]`.** Looks for a newer release, downloads it, prints the migration plan that the NEW code computes (`install.sh migrate --plan` from the unpacked tree), asks (`--yes`, or refuses without a terminal), then runs `self-update apply` as the transient unit `dpistack-selfupdate` with `systemd-run --wait --pipe`, so the output is shown and a lost ssh session does not stop the update. Without systemd, and in the test sandbox, it runs directly. `self-update check|run|job|apply` stay as they are: the panel uses them. The panel may not call `update`. The message of `self-update --check` said to run `sudo dpistack self-update`, which only checks again; it says `sudo dpistack update` now.
5. **Automatic first, a command as well.** The migrations run by themselves in `install`, in `dpistack update` and in the panel's Update button (both end in `install`). `dpistack update` on the latest version also does the work an earlier upgrade left. `dpistack status` (text, not JSON) prints one line on stderr when work is pending. `dpistack migrate` shows the plan; `dpistack migrate --yes` (or an answer at the question) does the work as the install on the saved config, for a host whose files were replaced by other means; `--plan` only shows. The panel may not run it.

| id | decision |
| --- | --- |
| D151 | **An empty setting shows the value in effect, not the word empty.** A value that depends on the host (the interfaces, the installed version) is read at the moment it is shown |
| D152 | **`EVE_MAX_SIZE_MB` has a default instead of a refusal.** The step already fell back to 100; the refusal made a saved empty value a blocked update |
| D153 | **A build recipe number, not a flag comparison.** One integer per part is compared by the step check and costs nothing; raising it is the whole change when the flags change |
| D154 | **Migrations run on the layered config, before validation.** A saved value that the new validation would refuse is resolved first; the written file is the migrated one. A value the person set on purpose (a live `EVE_REDIS`) is kept and named |
| D155 | **`update` is the whole path, `self-update` stays the parts.** The panel keeps its restricted verbs; the person at the command line gets one command with a plan and a question |
| D156 | **The plan comes from the new code.** The running version cannot know what the next one migrates; it unpacks the release and asks it |
| D157 | **Migration is automatic, the command is the way to do it alone.** The owner asked for it to happen by itself when needed; a person is told by `status` and `update`, and nothing heavy (a rebuild) starts from a verb that only looks at the host |

Verified: `tests/migrate.bats` (12 cases), the new `update` cases of `tests/self_update.bats` (a dry run, the refusal without a terminal, an update from a recorded 0.49.0 that runs the 0.50.0 migration), the value in effect in `tests/ctl_settings.bats` and `tests/menu.bats`.

### 18.58 The next tasks (50 to 56), proposed on 2026-11-15

**Status:** planned, in this order. They came from a review of v0.50.0 that the owner asked for ("what would you suggest changing or adding"), and the owner asked for them to be written here as tasks. Rules that hold for all of them: the version is raised by the PR that merges them (v0.51.0); nothing is shown that the program cannot do; every change has a test.

- **50, gate time.** Evidence: the gate ran 26 minutes on `009d461` and 39 on `fb997c6`, against a limit of 45; the release workflow repeats the gate. The bats files are spread over parallel jobs (a matrix of file groups), the jobs `gate (ubuntu-24.04)`, `lint workflows`, `gitleaks`, `shell security checks` and `trivy (config and secrets)` keep the names that the branch protection requires; one final job named `gate (ubuntu-24.04)` collects the matrix so that nothing changes on GitHub.
- **51, Redis bounds.** The events are pushed with LPUSH and nobody reads them, so the list grows in the Redis of ntopng. Decision to take: a stream with a `MAXLEN` (Suricata supports `mode: stream` and `stream-maxlen`) instead of a list, plus `EVE_REDIS_DB` and a health check on the length. The key, the mode and the length are settings.
- **52, upgrade test.** The upgrade from the previous release to the new one is a CI job (install the release `vN-1`, upgrade, read `migrate --plan`).
- **53, safer migration.** A backup (`dpistack backup`) before a migration that rebuilds a part, the build prints a line every minute, and the Update button of the panel shows the plan of the new version first.
- **54, pending work in the panel.** `migrate_needed` becomes a check of `health.json`; the panel shows a banner with the plan and the way to do it.
- **55, design, part two.** Overview, Alerts, Settings, Exceptions and IPS get the same pass (quiet chrome, status in words and colour); every screen is looked at at 390, 768 and 1440 px; reduced motion; the screenshots run in CI with a headless Chromium.
- **56, small things.** The selected Rules tab in `sessionStorage`; more templates (a file extension, a JA3 hash, a country, a rate limit); the versions of shfmt and shellcheck of the CI installed the same way locally (a script `scripts/dev-tools.sh`); Metrics keeps one day because the ring holds one day, longer periods would need a longer ring.

### 18.59 Task 51: the Redis output is bounded (v0.51.0)

**Status:** done. The output of v0.50.0 pushed every event to a list with LPUSH. With no reader the list grows until Redis runs out of memory, and it is the Redis that ntopng uses.

1. **A stream, trimmed by Redis.** The block now has `mode: stream`, `stream-maxlen: EVE_REDIS_MAXLEN`, `stream-trim-exact: no` (approximate trimming is cheap). `EVE_REDIS_MAXLEN` is a number from 1000 to 100000000, 100000 by default.
2. **Health.** `redis.eve_stream` (bin/dpistack-watch) reads `XLEN` of the key; `ok` up to twice the bound, `warn` above it or when the stream cannot be read, `na` when `EVE_REDIS` is off or `redis-cli` is missing. `suricata_redis_target` moved to lib/config.sh so that the watchdog can use it.
3. **Migration 0.51.0.** A stream cannot be added to a key that holds a list (`WRONGTYPE`), so the upgrade finds the old list (`redis-cli type`) and deletes it, saying so: it holds events nobody read. In a dry run it says what it would delete. Without `redis-cli` it prints the command.

| id | decision |
| --- | --- |
| D158 | **A stream, not a list.** Redis bounds a stream by itself; a list can only be bounded by a reader or a second command, and a reader is not part of this project. D143 (LPUSH) is superseded for the mode only |
| D159 | **The old list is deleted by the migration, not left to fail.** The data was never read; leaving it makes the output fail at the first event |
| D160 | **No database setting.** Suricata's `redis` output has no database option, so none is shown (rule 1 of 18.58: nothing is shown that the program cannot do) |

### 18.60 Tasks 50 and 54: what was measured and what changed (v0.51.0)

- **Task 50.** `.github/workflows/ci.yml` and `release.yml` have the jobs `bats` (matrix of four shards), `checks` (`gate.sh --no-bats`) and `gate`. `scripts/gate.sh` takes `--no-bats` and `--bats-shard I/N`; with no argument it runs everything, as before, for local work. The failing-check reports (commit statuses) stay, named `bats shard N #n` and `checks #n`. Measured: 9 minutes in all, the longest shard 9 minutes.
- **Task 54.** `migrate.pending` (bin/dpistack-watch) uses `migrate_from_version` and `migrate_needed`; for that the state keys of the source builds moved to lib/state.sh. The Overview adds `migrate.pending` and `redis.eve_stream` to the checks that it repeats as a sentence.
- **Left open.** Task 53 (a backup before a rebuild, build progress, the plan in the Update button) needs more work; 55 and 56 are the design pass and the small things.
- **Task 56.** `modules/tabs.js` keeps the selected tab in `sessionStorage` under a key given by the caller (`dpistack.rules.tab`), ignores a stored name that is not a tab and works with storage off. `modules/rule-templates.js` has ten templates. `scripts/dev-tools.sh` compares the shellcheck and shfmt on the PATH with the CI ones (Ubuntu 24.04 packages: 0.9.0 and 3.8.0) and installs them with apt on request.
- **Found by the first CI run of 0.51.0.** A key added to the `eve` section moved the numbers in two scripted menu tests (`4, a, 9` is now `4, a, 10`), and the dependency of `EVE_REDIS_MAXLEN` did not match the guided setup until it was written as `EVE_REDIS!=|no|No|NO|off|none|false` (an empty value is in the list). The test that compares the two found it.
- **Task 53.** (1) `migrate_backup` (lib/migrate.sh), called at the end of `migrate_run`: when a source build will be repeated and it is not a dry run, `backup_create` is called in a subshell; a failing backup is said and the upgrade goes on. (2) `heartbeat_start`/`heartbeat_stop` (lib/common.sh) around the `autogen`, `configure`, `make` of Suricata and nDPI print `suricata build: still running (N min)` every `DPISTACK_HEARTBEAT_SEC` (60) seconds; the ticker ends with the script and a dry run has none. (3) `dpistack self-update plan` downloads the newest release and prints its own `migrate --plan`; the panel's `GET /api/update/plan` (permission `update.manage`) returns it as `{"plan": text}` and the Update dialog shows it under "What this update does on this host" while the Update button stays usable. `migrate --plan` is allowed for the panel caller (it only reads), `migrate` is not.

| id | decision |
| --- | --- |
| D161 | **A failed backup does not stop an upgrade.** The archive holds config and state, not the binary, so it is not a way back for a rebuild; stopping an update on it would only keep a host on an old version. The failure is printed |
| D162 | **The plan comes from the release, also in the panel.** The same reason as D156: the running version cannot know what the next one will migrate. It is read in a separate call so that the dialog opens at once |
| D163 | **The heartbeat is a line, not a spinner.** The output goes to a log, to the panel's job window and to ssh; only plain lines survive all three |
- **Task 55, what was found and done.** The first look at the screens at 390 px found two faults of v0.50.0: Components scrolled sideways by 1480 px (a long error text in the side column, and grid children without `min-width: 0`) and the phone grid had no `note` area, so the top note was missing there. Both are fixed; on a phone the floating menu is moved below the note by `--note-h`, kept by `noteHeight` (modules/chrome.js) with a ResizeObserver. `scripts/ui-check/run.sh` builds the panel, starts it with a stub of the command (canned answers) and runs `check.mjs`: 15 screens at three widths, a screenshot of each, and a failure when a screen scrolls sideways, the note is not at the top, or a script throws. The CI job `ui (headless screenshots)` runs it and keeps the shots for 14 days; it is not part of `gate`, so a browser download that fails cannot block a merge. Chromium comes from the npm package `@sparticuz/chromium` (pinned), because the runner needs no browser installed.
- **Task 52, what was done.** `tests/upgrade_from_release.bats` takes the tag from `DPISTACK_UPGRADE_FROM` (skipped without it), downloads that release's archive through the GitHub API (with `GH_TOKEN` when the repository is private), installs it in the sandbox with the usual mocks, and then: (1) `migrate --plan` and `migrate --yes` of THIS tree end in a finished install of this version, the plan is then empty, the settings list is valid JSON and `status --json` answers; (2) the release's own `update --yes` installs this tree "published" through a fake release server. Run by hand against v0.50.0 it passed. The CI job `upgrade (from the last release)` picks the latest published release whose tag is not the current version and runs the file as root; it is not part of `gate`.
- **Task 55, later.** The last glows are gone: the `drop-shadow` filters of the line, ring, donut and radar charts and the shadow of the dialog banner (rule of 18.56: nothing glows). The stub of `scripts/ui-check/run.sh` serves a real `settings list --json` (`scripts/ui-check/settings.json`, generated by the installer in a sandbox), so the Settings screen is opened with data; opened by hand with the advanced list on, the details of `BPF_FILTER` show "none: all the traffic is analysed" and nowhere "(empty)".
- **Task 55, screens looked at.** With the stub and real settings data: Overview (phone), Alerts, IPS, Settings, Components, Rules, Metrics and the Update dialog were looked at; the Exceptions form was a loose row of inputs with a label beside some and above others and is now a card with a grid (`.form-grid`, a label above every field). Network, Traffic, Events, Logs, Tests, Backups and Configs were opened by `ui-check` (no sideways scroll, no script error) but not looked at one by one.
- **One meaning of "off" for EVE_REDIS.** `redis_output_off` (lib/schema.sh) says that empty, no, off, none and false in any case mean no Redis output; the menu and the migration use it, the renderer lowercases the same words, and the schema dependency of `EVE_REDIS_MAXLEN` lists the spellings No, NO, Off, OFF, None, NONE, False and FALSE. Before this, "Off" was off for the renderer but "on" for the menu and the schema. A mixed case such as `oFf` is still not in the schema list; the test compares the menu and the schema over the spellings above.

### 18.61 Task 55, the screens not yet looked at (v0.51.1)

**Status:** done for Network, Traffic, Events, Logs, Tests, Backups and Configs. They were opened with `scripts/ui-check` at 1440 and 390 px.

1. **Events.** The three loose rows of inputs are one card with a grid (`#ev-filters`, a label above each field, two columns on a phone) and a row of actions (`#ev-actions`). With the viewer off (`EVE_FILE=no`) both are hidden and the message is the usual empty box; with events they are shown again.
2. **Traffic.** The tabs and the search box (`#traffic-controls`) are hidden while there is no event view, like the table and the detail.
3. **Network.** The other parts are pills in a card, not loose lines; an interface whose speed the host did not report shows `not reported` instead of an empty cell.
4. **Backups.** A list that fails to load clears the loading placeholder, so a blank shimmering card no longer stays under the error.
5. **ui-check.** `scripts/ui-check/eve.sample.json` is given to the panel with `-eve-file`, so Events and Traffic are shot with data. Logs and Configs show `{}` there because the stub answers `{}`; that is the stub, not the panel.

| id | decision |
| --- | --- |
| D164 | **Controls with nothing to act on are hidden, not disabled.** The filters of Events and Traffic have no data behind them with the viewer off; a disabled form that cannot become usable is noise |
| D165 | **An unreported value is said, not left empty.** The rule of 18.57 for settings, applied to the interface speed |
| D166 | **The sample events live in the repository.** A screen that needs data to be judged is shot with data; the file is five lines |

6. **Found by CI on the first push.** `DPISTACK_VERSION` and the bundle (`dpistack-install.sh`) are part of a version bump; the test `tests/upgrade_from_release.bats` assumed that every release has a migration, so it expected `install.version` to move. A patch release with no migration has "nothing to migrate" and runs no install; the test now checks the recorded version only when an install ran.

Verified: `panel/web/test/empty-states.test.mjs` (4 cases; they fail on the code of v0.51.0), the 250 earlier JS tests, the Go tests, `ui-check` at three widths.

### 18.62 Task 55, IPS, Settings and Alerts (v0.51.2)

**Status:** done. These were the last screens of task 55 that nobody had looked at one by one (`ui-check`, 1440 px).

1. **IPS.** The headline badge said `na` in IDS mode, which means nothing to a reader; it says `IDS` now (`unknown` when the state cannot be read). An empty Drop rules section was a bare heading; it says `No drop rule counts reported.`
2. **Settings.** The Staged change card said "No changes are staged." and, under it, "No changes". The second line is gone when nothing is staged and stays as `Changed: N` otherwise.
3. **Cards.** A heading is followed by room (`.card > h2 + p, .card > h2 + div`), so the text under Details, Profiles and Staged change no longer touches it.
4. **Alerts.** Looked at, nothing changed: the empty states are the usual boxes.

| id | decision |
| --- | --- |
| D167 | **A badge says what it is.** `na` is an internal level; the person reads the mode (`IDS`) or `unknown`. The level still drives the colour |
| D168 | **The unit of work is called a task.** The index in 18.0, the headings of section 18 and the references in tests and comments say `task N` |

Verified: a new case in `panel/web/test/empty-states.test.mjs`, the other JS tests, `ui-check` at three widths.

### 18.63 The Update button when the panel is older than the installed dpistack (v0.51.3)

**Status:** done. Found on a host whose panel said `v0.50.0` while the installed `dpistack` was 0.51.2: the Update button showed "Update available to v0.51.2" and the click ended with `there is no newer release than 0.51.2`, and the audit line had the result `error` with an empty detail.

1. **Cause.** The panel decides that an update exists from the version it runs (the `-version` flag of its unit); root decides from the installed installer. When an update stopped before the panel was rebuilt or restarted, or a drop-in of `dpistack-panel.service` pins an old `ExecStart`, the two differ and every click was refused with exit 3.
2. **Repair.** `ctl self-update run` takes `--panel-version X` (a plain `1.2.3`, nothing else). The panel sends the version it runs. When the installed dpistack is the newest but the panel runs an older one, root starts the update unit with `self-update apply --repair`: the same release is downloaded and installed again, and the panel is restarted at the end, because a reinstall of the same version may see no change.
3. **A pinned command line.** When a drop-in of the panel unit sets `ExecStart` (an empty `ExecStart=` is only a reset), no reinstall can help; root refuses with exit 1 and names the file and what to do (move it away, `daemon-reload`, restart the panel). The file is never touched.
4. **Audit.** A refusal of `POST /api/update` writes the sentence of the verb as the detail of the audit line, a start writes `to=<version>`.

| id | decision |
| --- | --- |
| D169 | **The panel tells root what it runs.** Only the panel knows the version in its corner; guessing it from the unit would repeat the mistake of a pinned `ExecStart` |
| D170 | **A repair never edits a file of the person.** A drop-in with its own `ExecStart` is named, not moved |

An old panel does not send the argument, so the first repair of such a host is a manual run of the new release (`dpistack update --yes` from the command line, which sees the new release as newer); the button works from then on.

Verified: 6 cases in `tests/self_update.bats` (a repair is started, no repair when the versions are equal, a pinned drop-in is named and nothing is started, a reset-only drop-in does not block, the argument is checked, `apply --repair` installs again), 2 cases in the Go tests of the update API (the version is passed to the verb, a refusal is shown and audited).

### 18.64 An upgrade stopped on the port of the running panel (v0.51.4)

**Status:** done. Found on the host of 18.63: `dpistack update --yes` downloaded the release, printed the plan, and ended with `preflight: port 9800 (PANEL_PORT) is already busy (held by: dpistack-panel)` and `nothing was installed`. The installer copy had been renewed before that, so the host showed the new `dpistack` and the old panel, and the earlier click of the Update button had stopped the same way. This is the real cause of the state that 18.63 repairs.

1. **Cause.** A port held by a service that dpistack installed is not a conflict when the step of that service is current (`step_<name>_check` passes). At the start of an upgrade the step is never current: the new release has a new panel binary or unit, so the check fails, and the old service, which still holds its port, was reported as a stranger. The tests did not see it because the mock `ss` shows no real service.
2. **Fix.** `preflight_port_is_ours <step> <holder>`: the process that listens is the service of that step by its name (`dpistack-panel` for the panel, `evebox`, `ntopng`, `victoria-metric*` or `prometheus` for the metrics backend), or `docker-proxy` when the step runs in Docker. The same function serves the check of `settings set --apply`, which shares `preflight_port_conflicts`.
3. **Not weakened.** Another program on the port is still a conflict, and the name of one service on the port of another (`dpistack-panel` on the port of EveBox) is too.

| id | decision |
| --- | --- |
| D171 | **A service is known by what listens, not by whether its step is current.** The step is allowed to be out of date during an upgrade, the port of the old process is the same port |

Verified: 2 cases in `tests/access_step.bats` (the three services are not conflicts on their own ports; another program and a wrong pairing are), the first fails on the code of v0.51.3.

### 18.65 The heartbeat that outlived its stop, and a test that cloned the network (v0.51.5)

**Status:** done. A review pass over the whole tree (code, gate, tests). The gate stages for shell, security, the bundle, the generated files and the interface tests were green before the change; the findings below are what the review turned up.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | `heartbeat_stop` killed the subshell of the ticker but not the `sleep` it was waiting in. That `sleep` kept the standard output open for up to `DPISTACK_HEARTBEAT_SEC` (60 s), so whatever reads the output of an install that did a source build (`... \| tee`, `$(...)`, the panel's update job, a test) waited up to a minute after the install had ended | the ticker waits on a background `sleep` and a `TERM` trap kills it; the loop also checks the parent after each nap |
| 2 | low | the test "the source switch is written to dpistack.conf outside dry-run" reached the source build and cloned `github.com/OISF/suricata` for real, because there is no `git` in `tests/mocks/` and a global one would hide the tests that use the real `git` (`ndpi_step`, `self_update`, `upgrade_from_release`, the commit lookup of the panel step). It also needs the network and is slow | the test puts a stand-in `git` on its own `PATH` only |
| 3 | low | the `bash -c` scripts of `dpistack diag` put paths into the script text with double quotes; safe with today's fixed paths, fragile otherwise | the paths and the OS fields are arguments (`$1`, `$2`, ...) and the scripts are single-quoted (`SC2016` is disabled for that function, with the reason) |

Verified: `tests/heartbeat.bats` has a test that fails on v0.51.4 (31 s against a limit of 10 s) and passes now (under 1 s); the diag test also checks that the state section leaves out the `applied.` and `file_hash.` lines and keeps the others (the filter was correct before; this was not tested).

| id | decision |
| --- | --- |
| D172 | **A background helper is stopped together with what it waits in.** A ticker that sleeps is stopped by killing its `sleep` too, otherwise its open standard output keeps the readers of the installer waiting |
| D173 | **No global `git` mock.** A test that must not reach the network puts a stand-in `git` on its own `PATH` |

Open: the update archive (`selfupdate_fetch`) is checked for unsafe paths and for the version in `lib/common.sh`, but not against a checksum or a signature published with the release, so the Update button trusts the tag as GitHub serves it (the panel runs the update as root). A checksum file next to a release is cheap but is served from the same place, so it protects against a damaged download only; a signature (for example `minisign` or `cosign`, with a key kept off GitHub) protects against a moved tag and needs the owner's key and a change to the release workflow and to 4.5. That is a contract change (section 15) and is not made here. `self-update plan` also runs `install.sh migrate --plan` of the new release as root before the person confirms; that is the same trust as the update itself.

### 18.66 A watchdog that could not read the states looked healthy (v0.51.6)

**Status:** done. Found while reviewing `bin/dpistack-watch`.

`load_component_states` asked `dpistack status --json` and returned quietly when it failed (a broken `dpistack.conf`, a `dpistack` that dies before it prints). `main` then skips every component whose state is empty, so a run with an unreadable status wrote no component check at all and `health.json` said `overall: ok`: the watchdog was blind exactly when something was wrong, and no alert went out. Reproduced by two tests that failed before the change.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | an unreadable `dpistack status --json` (non-zero exit, or output without a `components` list) gave a healthy `health.json` and no alert | the check `watch.status` is always written: `ok`, or `warn` with the reason; the alert channels, the recovery message and the Overview of the panel treat it like the other checks |

| id | decision |
| --- | --- |
| D174 | **An unreadable status is a `warn` check of its own, not `crit` and not silence.** It is loud (`overall` becomes `warn`, one alert and a recovery message, the Overview line) but cannot start `WATCH_AUTORESTART`, which acts only on `<id>.process`, and a short failure of `dpistack status` does not page like a stopped Suricata. The old component checks are not carried over from the last good run: they would show a state that nobody read |

Tests: `tests/watch.bats` (a status that exits non-zero, a status that prints no list, and the recovery on the next run), `panel/web/test/overview-model.test.mjs`.

### 18.67 The firewall rules for an IPv6 network, and the rules of a failed run (v0.51.7)

**Status:** done. Found while reviewing `lib/step_access.sh`.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | `LAN_CIDR` accepts IPv6 networks (`schema_cidr_ok`, the same check as `HOME_NET`), but `access_fw_rich_rule` wrote `family=ipv4` for every network. firewalld rejects an IPv6 address in a rule of family ipv4, so with `FIREWALL_MANAGE=auto` on a firewalld host an IPv6 entry made the access step fail | the family follows the address: a network with a colon is `family=ipv6`, any other `family=ipv4` (ufw takes both as they are) |
| 2 | low | when adding a rule failed part-way in `access_firewall_sync`, the rules added before it were not written to `access.fw.rules`. The next run saw them as the administrator's own and uninstall never took them out | the rules added so far are written down before the step returns the failure |

| id | decision |
| --- | --- |
| D175 | **The rules that were added are written down even when the run fails.** What dpistack added is dpistack's to remove; losing the record on an error would turn its rules into the administrator's |

Tests: `tests/families.bats` (the rich rule of an IPv6 and an IPv4 network, and the state after a failed second rule); both fail on v0.51.6.

### 18.68 What a real host showed: hiredis, the diag report and an inactive ufw (v0.51.8)

**Status:** done. Found by reading the `dpistack diag`, `health` and `status` output of a real Debian 13 host (Suricata 8.0.8 built from source with nDPI, ACCESS_MODE=lan, EVE_REDIS=yes).

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | **`EVE_REDIS=yes` never worked.** The install and every `dpistack status` printed `EVE_REDIS=yes is not used: this Suricata was built without hiredis`, and `redis.eve_stream` read `ok 0`. The build did pass `--enable-hiredis` (recipe 2). The cause was `suricata_has_redis`: it looked for a line `Redis support: yes` in `suricata --build-info`, and Suricata prints `hiredis support: yes` (the configure summary of 8.0.8; there is no `Redis support:` line). The check could never succeed, so the Redis output was never written to `suricata.yaml`. The mock of `suricata` in the tests printed the invented line, which is why the tests passed | the check reads `hiredis support: yes` (or the old spelling) and, failing that, whether the binary links `libhiredis`; it moved to `lib/config.sh` next to `suricata_redis_target`. The mock prints the real line, with tests for the real line, for `no`, and for the invented line not counting |
| 2 | medium | with `EVE_REDIS` set and no hiredis the watchdog said `redis.eve_stream ok 0`: an empty stream read as a healthy one | the check is `warn`, with the reason, when `suricata_has_redis` fails |
| 3 | low | `dpistack diag` ran `suricata --version`, which Suricata does not have (`unrecognized option`) | `suricata -V` |
| 4 | low | with `EVE_SYSLOG=yes` the journal section of the report held 40 lines of eve events (stats, flows) and no message of any service | the events (`"event_type"`) are filtered out of that section, which takes the last 40 of 400 other lines; the Suricata section also lists the hiredis line and whether the binary links `libhiredis`, and the package list names `libhiredis` |
| 5 | low | ufw was installed but inactive, `FIREWALL_MANAGE=auto` added its rules, and nothing said that none of them was enforced (the web ports listened on every address) | a warning when rules are added to an inactive ufw; ufw is not turned on by the installer (without an ssh rule that would lock the administrator out) |

| id | decision |
| --- | --- |
| D176 | **A test double copies the real output, not the output the code expects.** The mock of `suricata --build-info` now prints the line the 8.0.8 `configure.ac` has; the invented one is a test that must not count |
| D177 | **A configured output that cannot work is a `warn` check, not a quiet `ok`.** An empty Redis stream with `EVE_REDIS` on and no hiredis is told by `redis.eve_stream` |
| D178 | **ufw is never turned on by the installer.** An inactive ufw gets the rules and a warning with the command; firewalld that is not running keeps the earlier message and no rules |

On the host: `sudo dpistack update` (or `reconfigure`) renders the Redis block; then `redis-cli xlen suricata` should grow. Not changed: the watchdog uses about 1.1 s of CPU per run (`dpistack status --json` asks every component for its version); that is a cost, not an error.

### 18.69 A configuration change that rebuilt Suricata (v0.51.9)

**Status:** done. Found while reading `lib/step_suricata.sh` for the effect of the v0.51.8 change on a host that builds Suricata from source.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | with `SURICATA_SOURCE=source`, `step_suricata_apply` always called `suricata_build_from_source`. The step is applied whenever its check fails, and the check also compares `suricata.yaml`, the logrotate file, the unit and the drop-in with their rendered text, so any change of the configuration (a new field in `suricata.yaml`, a mode switch, `STATS_INTERVAL_SEC`) ran `git fetch`, `submodule update`, `autogen.sh`, `configure` and `make` again although the built commit and the build recipe were the wanted ones. That takes many minutes on a small host, and cannot be done offline: a failed `git fetch` stopped the step, so the configuration change was not applied. The nDPI step does not have this, because its check is about nDPI alone | `suricata_source_build_current` (the binary is the one in `/usr/local`, its commit is the commit of the wanted ref, its recipe is the current one) is used by the check and at the start of `suricata_build_from_source`, which returns at once when the build is the wanted one |

| id | decision |
| --- | --- |
| D179 | **A build is made when its input changed, not when anything else did.** A new release (the commit of the wanted ref), a new recipe, or no build at all builds Suricata; a changed configuration only renders and restarts. To build again by hand, remove the line `suricata.built_ref` from the state file and apply the step |

Note: the nDPI plugin is built inside the Suricata tree against the nDPI sources. A new nDPI release alone does not rebuild Suricata (it did not before either, unless some other change applied the step); raise `SURICATA_BUILD_RECIPE` or remove `suricata.built_ref` when that is wanted.

Tests: `tests/families.bats` (a current build runs nothing; an older recipe fetches and configures once); it fails on v0.51.8 (two configures).

### 18.70 A watchdog run that never ends (v0.51.10)

**Status:** done. A hardening found while reading `templates/dpistack-watch.service.tpl`; no host has shown it.

`dpistack-watch.service` is `Type=oneshot` and had no `TimeoutStartSec`; systemd gives a oneshot unit no start timeout unless one is set. The watchdog takes a `flock` (`flock -n 9 || exit 0`) so two runs do not overlap, and its alert calls have `--max-time`, but `dpistack status --json` and the checks it starts (`systemctl`, `redis-cli`, `ss`) have none. One call that never answers would keep the first run alive and the lock held; every later run of the timer would find the lock and exit at once, and `health.json` would stop moving with nothing to say so.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | low (not seen on a host) | a hung run of the watchdog silences it | `TimeoutStartSec=600` in the unit: systemd ends a run that lasts ten minutes and the next timer run starts. A normal run takes seconds; a component it restarts can take minutes (Suricata loading its rules) |

| id | decision |
| --- | --- |
| D180 | **Every unit that the watchdog or the installer runs on a timer has a start timeout.** A job that can wait on something outside it must be ended by systemd, or it ends the monitoring it belongs to |

Test: `tests/watch_step.bats` (the rendered unit has the line); it fails on v0.51.9.

### 18.71 A password the API took and the sign-in refused (v0.51.11)

**Status:** done. Found while reading `panel/internal/api/users.go`.

`checkPassword` held a password to 8 to 256 characters (`utf8.RuneCountInString`), but `auth.Verify` returns false for a password longer than 512 bytes (`maxPasswordLen`, there to keep a huge body from reaching argon2). A password of 200 Chinese characters is 600 bytes: the API accepted it when the account was made or the password changed, and the account could never sign in, with no message at any step.

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | low to medium (rare: long passwords in scripts that use more than one byte per character) | the API accepted a password that `Verify` always refuses | the limit is `auth.MaxPasswordBytes` (512, exported); `checkPassword` refuses a longer password with a message that names both limits, for creating a user, editing one and changing one's own password |

| id | decision |
| --- | --- |
| D181 | **A limit is held where the value comes in, with the unit it is checked in.** The sign-in checks bytes, so the API checks bytes too; a value that is accepted must be a value that works |

Test: `TestCreateUserChecksItsInput` posts 200 characters of 3 bytes each; on v0.51.10 the API answered 201 and called `ctl users add`, now it answers 400. The Go tests were run with Go 1.27.4 (the module needs 1.26); `go vet` and `go test ./...` are clean.

### 18.72 The journal part of the report that came out empty (v0.51.12)

**Status:** done. Found in the `dpistack diag` of the real host after the update to v0.51.10 (Redis stream filling at about 4 events in 23 s, `hiredis support: yes`, no Suricata rebuild between the update steps).

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | low | the journal section of v0.51.8 took the last 400 lines and left out the eve events. With `EVE_SYSLOG=yes` the events are one line every ten seconds or so, so 400 lines are under an hour and hold no message of any service: the section came out empty, with nothing to say why | two sections. `journalctl: warnings and errors` takes the lines of priority warning and above of the six services (the events are info), and `journalctl: recent messages` takes the last 5000 lines, drops the events and keeps 40, and says `(only eve events in the last 5000 journal lines)` when nothing is left |

| id | decision |
| --- | --- |
| D182 | **A diagnostic that filters must say when the filter removed everything.** An empty section reads as "nothing to report"; it has to tell "nothing happened" from "all of it was left out" |

Not a bug: the EVE-to-Redis stream has no reader in dpistack. ntopng's `--redis` is its own store, not the stream; the stream is an output for the administrator's own consumers, bounded by `EVE_REDIS_MAXLEN`, and `redis.eve_stream` watches the bound. Also not in the code: two lines of the report were split in the middle (`step.panel.ts=2` and `026-...`, earlier `enabled=ena` and `bled`); `diag_section` prints what the command prints and nothing in the installer wraps lines, so this comes from the terminal or the copy. The saved file `/tmp/dpistack-diag.*` would show it.

Test: `tests/families.bats` (the warning by priority shows, the error among the events shows, the events do not, and a journal of events only says so); it fails on v0.51.11.

### 18.73 Tasks 57 to 65: the gaps found in a review of v0.51.12

**Status:** all done: 57 to 65 in this order (57 in v0.52.0, 63 in v0.59.0, 64 in v0.60.0, 65 in v0.63.0; the others in the versions of the index above), and the two that the owner added later, 66 (a certificate is mandatory, v0.61.0, 18.78) and 67 (Caddy, v0.62.0, 18.79). The owner listed nine gaps on 2026-11-21 and asked for them as tasks; items 1 to 7 of the list are tasks 57 to 63, item 8 (password only, no TLS) is split into task 64 (TLS) and task 65 (two-factor sign-in), and item 9 (self-signed certificates) is part of task 64. Rules for all of them: the general rules after the index in 18.0 hold; every new key is in the schema, the example, the hints (English and Russian) and the generated reference; every new verb is in 4.5; nothing is shown that the program cannot do; every change has a test; the version is raised by the PR that merges the task. "Choose yourself" decisions are taken here.

**Task 57, detection alerts leave the panel.** The finding: the watchdog notifies only when one of its own health checks changes state; a Suricata alert (`event_type: alert`) is listed in the Alert Center and goes nowhere else; the channels are `panel`, `log`, `tg`, `mail`; there is no severity threshold and no rate limit for detections.

- New channels in `ALERT_CHANNELS`: `webhook` and `syslog`. `webhook` POSTs to `ALERT_WEBHOOK_URL` (a secret, because the URL of a Slack or Discord hook is the credential) in the shape chosen by `ALERT_WEBHOOK_FORMAT` (`json`, `slack`, `discord`, `ntfy`). `syslog` sends one message to `ALERT_SYSLOG_TARGET` (`host[:port]`, 514 by default) over `ALERT_SYSLOG_PROTO` (`udp` or `tcp`) with `logger`. The health alerts use the new channels too.
- New keys for detections: `DETECT_NOTIFY` (`yes|no`, default `no`), `DETECT_NOTIFY_SEVERITY` (`high|medium|low`, default `high`: this severity and the more severe ones; Suricata severity 1, 2, 3), `DETECT_NOTIFY_CHANNELS` (a subset of the channels without `panel`; empty means `ALERT_CHANNELS` without `panel`), `DETECT_NOTIFY_MAX_PER_HOUR` (1 to 1000, default 20), `DETECT_NOTIFY_DEDUP_MIN` (0 to 1440, default 60; 0 turns it off).
- The watchdog reads the new lines of `eve.json` on every run from a saved position (`detect-notify.json` in the state directory: the inode, the offset, the hour window, the keys already sent), takes at most 4 MiB per run and only complete lines, and sends the alerts of the chosen severity. One alert per signature, source and destination in each de-duplication window; after `DETECT_NOTIFY_MAX_PER_HOUR` messages in an hour the rest are counted and one summary message goes out when the hour turns (the count and the three most frequent signatures).
- Review of the task (second pass, found and fixed in the same session):

| No | Severity | Finding | Fix |
| --- | --- | --- | --- |
| 1 | medium | the same stop-and-go risk as D180: a channel that does not answer holds the flock for 10 s per message | detection runs last (after `health.json`), at most 25 messages per run, `--max-time 10` on every call; the unit's `TimeoutStartSec=600` bounds the rest |
| 2 | medium | a line still being written would be parsed as broken JSON and lost | only whole lines are consumed; the offset stops before a line without its newline; a single line over the 4 MiB cap is skipped so the reader cannot stall |
| 3 | low | `jq` stops at the first line that is not JSON | the filter is `jq -R 'fromjson? | ...'`, a bad line is skipped |
| 4 | low | the secret URL of a hook in the arguments of `curl` | the URL, the headers and the body go on stdin (`-K -`); a test checks `ps`-visible arguments |
| 5 | low | `DETECT_NOTIFY_CHANNELS` could name a channel without an address | `config_validate` refuses a channel that is not in `ALERT_CHANNELS`, and `DETECT_NOTIFY=yes` without any channel but `panel` |

Open: the state of triage (acknowledged, snoozed) does not silence a delivery (decided below); a delivery to a channel that failed is not retried, because the position moved on (a retry queue is not planned: the Alert Center still lists the alert).

- The panel's Settings screen shows the keys (group `watch`); the Alert Center is unchanged: delivery is a side channel, the states `acknowledged` and `snoozed` do not change what is sent (a person who wants silence adds an exception, 18.40, and Suricata no longer writes the alert).

**Task 58, block from the program.** The finding: `rules-sid` and `rules-group` only enable and disable; no switch to `drop`, no block of a host from an event, no allow or deny list; the Exceptions screen suppresses and does not block. Planned form: `dpistack ips rule drop|alert <sid>` and `ips group drop|alert <group>` write `modify.conf` through `suricata-update` (`modify` lines that turn `alert` into `drop`); `ips block add|remove|list <addr> [--days N] [--note T]` writes the generated `dpistack-block.rules` (`drop ip <addr> any <> any any`, sids 9100000 to 9199999); `ips allow add|remove|list <addr>` writes `pass ip` rules ahead of them. The Events screen gets "Block this host" next to "Create exception", the IPS page gets the lists. In IDS mode a drop rule only alerts, the page says so.

**Task 59, capture performance.** The finding: the `af-packet` block has no threads, ring size, `tpacket-v3`, block size, memcaps or CPU affinity, and nothing turns off GRO, LRO, GSO and TSO. Planned keys: `CAPTURE_THREADS` (`auto|N`), `CAPTURE_RING_SIZE`, `CAPTURE_BLOCK_SIZE`, `FLOW_MEMCAP`, `STREAM_MEMCAP`, `CAPTURE_CPUS`, `NIC_OFFLOADS_OFF` (`yes|no`); the offloads are turned off by a small unit that runs `ethtool -K` for the capture interfaces at boot and again after a reconfigure; the watchdog message for packet drops names the key to raise.

**Task 59, what was done (v0.54.0).** The keys and what each writes are in 4.3. Every default writes what the template always had, so an upgrade changes nothing until a key is set. `suricata_render_af_packet_block` adds `threads` (not for `auto`), `tpacket-v3`, `ring-size` and `block-size` to every interface; `suricata_render_yaml` fills `flow.memcap`, `stream.memcap`, `stream.reassembly.memcap` and the worker CPU set through placeholders. `NIC_OFFLOADS_OFF=yes` writes `suricata.service.d/dpistack-nic.conf` with one `ExecStartPre=-ethtool -K IFACE gro off lro off gso off tso off` per interface, installs `ethtool` when it is missing, is checked and applied with the mode drop-in (`suricata_mode_files_current` and `_apply`) and is removed by `uninstall`. `config_validate` refuses `CAPTURE_TPACKET=v3` with IPS over af-packet, a backwards CPU range and `NIC_OFFLOADS_OFF=yes` with a container. The watchdog's drop message ends with the keys that reduce drops. Not done, on purpose: no automatic sizing from the host (the right ring and memcap depend on the traffic, and the message points the owner to them), and the panel only shows the keys on the Settings screen. `tests/capture_tuning.bats` has 13 tests.

| id | decision |
| --- | --- |
| D191 | **Offloads are switched off by a drop-in, off by default.** A drop-in of `suricata.service` runs before every start, so a reboot or a NIC reset cannot leave them on; it touches only the capture interfaces named in `IFACES`. The default is `no` because on a single-NIC host `IFACES` is also the management interface, and turning offloads off there costs CPU the owner did not ask to spend. The drop alert tells the owner when it is the right switch |

**Task 60, your own pcap.** The finding: offline replay takes only the shipped pcaps. Planned: `dpistack pcap analyze FILE [--json]` runs Suricata offline on a file in a private directory (`-r`, its own log directory, the live rules, nothing written to the live logs) and prints the alerts, the application protocols of the flows (nDPI) and the counts; the panel uploads a file up to a limit set by `PCAP_MAX_MB` and shows the same. The file is deleted after the run unless `--keep` is given.

**Task 60, what was done (v0.55.0).** The verb and its output are in 4.5, the route in section 5, `PCAP_MAX_MB` in 4.3. `templates/suricata-analyze.yaml.tpl` is the offline configuration: the live `suricata.rules`, the live `threshold.config`, the real `HOME_NET` and the nDPI plugin when it is installed, with `eve-log` types `alert` and `flow` going to the private directory. The IPS screen has "Analyze a capture" (a file input, an Analyze button, an alerts table and an application protocols table); it is optional in `start`. Not done, on purpose: no `--keep` (the file is the owner's own, and keeping an upload is a copy of their traffic), no per-run rule changes (a rule under test is added to `local.rules` first), no streaming progress.

| id | decision |
| --- | --- |
| D192 | **A replay honors the live exceptions and the real HOME_NET.** `ips test` replays with `HOME_NET: any` because it checks that a rule can match; this verb answers "what would my sensor have said about this traffic", so it uses what the sensor uses, and an exception that hides an alert on the host hides it here too. The panel takes the capture as the raw body and not as a multipart form: no form parser in the path, the size is bounded before any byte is stored, and the verb checks the first bytes anyway |

**Task 61, history and traffic intelligence.** The finding: Metrics keeps one day, Traffic and Events work on the newest 500 events, flows appear only when they end, no reports, no per-device history, no new device detection, no GeoIP or reputation lists. Planned: a daily roll-up file per day in `/var/lib/dpistack/history/` written by the watchdog from `flow` and `alert` events (per device: bytes, flows, top applications); `dpistack report daily|weekly`; a `device.new` alert when an address appears that was not in the last 30 days; GeoIP from the free DB-IP Lite country database (no account key, unlike GeoLite2); IP and domain blocklists as Suricata datasets from a list of URLs.

**Task 61, what was done so far (v0.56.0).** `history_update` is the last step of a watchdog run, after `detect_notify`, with a cursor of its own (`history-cursor.json`: inode and offset; the same whole-line, 4 MiB and rotation rules as 18.73 task 57). `history_delta` (jq) turns the new `flow` and `alert` events into one object per day: `flows`, `bytes`, `apps` (flows and bytes), `devices` (every private address of a flow: flows, bytes, applications) and `alerts` (count, message, severity); `HISTORY_JQ_MERGE` (in `lib/history.sh`, shared with the verbs) adds it to `history/YYYY-MM-DD.json` level by level. A private address is `10/8`, `172.16/12`, `192.168/16`, `169.254/16`, `fe80::/10` or `fc00::/7`. `devices.json` (mode 0600) holds the first and last day of each; `DEVICE_NEW_NOTIFY=yes` sends one message per address through the channels of the detections (18.73 task 57). Open in task 61: GeoIP (DB-IP Lite), the IP and domain blocklists as Suricata datasets, and the panel's screens for the reports and devices.

| id | decision |
| --- | --- |
| D193 | **The first run learns, it does not announce.** When `devices.json` does not exist yet, every address in the first batch is recorded without a message, and the cursor starts at the end of `eve.json` (as D185): turning the setting on must not announce the whole network as new |
| D194 | **History is off by default and has its own cursor.** Reading and summing the events costs a `jq` pass on every watchdog run, which a busy sensor should choose to pay; a cursor of its own means a change in the detection setting cannot lose or repeat history. A day file is a small sum, not a copy of the events: the full detail stays in `eve.json` and EveBox |

**Task 62, alert state that does not lose alerts.** The finding: the Alert Center reads the last 8 MiB of `eve.json`, so an old un-triaged alert on a busy sensor drops out; `events.jsonl` is never rotated. Planned: the same cursor as in task 57 appends every alert to `alerts-index.jsonl` (bounded by age and size, with the state of triage kept by key), the Alert Center reads the index, and `events.jsonl` is rotated by size with five old files.

**Task 62, what was done (v0.57.0).** `alerts_index_update` is the last data step of a watchdog run, with its own cursor (`alerts-cursor.json`). It reads the new `alert` events and keeps, for every `signature_id`, `{sid, msg, category, severity, first_seen, last_seen, count}` in `alerts-index.json`; an entry whose last alert is older than `ALERT_INDEX_DAYS` is removed. `eve_chunk_read` and `eve_chunk_commit` are the reader that this and the history of task 61 share (whole lines, at most 4 MiB a run, rotation by inode or size). `alerts_conditions` in `lib/alerts.sh` merges the index with the tail of `eve.json`: for a rule both know the span is the wider and the count the larger; a rule only the index knows is listed too; a broken index is ignored. States (acknowledged, snoozed, resolved) are keyed by `sid:N` as before, so they apply to indexed alerts unchanged. `events_rotate` moves `events.jsonl` to `.1` past 5 MiB and shifts `.1` to `.5` (five old files); the Alert Center history reads the tail of the live file. `tests/alert_index.bats` has 8 tests, `tests/alerts.bats` 3 more.

| id | decision |
| --- | --- |
| D195 | **The first run of the index reads the last 8 MiB, not only the end.** This is the opposite of D185 and D193 on purpose: those settings start something new, so they must not announce history; the index replaces what the Center already showed, so it must start with it, or turning it on would make alerts disappear |
| D196 | **The index is on by default, and a count is a lower bound.** The cost is one `jq` pass over the new alert lines per run, which the tail read already paid in the panel. A count that is the larger of the index and the tail never double counts, and an alert the watchdog missed (it was down) is still in the tail while it is there |

**Task 63, backup that looks after itself.** The finding: no schedule, no retention, no encryption although the archive holds `users.json`; the archives sit in the state directory that `uninstall` deletes; the panel cannot upload; a restore onto another host was never tried. Planned keys: `BACKUP_SCHEDULE` (a systemd calendar, `off` by default), `BACKUP_KEEP`, `BACKUP_DIR` (default `/var/backups/dpistack`, which `uninstall` keeps), `BACKUP_AGE_RECIPIENT` (an `age` public key: the host can encrypt and cannot decrypt, so a stolen host does not open the archives); an upload verb and screen; a test that restores an archive into an empty root.

**Task 64, TLS of the panel and self-signed certificates.** The finding: sign-in is password only over plain HTTP in `lan` mode, and there is no certificate automation. Planned: `PANEL_TLS` (`off|selfsigned|existing`, `selfsigned` by default for `ACCESS_MODE=lan`), `PANEL_TLS_CERT`, `PANEL_TLS_KEY`; the program makes an ECDSA P-256 certificate with the host names and addresses in the subject alternative names (`openssl`), renews it when under 30 days are left (the watchdog), shows the SHA-256 fingerprint in `dpistack status`, the install report and the panel; the cookie gets `Secure` when TLS is on; the existing nginx certificate of `NGINX_TLS=selfsigned` (RSA 2048, ten years, no SAN) is made the same way.

**Task 65, two-factor sign-in.** The finding: password only. Planned: TOTP (RFC 6238, SHA-1, 6 digits, 30 seconds, written with the standard library: `crypto/hmac` and `crypto/sha1`, no new dependency) per account, switched on by the account in the panel, ten one-time recovery codes shown once, the secret kept in `users.json` in the file mode that it already has; `dpistack users 2fa-reset <name>` for a lost device (root only).

| id | decision |
| --- | --- |
| D183 | **One `webhook` channel with a format, not one channel per service.** Slack, Discord and ntfy are an HTTP POST with a different body; three channels would triple the keys and the tests for the same transport. A fourth service is a new `ALERT_WEBHOOK_FORMAT` value |
| D184 | **Detection notifications are off by default.** A sensor on a real network can raise thousands of alerts an hour; a default that sends them to a phone teaches the owner to mute the channel. The owner turns it on and picks a severity |
| D185 | **The first run reads from the end of `eve.json`.** A watchdog that starts after an upgrade must not send the history of the file; a rotation (a new inode or a smaller size) reads the new file from its start |
| D186 | **A limit is announced, not silent.** When the hourly limit is hit the rest is counted and one summary message says how many alerts were held back and which signatures led |
| D187 | **Block and allow entries live in `local.rules`, not in a new rule file.** `suricata-update` already merges `local.rules` into the rule set, `rules-local check` and `suricata -T` already guard it, backups and restore already carry it, so a new file would need a template change, a migration and a second place to restore. Each entry is marked by a comment line so the verb never touches a rule written by hand |
| D188 | **No expiry unless asked.** A block that vanishes on its own is a worse surprise than one that stays; `--days N` is there for a temporary block and `prune` removes what ran out. The owner already chose this for exceptions (18.41) |
| D189 | **`rules-sid drop` and `rules-group drop` use `drop.conf`.** It is the file `suricata-update` reads for exactly this (it turns the named rules into `drop`), so the verb adds a line instead of rewriting rules; `alert` removes the line |

**Task 58, the Rules screen (v0.53.1).** The screen reads `drop.conf` with the other two lists. A search result that is not disabled has a Drop button (Alert only when it already drops), a group enabled by hand has the same, and the section "Rules that drop" lists every sid and group of `drop.conf` with the way back. Drop asks for a confirmation that says it acts in IPS mode only; Alert only does not ask. Every change runs `POST /api/rules/sid/{sid}/{drop|alert}` or `POST /api/rules/groups/{group}/{drop|alert}` and says, like the other edits, that it takes effect with the next rules update. The section is optional in `start`, so a page without it works as before.

### 18.74 CI failure reports (v0.53.1)

**The finding.** CI for v0.53.0 failed on a rule of the suite (R138, a bare `!` in a test), and the failure was hard to read from outside GitHub: the commit status held only the name of the first failing test, without the reason under it, and the job log is served from a host that tools without a browser cannot always reach.

**What changed.** `scripts/ci-report.sh LOG LABEL` reads the log the gate wrote and reports every failure in three places: workflow annotations (`::error::`, at most 10, readable through the check-runs API), the job summary (every failure with the `#` lines under its `not ok`), and commit statuses (at most 6, the test and the first line of its reason, 130 characters). A gate stage (`FAIL:`), a Go test (`--- FAIL`, `FAIL`) and a `panic:` count as failures; a log with none of them reports its last lines, so a job that died for another reason is never silent. A failing `gh` or a missing log does not turn into a second failure. The `Report failing checks` steps of `bats` and `checks` call it. The `gate` job writes which results it saw into the summary and an `::error::` that says that `failure` names its tests in the job and that `cancelled` or `skipped` means the job never reached them. The three `Install tools` steps set `Acquire::Retries "3"` for apt, so one slow mirror does not fail a run. `tests/ci_report.bats` has 8 tests.

| id | decision |
| --- | --- |
| D190 | **Annotations and the summary, not only statuses.** A status holds 140 characters and one line; a failure needs its reason. Annotations are limited to 10 per step and are read through the API without the log host; the summary has no such limit. The statuses stay because branch protection and the commit list show them |

### 18.75 Settings that an update brings or finds empty (v0.58.0)

**The finding.** An update installed the new version on the saved config without asking: a key the saved `dpistack.conf` did not have took its default, and the next write of the file made it look chosen; a key saved with no value where the program needs one stayed empty. Nobody was told, and the panel showed nothing.

**What changed.** `lib/pending.sh`. `pending_scan` compares the saved `dpistack.conf` with the schema before `install` writes it: a key that is not in the file is `new`; a key that is there with no value, whose default is not empty and whose empty value has no meaning of its own (`schema_empty_meaning` is silent) is `empty`; a key that does not apply to the config as it is (`menu_key_skipped`: its component is off, its channel is not used) and every secret are never listed. `cmd_install` records the result in the state file (`pending.keys`, joined with what an earlier update left unanswered) right after the layers are loaded and before anything writes the config; the end of an install says how many are pending and names `dpistack update-keys`. `dpistack update-keys` (4.5) lists, gives JSON, asks or keeps the defaults. `dpistack update` runs the new version's own installer (`install.sh update-keys`) before the update starts, while there is a terminal; with `--yes` or without a terminal it lists them and the defaults apply. The questions are asked by the new version because only it knows its schema. A host that updates from a version without this feature gets the list after the update: the install records the keys and `update-keys` asks then. `settings list --json` has a `pending` field per key (`new`, `empty` or empty), and the Settings screen shows a box "New or empty settings" with a button per key that opens it, and a New or Empty mark on the row. `tests/update_keys.bats` has 12 tests, `tests/self_update.bats` one, `panel/web/test/settings2.test.mjs` two.

| id | decision |
| --- | --- |
| D197 | **Blocklists are rule sources, GeoIP is not built.** The IP and domain lists that the task named (abuse.ch Feodo and SSLBL, ET compromised hosts, and similar) are in the `suricata-update` source index, which `rules-sources list`, `enable`, `add-url` and the Rules screen already drive; a second system of Suricata datasets would duplicate that, and the `load` path rules of datasets cannot be checked here. GeoIP needs a Suricata built with libmaxminddb, a database with a licence (MaxMind) or a monthly download (DB-IP) and a `geoip-database` setting; none of that can be proven without a real sensor, so it is not shipped half-way. The owner asked for ready-made solutions over new code, and this follows it |
| D198 | **The new version asks, and the answer needs no restart of the update.** The update runs the new installer's `update-keys` before it starts and with `DPISTACK_NO_APPLY=1`, so the answers are only written; the update then applies everything once. Run alone, `update-keys` applies its answers with `reconfigure`. The first update from an older version cannot ask (the old code has no such step), which is why the install records the list and the verb can ask afterwards |

**18.75, second pass (v0.58.1).** `pending_scan` finds two more kinds. `invalid`: a saved value that `schema_validate_one` refuses, whatever wrote it; `update-keys` offers the default for it. `review`: a key listed in `SCHEMA_SINCE_TABLE` (`lib/schema.sh`, one line per release with the keys it added after 0.51, to be extended when a release is cut) whose saved value still equals its default and whose release is newer than `settings.reviewed` in the state file (a version number; missing means 0.0.0). `update-keys` (asking or `--yes`) writes `settings.reviewed`, so the keys of this release and the earlier ones are no longer offered; a fresh install writes it at once (`pending_baseline`: the wizard or the defaults were the choice), a dry run writes nothing. This reaches the hosts that updated before 18.75 existed: their config already holds the new keys at their defaults, so "missing" finds nothing. `dpistack report --json` has an `enabled` field (`HISTORY_ENABLE`), and the History screen says "History is off" with a button to Settings instead of waiting for traffic; the Settings box and marks show the four kinds with a sentence each (`pendingHelp`).

| id | decision |
| --- | --- |
| D199 | **A key still at its default is offered once per release, until the settings were reviewed.** A feature that is off by default is invisible: the owner who updated three versions ago was never told that detection alerts or history exist. A value that differs from the default was chosen and is left alone; answering (or keeping the defaults) once ends the offers up to this release, so the list does not nag |

### 18.76 Task 63: backup that looks after itself (v0.59.0)

**What changed.** Four keys (4.3): `BACKUP_SCHEDULE` (`off` by default, or a systemd calendar expression), `BACKUP_KEEP` (7), `BACKUP_DIR` (`/var/backups/dpistack`), `BACKUP_AGE_RECIPIENT` (an `age` public key). The `watch` step now also writes `dpistack-backup.service` and `dpistack-backup.timer` (`OnCalendar=`, `Persistent=true`, a 5 minute random delay) when the schedule is not `off`, and removes them when it is; they do not depend on `WATCH_ENABLE`. The service runs `dpistack backup run`: one archive of the usual files (the same set as D46) into `BACKUP_DIR` (directory 0700, file 0600), encrypted to the recipient when one is set (`.tar.gz.age`, and no plain copy is left), then everything past the newest `BACKUP_KEEP` is deleted. Only names of the form `dpistack-backup-*.tar.gz[.age]` are ever deleted. `backup verify` and `backup restore` take `--identity KEYFILE` for an encrypted archive; `backup list` shows the scheduled archives too (an encrypted one by name and size only). `config_validate` refuses a schedule that `systemd-analyze calendar` rejects and a recipient with `BACKUP_SCHEDULE=off`. `uninstall` removes the two units and never `BACKUP_DIR`, with or without `--purge`. CI installs `age` so the encryption tests run. `tests/backup_schedule.bats` has 14 tests, among them a restore of an encrypted archive onto an empty root.

**Not done, on purpose.** The panel cannot upload an archive, and it does not see or download scheduled archives: the panel reads only the archives directory, and `backup run`, `--identity` and `BACKUP_DIR` are closed to it (exit 5), so a stolen session cannot make root read a key file or open the encrypted archives. A restore still ends with `dpistack reconfigure` by hand, and it still replaces files one after another under one lock (18.36).

| id | decision |
| --- | --- |
| D200 | **Scheduled archives live outside the state directory.** `uninstall` removes the state directory; a backup that disappears with the thing it protects is of no use after a failed install. `BACKUP_DIR` is also kept with `--purge`: it is the way back |
| D201 | **With a key set, no plain copy is made on the host.** The plain archive exists only in a private temporary directory during the run. The host can write the archive and cannot read it, so a stolen host or a stolen backup disk does not open `users.json`. The cost: restoring needs the private key, which the owner keeps elsewhere, and this is said at the verb |
| D202 | **`age` and not a home-made cipher or GPG.** It is a ready-made, small tool with public-key encryption and no key management on the host (the owner's preference for ready-made solutions); it is installed by the `watch` step when a key is set and its package exists |

### 18.77 Task 64: the panel serves HTTPS itself (v0.60.0)

**What changed.** `PANEL_TLS=selfsigned` makes the panel listen with TLS (`-tls-cert`, `-tls-key`; TLS 1.2 or later, `Secure` on the session cookies because the request is TLS). The certificate is made by `tls_make_selfsigned` in `lib/common.sh`: an EC P-256 key, 825 days, `subjectAltName` with `localhost`, `127.0.0.1`, `::1`, the host name and the addresses of the host, key 0640 for the group `dpistack`. `PANEL_TLS=existing` takes `PANEL_CERT` and `PANEL_KEY`; the apply refuses files that are empty or that the user `dpistack` cannot read, and says which. The panel reads the pair again when either file changes (`panel/internal/tlsutil`), so a renewal, by the watchdog or by certbot, needs no restart; a half-written pair keeps the old certificate and the next handshake tries again. `dpistack tls show` prints the expiry and the SHA-256 fingerprint of each certificate, `tls renew [--force]` makes new self-signed ones, and the watchdog calls `tls renew` every run: a self-signed certificate with fewer than 30 days left is made again (a failure is a `tls.renew` warning in the health report). The nginx self-signed certificates are made by the same function (they were RSA 2048 for 3650 days with a CN only) and nginx is reloaded after a renewal. The metrics scrape of a panel with TLS uses `scheme: https` with `insecure_skip_verify` (loopback; the name in the certificate is not the address of the scrape). `dpistack info`, the security screen and the metrics report print `https` for the panel.

**Refused on purpose.** `PANEL_TLS` with `ACCESS_MODE=nginx` (nginx terminates TLS, set `NGINX_TLS`; two layers would only hide which one a browser sees) and with `PANEL_RUNTIME=docker` (the container does not see the certificate files).

| id | decision |
| --- | --- |
| D203 | **The certificate helpers live in `lib/common.sh`.** The installer, `dpistack` and the watchdog all need them, and `common.sh` is the one library all three load; a new library would be one more file in every list of files (bundle, self-install, watchdog, tests) for about eighty lines |
| D204 | **EC P-256 and 825 days.** Small, fast and accepted by every browser; 825 days is the longest lifetime that Apple platforms accept for a certificate, so a self-signed certificate that is trusted by hand does not fail on a rule meant for public CAs. Renewal is at 30 days before the end |
| D205 | **The key is replaced first, then the certificate.** Both are written as `.new` files and moved; a reader that loads between the two moves sees a pair that does not match and keeps what it had |
| D206 | **The panel reloads by file time, not by a signal.** No restart of the panel (and no dropped sessions) at a renewal; the check costs two `stat` calls per handshake |
| D207 | **The scrape does not check the name.** The collector reaches the panel at `127.0.0.1`, which a certificate for the host name never carries as the name asked for; the traffic does not leave the host. The token is still required |
| D453 | **Renewal through the installed command (v0.115.1).** Register `tls` in the installer dispatcher, command list and shell completion. The watchdog runs `dpistack tls renew` as root. The panel remains barred from certificate management. Exercise the installed command with fresh, expiring, missing and externally supplied certificates because the verbs test helper bypasses the installer dispatcher. |

### 18.78 Task 66: a certificate is mandatory (v0.61.0)

**Asked for on 2026-11-26:** "make a certificate mandatory during installation from now on, whether it is self-signed, from Cloudflare, Certbot or something else."

**What changed.** `PANEL_TLS` and `NGINX_TLS` lost `none`; both default to `selfsigned`, so a fresh install always serves HTTPS: the panel itself, or nginx with `ACCESS_MODE=nginx`. Which certificate is the owner's choice: `selfsigned` (made and renewed by dpistack, 18.77) or `existing` (`PANEL_CERT`/`PANEL_KEY`, `NGINX_CERT`/`NGINX_KEY`). A certificate from Cloudflare (an Origin CA certificate), Certbot or any other authority is `existing`; `dpistack tls import CERT KEY` is the safe way to bring it in: it checks that both files are PEM, that the key belongs to the certificate and that it has not ended, copies them to `etc/dpistack/tls/imported.crt` and `.key` (key 0640 for the group `dpistack`, key replaced first), prints the one `settings set` line that points the configuration at them, and, when it already does, reloads nginx (the panel reads a changed file by itself). For Certbot the renewal hook is `certbot renew --deploy-hook "dpistack tls import /etc/letsencrypt/live/NAME/fullchain.pem /etc/letsencrypt/live/NAME/privkey.pem"`; the live directory of Certbot is readable by root only, which is why the panel does not read it directly. Fixes found on the way: `NGINX_TLS=existing` ignored `NGINX_CERT` and `NGINX_KEY` and served the self-signed pair (it uses them now, one certificate for the three names); the panel in a container (`PANEL_RUNTIME=docker`) serves TLS, with the directory of a named certificate mounted read-only. The security screen has no plain-HTTP warning left, and `dpistack info`, the metrics scrape and the report of the metrics token say `https` for the panel (and for all three behind nginx).

**Upgrade.** A saved `none` becomes `selfsigned` (migration 0.61.0, in memory, with a notice), so the next apply starts the panel on HTTPS and the browser asks to trust the certificate once; the notice says how to bring a trusted one. ntopng and EveBox still answer plain HTTP on their own ports when they are not behind nginx: only the panel and nginx are covered by this task (their own TLS is a different, larger change).

| id | decision |
| --- | --- |
| D208 | **Mandatory means `none` is removed, not discouraged.** No switch to turn it off: the value does not exist, validation refuses it and a saved one is migrated. A flag would have become the default of every guide |
| D209 | **The default is `selfsigned`.** The installer cannot know a domain or an authority, and an install that stops to ask for a certificate cannot run unattended; the owner changes it with one setting or `tls import` |
| D210 | **One import verb for every authority.** Cloudflare, Certbot and a company CA all produce a PEM certificate and a key; checking them and copying them to a place the panel can read is the same work for each, and a deploy hook can call it |
| D211 | **Imported files are copies in the managed directory, not the originals.** The Certbot live directory is 0700 for root and the container mounts only `etc/dpistack`; a copy that the panel reads works in both, at the price of running the import again after each renewal (the hook does) |
| D212 | **Nothing else is made mandatory here.** ntopng and EveBox keep their own ports and protocols outside nginx; stating that in the notice is better than a half-done TLS for products dpistack does not build |

### 18.79 Task 67: Caddy instead of nginx (v0.62.0)

**Asked for on 2026-11-26:** "it should also be possible to use Caddy instead of nginx; if Caddy is selected, there is no need to choose a certificate."

**What changed.** `ACCESS_MODE=caddy` is the second reverse proxy. Everything that holds for `nginx` holds for it: the proxy takes the public ports (3000, 5636, 9800 by default), ntopng, EveBox and the panel move to `127.0.0.1:<port>+10000`, access is limited to `LAN_CIDR`, the firewall rules are those of `nginx`, the panel sees the real client address and is not given a certificate of its own, and the ports are not above 55535. Nothing is asked about a certificate: `NGINX_TLS`, `NGINX_CERT`, `NGINX_KEY`, `PANEL_TLS` and its files are not used and are not asked for. One optional key, `CADDY_DOMAIN`: empty, Caddy's own local CA signs a certificate for the names and IPv4 addresses of the host (`tls internal`; the root certificate is trusted once in the browser, and `dpistack tls show` prints its path and fingerprint); a domain, Caddy gets a public certificate for it from Let's Encrypt or ZeroSSL and renews it (ports 80 and 443 must reach the host for the challenge). `dpistack tls show` lists the certificate of Caddy; `tls renew` leaves it (Caddy renews), and `tls import` says that Caddy looks after the certificate.

**How it runs.** dpistack installs the package `caddy` of the system if there is none, writes `/etc/dpistack/Caddyfile` and `dpistack-caddy.service` (a transient user, a state directory of its own, only `CAP_NET_BIND_SERVICE`, `admin off`, `auto_https disable_redirects`, `skip_install_trust`), checks the rendered file with `caddy validate` before it replaces the live one, and restarts the service on a change. It never touches `/etc/caddy/Caddyfile` or the `caddy.service` of the host, except that the sample `caddy.service` that the package starts on port 80 is stopped and disabled when the host had no configured Caddy of its own. `uninstall` removes the unit, and with `--purge` the Caddyfile and the state directory (the keys of the local CA), never the package. X-Forwarded-For is set to the real client address and a header sent by a client is ignored, as it is with nginx; a request from outside `LAN_CIDR` gets 403.

**Tried for real, not only mocked.** The rendered file was run with Caddy 2.6.2 in front of a dummy backend: a request from the allowed network is proxied with `X-Forwarded-Proto: https` and the real client address, a client-sent X-Forwarded-For is ignored, another network gets 403, and the certificate is signed by "Caddy Local Authority" with the address in its subjectAltName. The tests run `caddy validate` on the rendered file when Caddy is installed (CI installs it).

| id | decision |
| --- | --- |
| D213 | **A new `ACCESS_MODE` value, not a switch inside `nginx`.** The mode already means "which proxy stands in front"; a second key would allow `ACCESS_MODE=nginx` with Caddy behind it. `access_proxied` (`lib/common.sh`) is the one question the rest of the code asks; the policy of the panel and of the firewall is still named `nginx` for both, in one place (`access_policy`), because it means "behind a proxy" |
| D214 | **Caddy runs as its own service, not through the system one.** The Caddyfile and `caddy.service` of the host belong to the administrator who may use Caddy for other sites; dpistack must not rewrite or restart them. The price is a second Caddy process |
| D215 | **A transient user and `admin off`.** The service needs nothing but a port below 1024 for the challenge; it has no admin endpoint to protect, and a change is a restart (a second of interruption), not a reload |
| D216 | **The local CA for names and IPv4 addresses listed at apply time.** The certificate is made for `localhost`, the host name and the addresses the host has when it is applied; a new address needs `dpistack reconfigure`. On-demand issuance for any name would follow address changes, but lets any client make Caddy sign a certificate |
| D217 | **`CADDY_DOMAIN` is the only choice.** A public certificate needs a name that points here; nothing else can be guessed. DNS-challenge providers (Cloudflare and others) need a Caddy built with the plugin and are not covered: the owner who wants them uses `ACCESS_MODE=nginx` with `NGINX_TLS=existing` or runs Caddy by hand |
| D218 | **No `existing` certificate for Caddy.** A mode in which "there is no need to choose a certificate" has no certificate files to point at; for a certificate from elsewhere nginx stays |
| D219 | **The package of the system, not the vendor repository.** The distribution package is a ready-made solution that needs no new apt source or key; it is older than the latest release (2.6 on Ubuntu 24.04), which is why only the directives that old versions have are used |

### 18.80 Task 65: two-factor sign-in (v0.63.0)

**What changed.** An account may have a second factor: a TOTP secret (RFC 6238, SHA-1, 6 digits, 30 seconds: what every authenticator app does) and ten recovery codes, kept in `users.json` as `"totp": {"secret", "enabled", "recovery": [sha256, ...]}`. For such an account `POST /api/login` with a right password gives no cookie but a ticket (`totp_required`); `POST /api/login/totp` with the ticket and a code, or a recovery code, gives the session. The ticket lives 5 minutes, is bound to the address it was given to, allows 5 wrong codes and is gone after one good one; the second step has its own counter (10 attempts in 5 minutes for an address) that a right password does not clear, so a stolen password does not give unlimited tries at the code. A code is good once: the newest time step that was accepted is remembered for each account and an older or equal step is refused (one step either side of now is allowed for a clock that is a little off). In Account a person sets it up (password, then a QR code and the secret, then the first code, which also proves that the app has it), sees the ten recovery codes once, and can turn it off or make new codes with the password and a code of the app (a recovery code is also good for turning it off). A manager with `users.manage` can reset it for an account (the way back for a lost phone); the sessions of that account end. Changing the factor of an account ends its other sessions. The Users table has a Two factor column, and `/api/users` says `two_factor` and never anything else of it. The panel changes `users.json` only through `dpistack users totp-set|totp-reset|totp-used`, like every other change; the secret and the hashes go on stdin. The panel allows `data:` images (`img-src 'self' data:`) for the QR code and for nothing else.

**Tested.** 15 Go tests in `internal/api/totp_test.go` (ticket, wrong codes, replay, address, expiry, counter, recovery codes, setup, enable, disable, new codes, manager reset, nothing secret in a list or on a command line), 8 in `internal/auth/totp_test.go` with the vectors of RFC 6238, 8 shell tests for the verbs in `tests/users.bats`, 6 JS tests in `panel/web/test/login.test.mjs`. The Go code of the panel is now built and tested here with Go 1.27 (the go.mod asks for 1.26; the toolchain and the two modules it needs came from conda-forge and GitHub because the sandbox reaches no module proxy), so a Go change no longer waits for CI to be compiled.

**Not done, on purpose.** There is no policy that makes it required, and no WebAuthn or hardware key. API tokens are separate credentials and are not asked for a code (they carry their own limited permissions). Whether an account has a second factor is learned only by someone who knows its password: the ticket is given after the password is right, and a wrong user or password gets the same answer as before.

| id | decision |
| --- | --- |
| D220 | **TOTP with `pquerna/otp`, not a home-made one.** The owner prefers ready-made solutions; the library does the codes, the key URI and the QR image, and is the usual one for Go. It brings `boombuler/barcode` (the QR code) and nothing else. Only the part that a library does not have, the replay memory and the recovery codes, is ours |
| D221 | **The secret is kept as it is, in `users.json`.** The panel must read it at every sign in; a hash would not do. The file is already root-owned 0640 for the panel and holds the password hashes; a leak of it now also gives the secrets, which is worse than hashes alone. The recovery codes are stored hashed (long and random, so SHA-256 is enough). Backups hold this file too: encrypt them (`BACKUP_AGE_RECIPIENT`) |
| D222 | **Everything goes through `dpistack users`.** The panel does not write `users.json` itself; a new factor is a new verb, with the secret on stdin so that it is not in the process list or the sudo log |
| D223 | **A ticket between the steps, no half session.** A cookie that means "the password was right" would be one forgotten check away from a full session; a ticket in memory cannot be used for anything but the second step |
| D224 | **A used code is remembered in memory only.** A restart forgets it, which leaves the last code usable for up to 90 seconds; writing `users.json` at every sign in is a worse trade |
| D225 | **Ten recovery codes of 10 characters (about 50 bits), shown once.** No ambiguous characters (0, 1, i, l, o), written `xxxxx-xxxxx`; each is good once and is taken out of the list by `users totp-used` before the session exists |
| D226 | **Opt-in for each account.** A policy that requires it needs a way to enrol before the first sign in and a decision on what happens to the accounts that have none; it is a separate task |
| D227 | **A manager can reset it, and that ends the sessions.** Without that a lost phone locks the person out for good; the root of the host always could (`users totp-reset`) |
| D228 | **`img-src 'self' data:`.** The QR code is made by the panel and sent as a `data:` image; the alternative, a route that serves PNGs, is more code for the same thing. Scripts, styles and everything else stay `'self'` |

### 18.81 Task 68: two-factor sign-in can be required (v0.64.0)

**The finding.** Task 65 left two-factor sign-in opt-in for each account (D226): a policy that requires it needs a way to enrol before the first session and a decision on the accounts that have none. Without it an owner who wants every account protected could only ask each person.

**What changed.** `PANEL_2FA_REQUIRED` (4.3, default `no`) reaches the panel as `-require-2fa` (the unit and the container). With it on: (1) `POST /api/login` with a right password for an account without a second factor gives no cookie but `{"totp_enrol_required": true, "ticket"}`; (2) `POST /api/login/totp/setup` with the ticket makes the secret, the otpauth URI and the QR code, as in Account, and stores nothing; (3) `POST /api/login/totp/enable` with the ticket and the first code stores the factor through `dpistack users totp-set` (secret on stdin), makes the ten recovery codes, ends the sign-in with a session and returns the codes once; (4) a session of an account that has no second factor (the factor was reset on the host after the sign-in) is deleted at its next request and the person signs in again, which asks them to set one up; (5) the person cannot turn it off (`POST /api/me/totp/disable` answers 409 and names the setting), while a manager (`POST /api/users/{name}/totp/reset`) and root (`users totp-reset`) still can; (6) `GET /api/me` says `two_factor_required` and Account hides Turn off. The sign-in page has the setup step (QR code, secret, first code) and then the recovery codes with Copy and "I have saved them". The enrolment ticket has the rules of the code ticket (5 minutes, bound to the address, 5 wrong codes) and the same attempt counter per address; it is a separate table, so an enrolment ticket is no second step and the reverse. Turning the key on or off restarts the panel through the usual apply, which also ends every session.

**Not done, on purpose.** API tokens are still not asked for a code (they cannot carry one); see the second pass below. A person with no way to run an authenticator app is locked out until the owner turns the key off. There is no grace period and no per-role policy.

**Tested.** 8 Go tests in `internal/api/totp_required_test.go` (the enrolment ticket, the whole flow with the secret on stdin and no plain recovery code on a command line, tickets that are not interchangeable, address and five wrong codes, routes without the policy, a session that ends after a reset on the host, turn off refused, manager reset allowed), 3 JS tests in `panel/web/test/login.test.mjs`, 5 shell tests in `tests/panel_2fa.bats` (flag off by default, on, back off, a bad value, the container).

| id | decision |
| --- | --- |
| D229 | **A key, not a button.** The owner decides for the whole panel and the choice must survive an update and a backup restore; `settings set` and the Settings screen already do that, and the panel gets it as a flag like `PANEL_TLS` |
| D230 | **Enrol at the sign-in, with a ticket.** A session that exists before the factor would be a half session (D223). The ticket, bound to the address and to the right password, can do nothing except set up the factor of that account |
| D231 | **The session of an account without a factor is invalid, not limited.** An allow-list of routes for such a session is one forgotten route away from a hole; a 401 sends the person to the one place where they can enrol. Cost: a root reset of a factor signs that person out at once, which is what a reset should do |
| D232 | **No turn-off for the person under the policy.** An attacker with a stolen session and password could otherwise remove the factor and keep the account. The way back is a manager or root |
| D233 | **The first code is the proof, as in Account.** Nothing is stored before the app has shown a right code, so a person who closes the page leaves the account as it was |
| D234 | **API tokens stay outside.** They are made by a signed-in person, shown once, can be read-only and expire; asking a script for a TOTP code is not possible. Ending the session of an account that has no factor does not revoke its tokens, and the Security screen shows them |

**18.81, second pass (v0.64.1).** The first pass left API tokens outside, so a token outlived a factor that was reset on the host. Now, with the policy on: a request with a Bearer token is refused with 401 (and the reason) while the owner of the token has no second factor, and works again once the owner has signed in and set one up; a new token may live at most 90 days (`POST /api/security/tokens` answers 400 above that; the root verb `tokens create` keeps its 1 to 365). With the policy off nothing changes. 2 Go tests in `internal/api/totp_required_test.go`.

| id | decision |
| --- | --- |
| D235 | **The token follows the factor of its owner, it is not revoked.** The owner is read on every request already (a disabled owner stops a token at once); the same check covers a reset. A revoked token would have to be made again by hand after the owner sets the factor up, which punishes the right person for the reset |
| D236 | **90 days under the policy.** A token cannot answer a code, so its lifetime is what limits a leak; the owner who asked for a second factor everywhere asked for shorter exposure too. The root verb is not capped: it is the owner of the host acting on purpose |

### 18.82 Task 69: the policy can cover only the privileged accounts (v0.65.0)

**The finding.** `PANEL_2FA_REQUIRED=yes` (18.81) is all or nothing. A panel with many read-only viewers (people who only watch the dashboard) cannot ask them for an authenticator app, but its administrators should have one.

**What changed.** `PANEL_2FA_REQUIRED` takes `yes` (every account, as before), `privileged` or `no`. An account is privileged when it holds any permission beyond viewing, acknowledging events, running the tests and reading the audit log (`auth.User.Privileged`): the presets operator and admin, and a custom account with such a permission. Every rule of 18.81 is now decided per account by `server.requires2FA(user)`: the enrolment ticket at sign-in, the invalid session without a factor, the refused turn-off, `two_factor_required` in `/api/me`, the token of an owner without a factor and the 90 day limit of a new token (the account that makes it). The panel flag `-require-2fa` takes `yes`, `privileged` or `no`; the bare flag still means `yes`, so a unit written by v0.64 works with the new binary. The unit written by the installer now says `-require-2fa=yes` or `-require-2fa=privileged`, and nothing when the key is `no`.

**Not done, on purpose.** An account whose role changes to a privileged one while it is signed in and has no factor loses its session at its next request (the session check reads the account every time) and is asked to set one up at the next sign-in. There is no grace period.

**Tested.** 1 Go test of the permission rule in `internal/auth`, 2 Go tests of the policy in `internal/api/totp_required_test.go`, 1 test of the flag in `cmd/panel/main_test.go`, 2 shell tests in `tests/panel_2fa.bats`.

| id | decision |
| --- | --- |
| D237 | **The value is called `privileged`, not `admins`.** The operator preset and custom accounts can change the system too; a name that said admin would leave them out in the reader's mind |
| D238 | **Privileged is defined by what is left out.** Looking, acknowledging events, running the tests and reading the audit log change nothing on the host; every other permission, including one added to the catalog later, counts. A new permission is thus covered by default, which is the safe side |
| D239 | **A bool flag that also takes a value.** An old unit with a bare `-require-2fa` has to keep working with the new binary during an update, so the flag keeps `IsBoolFlag` and reads the bare form as `yes` |

### 18.83 Task 70: the security check names the accounts without a second factor (v0.66.0)

**The finding.** After 18.81 and 18.82 an owner can require a second factor, but nothing told them which accounts still sign in with a password alone, or that the settings do not ask for one. The Users table shows it per account; the security check, which is where an owner looks for what to fix, was silent.

**What changed.** `security check` has a seventh item, `two-factor`, between `stale-users` and `rules-files` (the Security screen shows the list as it comes, so it shows it too). It is `na` when the panel is off or there are no accounts. With `PANEL_2FA_REQUIRED=no` it is a warning that names the accounts that may change the system and have no second factor, with the fix `dpistack settings set PANEL_2FA_REQUIRED=privileged`; it is ok when there are none. With `privileged` or `yes` it is ok, and says which accounts will set one up at their next sign in. "May change the system" is the rule of 18.82, worked out in the shell from the same presets (`users_presets`) and, for a custom account, from its own permissions. Disabled accounts are left out. The check reads `users.json` and the settings only, as the other items do.

**Tested.** 4 shell tests in `tests/panel_security.bats` (the accounts named and the read-only ones not, a custom account with a permission beyond looking, the policy on, an account that has a factor), and the test of the item list and the count now say seven.

| id | decision |
| --- | --- |
| D240 | **A warning for the privileged accounts only, and only while the policy is off.** A viewer with a password alone is a choice an owner may make; an administrator with one is what the check is for. With the policy on, the accounts without a factor are not a finding: the panel itself asks them at the next sign in, and a warning that cannot be fixed by anything but waiting would teach the owner to ignore the list |

### 18.84 Decision: no native HTTPS for ntopng and EveBox (D241, v0.66.0, no code)

**The question.** In `ACCESS_MODE=lan` the components listen on the local network over plain HTTP on their own ports (the `access-mode` and `default-ports` items of the security check say so). ntopng and EveBox both have a switch for HTTPS of their own. Should the installer turn it on, with the certificate that the panel already uses?

| id | decision |
| --- | --- |
| D241 | **No. The way to HTTPS for the components is `ACCESS_MODE=nginx` or `caddy`, which exist.** In those modes the components listen on 127.0.0.1 and the proxy serves them over TLS with a certificate made here or imported (`NGINX_TLS`, `dpistack tls import`), so there is already a ready-made solution and a second one, inside each component, would be a new place where a certificate has to be made, renewed, readable by two more service accounts and rotated on a restart of each service. The two components also want the certificate in different shapes (ntopng a single PEM with key and chain, EveBox separate files and its own flag names), and none of that can be proved here without the real programs: the tests of this project use stand ins for them. `lan` stays what it is, a mode for a network one trusts, and the security check keeps naming it with the fix `ACCESS_MODE=localhost` or `ACCESS_MODE=nginx`. Revisit if a component stops working behind a proxy (a path prefix or a websocket that the proxy cannot carry) |

### 18.85 Task 71: the HTTPS notice (v0.67.0)

**The request.** A pop-up that recommends HTTPS, over a slightly blurred page, closed only by an "I understand" button that works after three seconds and shows the countdown; shown each time the dashboard page is loaded again, and not shown when HTTPS is already in use.

**What changed.** `panel/web/modules/httpsnotice.js`, a `<dialog id="https-notice">` in `index.html`, a few rules in `app.css` and one call in `app.js`, made when the dashboard is shown after the sign in. The dialog is opened with `showModal()` (the page behind it cannot be used and the focus stays in it); its backdrop is `blur(5px)`. It is shown when the protocol of the page is not `https:`, once for each load of the page. The button starts disabled with the text `I understand (3)` and counts down; it works only when three seconds have passed since the dialog opened, and then closes it for good. The `cancel` event (Escape) is refused. The text says that the password and the session travel unencrypted and that the panel should be opened at an address that starts with `https://`, or TLS turned on in the proxy in front of it.

**Why it will rarely show.** Since v0.61.0 the panel serves HTTPS only, so a page reaches the browser over HTTP only through something in front of the panel that answers over HTTP. The notice is judged by the address the browser sees, which is what matters to the person reading it; there is no setting for it.

**Tested.** 10 tests in `panel/web/test/httpsnotice.test.mjs` (the protocol rule, the label, over https nothing, the opening state, the early click, late timers, a click without a tick, Escape, reopening, once per page), and a real browser: `scripts/ui-check/check.mjs` opens the panel over plain http, so it checks that the notice appears with its button off and a countdown and a blurred backdrop, survives Escape pressed four times, works no earlier than three seconds after it opened, closes with the button and appears again after a reload, before it takes the screenshots (the first is kept as `https-notice.png`).

| id | decision |
| --- | --- |
| D242 | **The condition is the protocol of the page, not a setting.** "HTTPS is already selected" is what the browser shows in the address; the panel has no switch for it (D-notes of 18.76 and v0.61.0 made TLS compulsory), and a setting that turned a security notice off would be one more place to forget |
| D243 | **Once for each load of the page, not for each sign in.** A reload shows it again, as asked; a second sign in in the same page (the session ended) does not, because the person has just read it |
| D244 | **A native modal dialog.** `showModal()` gives the blurred backdrop, the blocked page and the focus trap without code of our own, and the build info dialog is the same element. Escape (`cancel`) is refused, and when a browser closes it anyway (Chromium closes a dialog on repeated Escape whatever `cancel` says) the change of its `open` attribute is seen in the same turn and the dialog is opened again before anything is painted; the `close` event, which came more than 300 ms late in the real browser, is the second way |
| D245 | **The three seconds are read from the clock, not counted in ticks.** A page that was busy runs its late timers one after the other; counting ticks let the button work after less than a second in the real browser. The label and the state of the button come from the time left, and the click itself is refused until the deadline, with or without a tick |
| D246 | **The screenshot job drives the notice.** It opens the panel over plain http, so the notice would cover every screen; the script uses it first, which also gives the one test in a real browser. It asks for a minimum of three seconds and no maximum, because a headless browser without a GPU stalled for about 12 seconds after a reload |

### 18.86 Review pass: users.json is written by one process at a time (v0.67.1)

**The finding.** Every verb of `dpistack users` reads users.json whole, edits it and writes it whole, and nothing made two of them wait for each other (the lock of the installer covers config files only). The panel starts one process per call and does not queue them. So two sign-ins with the same recovery code both found the code in the file before either removed it, and both got a session: a recovery code was good more than once. With a real test (eight `users totp-used` at once with the same hash) all eight succeeded in three runs out of three. The same gap loses a change when a sign-in that used a recovery code and an edit of an account by a manager run together.

**What changed.** `users_lock` in `lib/ctl.sh` takes an exclusive `flock` on its own file, `var/lock/dpistack-users.lock`, waiting up to 30 seconds. `cmd_users` takes it, in a subshell so that it is released when the verb ends, for every subcommand except `list`; `users_set_admin_hash` (`panel-passwd` and the installer) takes it the same way. The comment on the recovery alphabet in `panel/internal/auth/totp.go` said the bias was under 3%; the first 8 of 31 symbols come up 9 times in 256 against 8, which costs about 0.02 bit of the 50 bit code. Only the comment changed.

**Tested.** `tests/users.bats`: a recovery code used by eight processes at once is accepted once and leaves one hash in the file (failed before the lock, passes after it). The rest of `users.bats`, `ctl_basic.bats` and `lock.bats` pass; `go test ./...` of the panel passes.

| id | decision |
| --- | --- |
| D247 | **A lock of its own, not the installer's.** The installer holds its lock for the whole of an install, which takes minutes; a sign-in with a recovery code must not wait for that or fail after 30 seconds. users.json has its own writers only, so a separate file is enough |
| D248 | **The lock is taken in the shell that does the work, not in the panel.** The panel is not the only writer (`dpistack users` from a terminal, the installer), so the guard has to be where the file is written; a mutex in the panel would leave those open |

### 18.87 Task 72: a grace period for the second factor policy (v0.68.0)

**The gap.** With `PANEL_2FA_REQUIRED` on, an account without a second factor gets no session before it sets one up, so turning the policy on takes effect for everyone at the next sign in. The owner approved the contract gap (the key `PANEL_2FA_GRACE_DAYS`, a minor version) and left open where the days are counted from.

**What it does.** `PANEL_2FA_GRACE_DAYS` (int, `0` to `90`, default `0`). An account the policy covers and that has no second factor signs in with its password alone until that many days after its `created` date. `GET /api/me` then carries `two_factor_grace_until` (UTC, RFC 3339) and the Account screen says the date. When the date passes the session ends and the next sign in asks for a second factor as before. An account that has set one up is unaffected; `0` is the strict policy of 18.81. The flag `-2fa-grace-days N` reaches the panel only while the policy is on, so with it off the unit file does not change. In the security check the `two-factor` row is `warn` while the grace is on and an account has no factor, and says so, instead of promising that the account will set one up at its next sign in.

**Tested.** `panel/internal/api/totp_grace_test.go` (a password alone gives a session in the window, the date in `/api/me`, the end of the window, an account without a date, `0`, an account the policy does not cover); `tests/panel_2fa.bats` and `tests/panel_security.bats` (the flag in the unit, the range, the container, the warn row); `login.test.mjs` (the text). `go test ./...`, the JS tests, the generators `--check` and the example config check pass.

| id | decision |
| --- | --- |
| D249 | **The window is counted from the creation date of the account.** The alternative, from the day the policy was turned on, needs a stored date: a new field in the users file or a state file, and a new `dpistack` verb for the panel to set it, which is more contract than the owner approved. The price is that an account older than the grace has none, so the key helps with new accounts and with accounts created while it is set. To roll the policy out to existing accounts use `PANEL_2FA_REQUIRED=privileged` first, or ask people to set up a factor before turning it on. The owner called the choice open (the project is in beta); if a stored date is wanted later it is a new task with its own gap |
| D250 | **No creation date, no grace.** An account whose `created` is empty or not RFC 3339 gets none: an account that cannot be dated is treated strictly rather than open for ever |
| D251 | **One test in one place.** `mustSetUp2FA` (policy covers it, no factor, grace over) is the only check at the three places that refuse a session or an API token; the places that block turning the factor off or shorten a token still ask `requires2FA`, because during the grace period the policy still covers the account |

### 18.88 A screen-by-screen review of the panel (v0.68.1)

**How.** The panel was run in headless Chromium against the real output of `dpistack settings list` and screenshots of every screen were looked at. No new key, route or file format.

**Found and fixed.**
1. `scripts/ui-check/settings.json`, the settings the CI browser check is given, held 86 of the 120 keys: the 34 newer ones (the second factor, TLS, backups, history, alert notifications, capture tuning) were never drawn in CI. The fixture is now the real output, `tests/ui_check_fixture.bats` fails when it differs from the schema in either direction, `check.mjs` opens every category with the advanced settings on and fails on a key without an input or a description or one that is in no category, and visits all 19 screens (it visited 15; History, Audit, Security and Account were missing, and a test now checks that every screen of the menu is in the list).
2. The Account screen was wider than a phone (578 px in 390): a grid item is as wide as its widest content, and the users table made the column wider instead of scrolling in its box. `#view-account > * { min-width: 0; }`. The extended check found it.
3. The Configs screen had a text box and Roll back only, although the panel already served the saved versions of every file. The button Saved versions lists them (time, lines, size); Compare shows the lines that differ from the editor (`-` only in the saved version, `+` only in the editor, three lines of context); Put in the editor loads one without saving it. `configs-model.js` holds the line diff (a pair over 16 million line pairs is not compared). Tested against the real `config-history` in a sandbox root.
4. With the advanced settings off, the categories Rules and Test checks (only advanced keys) were missing from the list, so a new user could not find them. A category with only advanced keys is listed with how many are hidden, and says so when opened.

| id | decision |
| --- | --- |
| D252 | **The fixture is generated, and a test keeps it honest.** A hand-kept copy of the schema drifted by 34 keys; a bats test that compares it with `settings list --json` fails the first time a key is added without regenerating it, which is cheaper than a second list to remember |
| D253 | **The comparison is made in the browser, not by a new route.** The two texts are already there (the editor and `GET /api/config/{name}/history/{id}`), so a route would only add contract |
| D254 | **Not changed on purpose:** the Russian guide has no Configs row, so only the English one was extended; the certificates screen and `diagnose` need new routes and are the next task (the contract gap in this conversation was approved) |

### 18.89 Task 73: "Why?" for a part that does not run (v0.69.0)

**The gap.** `dpistack diagnose` says why a part is stopped or failed (state, exit status, the last lines of its log, and for EveBox what its start depends on), but the panel had no way to ask it: Components showed a red card and nothing else.

**What it does.** `GET /api/diagnose/{id}` (permission `view`, the same as the logs, which show the same lines) returns `{id, text}`. The id must look like a component name (`componentID`) or the request is refused before ctl is called; a name ctl does not know is ctl's own refusal (400). A card of a part that is enabled and is `failed` or `inactive` has a button **Why?** that shows the text under the card; **Hide the reason** takes it away. The text is kept across the 10-second refresh and dropped when the part runs again. A part that is not installed, or was switched off, has no button: it is not a fault.

**Tested.** `panel/internal/api/diagnose_test.go` (the reason, a running part, a bad id with no ctl call, no session), `components.test.mjs`, and in a browser against the panel: the button appears only on `watch` and `rules`, the text appears, survives a refresh and hides.

| id | decision |
| --- | --- |
| D255 | **The same permission as the logs.** `diagnose` prints the state and the last log lines, nothing the Logs screen does not already show to a viewer |
| D256 | **The text is shown as ctl wrote it, in a block, not parsed.** It is a few lines for a person; a parser would only break when the words of ctl change |
| D257 | **Certificates are not in this task, and the reason matters.** `dpistack tls` answers `not for the panel` to the panel on purpose (even `tls show`): a private key and a service restart are not things the panel is allowed to do for a browser. The contract gap approved for the certificates screen assumed routes that this rule forbids, so it was not built; see the question to the owner at the end of this task |

### 18.90 Task 74: a new design, a new Overview, a new sign-in page, a code editor (v0.70.0)

**The gap.** The owner looked at screenshots of every screen and was not happy: the panel showed little data, little colour, and felt unfinished. The asks: all of the suggestions made after the review (more data on the monitoring screens, colour that means something, a calmer look), the system metrics below the main ones or behind a button, the skill `heydamir/unslop` used for the panel, a code editor for the configs instead of a blank text box, a better sign-in, and "as comprehensive as possible while remaining simple to administer".

**What it does.**
- **Design.** `app.css` is rewritten around a graphite ramp, one accent and the colours of state, severity and chart series (9.1). The glass, blur, glows, gradient logo, coloured sidebar groups and the drifting background (`fx.js`) are gone.
- **Overview.** New markup and `overview.js`: number cards, "Needs attention", a stacked chart of traffic by application (`stackedChart`, `stackLayers` in `charts.js`), a ranking of applications, the busiest devices, the latest alerts with category, path and age (`alertsOf` now keeps the signature, category, addresses, port, protocol, application and action), components and checks. The system metrics (host gauges, interfaces, packets) are behind the button "System metrics". The data comes from `/api/eve?type=flow&limit=500` (the newest 500 flows) through `overview-traffic.js`; `connections()` takes the application from nDPI (`ndpi.app_protocol`) before `app_proto`.
- **Sign-in.** A page of two parts: what the panel is and the capture chain on the left, the form on the right. All ids and the two factor, recovery and enrolment steps are unchanged.
- **Configs.** CodeMirror 6 with line numbers, folding, search, colouring for YAML, Suricata rules (`modules` of `scripts/codemirror/entry.js`) and `KEY=value` files, a status bar (saved or not, lines, cursor), a sentence about each file, the lines a failed check names marked in the editor and listed under it (`marksFrom`), and a side by side comparison with a saved version. When the editor cannot load, the textarea works as before.
- **Browser check.** `scripts/ui-check` takes the sign-in page, loads sample config files, checks that the editor loads under the real CSP, colours each file type and says "Saved" before an edit, and fails on any CSP violation. `UI_FULL=1` takes whole pages and `UI_SYSTEM=1` opens the folded metrics. The fixture of events is now 190 events over an hour.

**Tested.** `overview-traffic.test.mjs` (buckets, Other, the empty case, shares, stacking), `design.test.mjs` (the new tokens, no blur but the HTTPS notice, no uppercase, no gradient between hues, no glow, no `fx.js`), `configs.test.mjs` (`fileInfo`, `marksFrom`), the existing suites, and the browser check against the real panel: 19 screens at 390, 768 and 1440 px, every setting drawn, the editor under the CSP.

| id | decision |
| --- | --- |
| D258 | **The direction before the code, following `unslop`: calm, exact, an instrument panel.** Colour carries meaning (severity, state, the series of the chart); the sidebar, cards and buttons are one graphite ramp and one accent. This is the reply to "more colour": the colour is on the data, not on the chrome |
| D259 | **The system metrics are folded behind a button, closed by default, the choice kept in `localStorage`.** The owner allowed "below the main ones or behind a button"; a person who runs a traffic tool looks at traffic first. The packet charts that need `stats` events live in the same fold |
| D260 | **The traffic chart is built in the browser from the newest 500 flow events.** No new route and no new store. The caption says how many flows and which time span it covers, so nobody reads it as a day of traffic. A real history by application needs a store on the server, which is a separate task |
| D261 | **The application of a flow is the nDPI name when there is one, else Suricata's `app_proto`.** nDPI is the point of the product and names far more applications than the Suricata parsers |
| D262 | **CodeMirror runs in a shadow root.** The CSP is `default-src 'self'` and has no `unsafe-inline`; in the page CodeMirror adds a `<style>` element, which the browser blocks (the browser check caught it). In a shadow root it uses a constructable stylesheet, which the policy allows, and the shadow root links `app.css` so the tokens apply. The CSP was not loosened |
| D263 | **CodeMirror 6 is vendored as one built file, with its build in `scripts/codemirror`.** Ready made over writing an editor (the owner's rule); the panel serves it as it is and fetches nothing at run time. The licence text is in `THIRD_PARTY.md` |
| D264 | **The sign-in page keeps every id and step of the old one.** Only the layout and the style changed, so the two factor, recovery and enrolment code and its tests are untouched |
| D265 | **The HTTPS notice keeps its blurred backdrop.** The owner asked for it in task 71; the rule "no blur" of the new design has this one named exception, and the browser check tests it |
| D266 | **The drifting background is removed with its file.** A moving field behind a tool that people read for long periods costs attention and CPU for nothing |

Not in this task: a redesign of the Alerts, Events, Traffic, Network, Metrics and Components screens beyond the new tokens (planned next), the data for the Alert Center in the browser fixture, and a stored traffic history.

### 18.91 Task 75: the monitoring screens read by severity and size (v0.71.0)

**The gap.** After task 74 the Overview and the editor had the new look, but Events was a list of identical lines, Traffic was a table of numbers and comma separated words, and Metrics put the panel's own CPU and memory in the same grid as the traffic charts. The owner had asked for the system metrics to be secondary.

**What it does.**
- **Events.** An alert row has an edge and a word (high, medium, low) in the colour of its severity, the same colours as the Overview (9.1). Other event types are unchanged.
- **Traffic.** Devices: a thin bar under Sent and under Received, scaled to the largest row, and the applications as tags (the first three and a count of the rest).
- **Metrics.** Packets, drops, the size of `eve.json` and the free space of the log disk come first; the panel's own CPU and memory are in a closed fold, "The panel itself: CPU and memory" (`layout()` in `metrics.js`). The Overview still draws the packet and drop charts through the same `seriesCard`.
- **History.** An answer without dates (an empty history) no longer prints "undefined to undefined".
- **Browser check.** The editor check waits for the colouring (CodeMirror colours text in time slices) instead of a fixed delay; it had failed once in about five runs.

**Tested.** `history.test.mjs` (the empty answer), the existing suites, the browser check at three widths.

| id | decision |
| --- | --- |
| D267 | **A severity is shown by an edge and a word, never by colour alone.** A person who cannot tell red from amber still reads "high" and "medium" |
| D268 | **The bar under a byte count compares the rows of the table on screen, not an absolute scale.** It answers "which device is the biggest here", which is the question a table of devices is for; the number under it is the exact value |
| D269 | **The panel's own charts are folded, not removed.** They are the first thing to look at when the panel itself is slow, so they stay one click away and the fold is a native `<details>` that needs no state |
| D270 | **Waiting for a condition beats a longer sleep in the browser check.** A longer fixed delay only makes the flake rarer and the check slower every time |

Not in this task: the Alert Center (it needs data in the browser fixture first), Network sparklines, Components, Rules and IPS beyond the new tokens, a stored traffic history.

### 18.92 Task 76: the Alert Center by severity, the phone width (v0.72.0)

**The gap.** Looking at the screens at 390 px after task 75: the traffic chart on the Overview was drawn at 640 units wide and shrunk to a phone, so its text was too small to read; the Events time wrapped in the middle of a number; a `Warning` badge in the Alert Center wrapped onto two lines. The Alert Center had no data in the browser fixture, so it was never drawn with rows in CI.

**What it does.** An Alert Center row has an edge in the colour of its severity (critical red, warning amber, info grey), the same as Events and the Overview. `.badge` does not wrap. The stacked chart takes its drawing width from the screen (300 to 640 units). The time column of Events wraps at its space. The browser fixture has a list of five alerts and two decisions (`alerts-list.sample.json`, `alerts-history.sample.json`), so the Alert Center is drawn with data in CI.

**Tested.** The browser check at 390, 768 and 1440 px with the new fixture; the existing suites.

| id | decision |
| --- | --- |
| D271 | **The width of a chart is the width of the screen, not a constant.** A drawing scaled down to a third of its size also shrinks its text to a third; it is better to draw fewer units than to shrink them. The chart is redrawn at each poll, so a resized window catches up at the next one |
| D272 | **The fixture carries the data of every screen that has rows.** A screen that CI only ever draws empty can break with data and nobody sees it; this was the Alert Center |

Not in this task: Network sparklines (the interface counters have no history to draw), Components, Rules, IPS and Logs beyond the tokens, a stored traffic history.

### 18.93 Task 77: a way out from each warning, Network by size and state (v0.73.0)

**The gap.** "Needs attention" told the person what was wrong and left them to find the screen that fixes it, which is the opposite of "simple to administer". The interface table on Network was plain text: an interface that was down looked like one that was up, and drops were a bare zero or a bare number.

**What it does.** `warningLink()` in `overview.js` maps each kind of warning to a link: a failed or stopped part goes to Components ("Why?"), no capture interface goes to Components ("Set up capture"), dropped packets go to Network ("Interfaces"), a full disk goes to Settings ("Log settings"); a warning it does not know gets no link. On Network the state is a dot (up green, down grey, anything else amber), the received and sent counts have a bar scaled to the largest interface, and a drop or error count above zero is red. `ifaceRows()` also returns the raw byte counts.

**Tested.** `warningLink` for every kind and for an unknown text (`overview-traffic.test.mjs`); the existing suites; the browser check at three widths.

| id | decision |
| --- | --- |
| D273 | **A warning links to a screen, it does not act.** Restarting a part or editing a setting stays a deliberate click on the screen that explains it (the "Why?" of task 73); a button on the Overview that changes the system would make the first screen the most dangerous one |
| D274 | **An unknown warning has no link, not a guess.** A link that goes to the wrong screen teaches people to ignore the links; the mapping grows when a new warning is added |

Not in this task: Components, Rules, IPS and Logs beyond the tokens, a stored traffic history, the sparklines for interfaces (the counters have no history to draw).

### 18.94 Task 78: the review of the admin screens (v0.74.0)

**The gap.** After tasks 74 to 77 the monitoring screens were reviewed one by one; the admin screens (Components, Logs, Backups, Settings, Account) were only restyled by the new tokens. Looking at them showed: the Logs screen was a grey block in which an error and an info line looked the same; the category list of Settings was ragged (the name, the count and "+N advanced" were three flex items spread over the row); the Account screen had three accent buttons side by side; three old colours (`#6ba0ff`, `#c8d6f5`, `#fff`) were still in `app.css` outside the tokens; and in the browser fixture three screens drew an error or `{}` (Backups, the mode card of Components, Logs), so CI never saw them with data.

**What it does.**
- **Logs.** `logLevel()` marks a line as an error (`<Error>`, `ERROR`, `FATAL`, `failed`) or a warning (`<Warning>`, `WARN`) and the line is drawn in red or amber; "0 rules failed" is not an error. Following a live tail keeps the colouring.
- **Settings.** A category button is a name on the left and a group (count, advanced, changed) on the right.
- **Buttons.** A `submit` button is neutral; the accent is for `button.primary` (Save and apply) and the sign-in button. A screen has at most one accent action.
- **Colours.** The three leftover colours are tokens (`--text`, `--text-2`, and `color-mix` of `--accent` for the hover); the white of the QR code stays, a QR code needs it.
- **Fixture.** `mode status` returns an IDS state, `backup list` three archives and `logs` nine Suricata lines of every level.

**Tested.** `logs.test.mjs` (every kind of line, the "0 failed" case), the existing suites, the browser check at three widths with the new fixture.

| id | decision |
| --- | --- |
| D275 | **A screen has one accent action.** If every form button is bright, none of them is the main one; a neutral button is still a button, and the person who needs the main action finds the single bright one |
| D276 | **Log lines are classified by the words the components use, not by a parser per component.** Suricata marks its levels in angle brackets, the others say ERROR or WARN; a wrong guess costs a colour, not data, and the text is always there unchanged |
| D277 | **When a screen shows an error in the browser fixture, the fixture is wrong, not the screen, unless the error is the screen's to handle.** The three errors were the stub answering `{}` to a command that returns a list |

Not in this task: Rules, IPS, History, Audit and Security still draw their empty states in the fixture (their commands return richer data than the stub gives), Network sparklines, a stored traffic history.

### 18.95 Task 79: IPS and History with data (v0.75.0)

**The gap.** IPS, History, Rules, Audit and Security were drawn empty in the browser fixture, so they were never looked at with content. With data, two things showed: the IPS counters were a two column table with a very wide empty middle, and the times of the latest blocked events were raw `2026-12-02T08:41:12+0000` strings; the alerts of a History period gave the severity as a bare number.

**What it does.** The IPS counters are four number cards (accepted, blocked, rejected, replaced packets). `whenText()` shows the time of a blocked event as a date and time in the reader's form, and leaves a text that is not a time as it came. The History alerts table says high, medium or low (an unknown number stays a number). The fixture has an IPS status (`ips-status.sample.json`: counters, three blocked events, readiness), a daily report and a list of known devices, and the mode of the fixture is IPS so Components and IPS agree.

**Tested.** `whenText`, the severity words of `alertRows` (and the old expectation that pinned the bare number, changed on purpose), the existing suites, the browser check at three widths.

| id | decision |
| --- | --- |
| D278 | **A group of four numbers is cards, not a table.** A table is for rows that are compared across several columns; a counter has one value, and four cards are read at a glance |
| D279 | **A time is shown in the form of the reader, a text that is not a time is shown as it is.** The log keeps its own form for scripts; the screen is for a person |

Not in this task: Rules, Audit and Security still draw their empty states in the fixture, Network sparklines, a stored traffic history.

### 18.96 Task 80: Rules, Audit and Security with data, the sign-in steps, interface history and a stored traffic history (v0.76.0)

**The gap.** Rules, Audit and Security were still drawn empty in the browser fixture; the sign-in page had a clean left half with nothing to look at and its two factor, recovery and enrolment steps had never been looked at in the layout; the Network table had no history; the Overview chart covered only the newest 500 flows; the config editor's line marks were tested on sample text and not on the messages Suricata prints; ntopng.conf got the generic shell colouring; a warning from the watchdog got no link on the Overview.

**What it does.**

*With data.* The fixture has rule statistics and an update history, a rule search and its categories, a security check with every level, and an audit log, so the three screens are read with content. This showed: rule counts were left aligned without separators, the note "not downloaded yet" was glued to the name of a source, a failed update looked like a good one; the audit table was squeezed to a few characters a column on a phone; the sticky header took about 250 px of a phone screen. Counts are right aligned with thousands separators, the note sits under the name, a failed update is a red badge, the audit table keeps its short columns on one line and scrolls in its box, the result of an audit entry is a badge, and the header scrolls away with the page at 640 px and below. The browser check asserts the audit and rules tables (rows shown, no cell squeezed under 44 px, numbers right aligned, a result badge).

*Sign-in.* The left half has a small chart "Traffic by application", marked "Example only": the page is shown before sign in, so it holds no real data. The check shows the two factor, enrolment and recovery steps at 1440 and 390 px and fails when one is wider than the screen. The heading names the step (Sign in, Two factor sign in, Set up two factor, Save your recovery codes), the confirm button of the recovery codes is the accent button, the QR code sits on a centred white frame.

*Overview links.* Warnings that come from the watchdog now carry the id of their check, and `WATCH_LINKS` says where each is dealt with (`null` is a decision: a pending migration is run from the command line and no screen does it). A test fails for a check in the watchdog list that has no entry.

*Config editor.* The source of Suricata (`conf-yaml-loader.c`, `detect-engine-loader.c`) was read for the messages. The two YAML messages, "Failed to parse configuration file at line N" and "Include fields cannot be a mapping: line N", print the line libyaml counts from 0, so the mark is on line N+1; rule file errors and "... on line N" are counted from 1 and stay as they are. ntopng.conf has its own mode (flag as key, `=`, number, address, comment); the check asserts that `--redis` is coloured as a key.

*Interface history.* `internal/ifhist` samples the byte counters of every interface (30 s, 120 points, in memory) and `GET /api/system/interfaces/history` gives the rates. The Network table has a "Recent rate" column with a sparkline of received and sent on one scale and the rate now. The history starts when the panel starts; an interface with fewer than two points says "collecting".

*Traffic history.* `internal/apphist` adds the bytes of each flow event to a bucket of 5 minutes under the application nDPI named (else the application layer protocol, else Other), keeps 7 days, and saves to `traffic.json` every 5 minutes and on stop (where the file is: D288). `GET /api/traffic/history?range=1h|6h|24h|7d` gives the five biggest applications and the rest as Other (7d in steps of one hour, the others in steps of 5 minutes). The Overview chart reads it, has a period choice (1 hour, 6 hours, 24 hours, 7 days, Newest flows), says since when it has counted, and the ranking next to it is taken from the same history. With no stored traffic in the period the chart shows the newest flows as before.

**Tested.** `ifhist` (rates, a counter that went down, capacity, an interface seen the first time), `apphist` (choice of application, grouping, old and future flows, the bound on applications, each event once, save and load, a file that is not a history), both routes (session needed, ranges, off switch), `marksFrom` with the messages of Suricata, `historyByName`, `rateText`, `fromHistory`, `WATCH_LINKS`, the browser check at three widths with the new assertions (tables, sparkline drawn for an interface, history used by the Overview, the period buttons switching, ntopng colouring, the sign-in steps).

| id | decision |
| --- | --- |
| D280 | **The sign-in preview is a fixed example and says so.** The page is open to anyone, so it never shows data of the host |
| D281 | **The heading of the sign-in page follows the step that shows**, watched through the `hidden` attribute, because the steps are shown and hidden in several places |
| D282 | **A watchdog warning is linked by the id of its check, not by its words.** A sentence can change; the id cannot, and a test names the checks with no link |
| D283 | **A Suricata YAML error line is moved by one.** The loader prints libyaml's zero based line; the editor counts from one |
| D284 | **Replaced by D298 (v0.79.0).** The interface history was in memory only: a sparkline is a glance, not a record; the long record is the metrics history |
| D285 | **A flow is counted in the bucket of the time it ended.** Suricata writes the event at the end of a flow; spreading its bytes over its life would invent a shape the data does not have. Totals are right, one long flow shows as a step |
| D286 | **Replaced by D288 (v0.77.0).** The history file was to be next to `metrics.json`, found from it; the panel owns that one file and not its directory, so it could not create the temporary file of a save |
| D287 | **The server gives five applications and Other**, the number of colours the chart has for applications; a sixth would repeat a colour |

Not in this task: a history of the interface counters that survives a restart of the panel (D284), and a share of traffic by device in the stored history (the history keeps the application only).

### 18.97 Task 81: the traffic history in a directory of the panel, warnings by kind, config marks checked against real Suricata output (v0.77.0)

**The gap.** Looking at what task 80 left open turned up one defect in task 80 itself. The traffic history (18.96) was saved through a temporary file and a rename next to `metrics.json`. On a real install the state directory is root's and the panel user owns only `metrics.json` (the panel step hands over that one file), so the panel could not create the temporary file: the history worked in memory and every save failed with a line in the log. The tests of task 80 ran in a directory the test user owned, so they could not show it; it was found by reading what the panel step hands over. v0.76.0 was released with it. Besides that: a warning of the Overview that the screen builds from its own data was still linked by its words, and the marks of the config editor had been written from the source of Suricata, never checked against its output.

**What it does.**

*The directory.* The panel step makes `/var/lib/dpistack/traffic` (0750, owned by the panel user, like the audit directory) and the unit names the file with `-traffic-file /var/lib/dpistack/traffic/traffic.json` whenever `EVE_FILE=yes`; without eve.json there is nothing to count and no option. The panel no longer finds the file from the metrics file. An existing history is kept by a repeated install. The state directory itself stays root's. `uninstall` removes the state directory whole, so the history goes with it; backups do not hold it (D291).

*Warnings by kind.* Every warning of the Overview is made through one function that looks its kind up in `WARNING_KINDS` (tone and link) and throws for a kind that is not there. The watchdog checks are kinds too (`watch.<check id>`). A test reads the source for the kinds it builds and fails for one without an entry, and for an entry that nothing builds. A check of the watchdog that is in the table and is critical reads red. The browser check asserts that every warning of the fixture has a link.

*Config marks.* Suricata 7.0.3 was installed from the Ubuntu archive and run with `suricata -T` on a YAML file broken at line 40 and on a rule file with a signature without a `sid` at line 3; the output is in the tests as captured. It confirmed D283: the YAML error prints line 39 for line 40 of the editor, the rule error prints line 3 for line 3. It also showed a gap: the message of a rule error names its file, and the editor drew it on the same line number of whatever file was open. `marksFrom` now takes the name of the file in the editor and draws a mark only for a message that names that file or names none (D290). EveBox's file is YAML and has the YAML mode already; ntopng has its own (task 80).

**Tested.** The bats tests of the panel step (the directory, its owner and mode, a kept history, the option in the unit, no option without eve.json), the tests of `marksFrom` with the captured output, the test of the kinds, the browser check; `shfmt` and `shellcheck` run from the same versions as the CI.

| id | decision |
| --- | --- |
| D288 | **The traffic history has a directory of its own, owned by the panel user (0750),** and the unit names the file. The panel owns `metrics.json` and not the state directory, so a save that makes a temporary file and renames it needs a directory it owns; the audit log has the same arrangement for the same reason. Replaces D286 |
| D289 | **A warning of the Overview is made only for a kind that is in `WARNING_KINDS`.** The table holds the tone and the link; `null` for a link is a decision. A kind without an entry throws, and a test names it, so it is found in the tests and not on a screen |
| D290 | **A mark of the config editor is drawn only for the file the message is about.** A message that names another file gives none; a message that names none is about the file being checked |
| D291 | **`traffic.json` is not in the backups,** like `metrics.json`: it is derived from eve.json and fills again |

Not in this task: an interface history that survives a restart of the panel (D284), a share by device in the stored history, and checking `suricata -T` of the version the installer builds (8.0.8): the output above is from 7.0.3, the version of the Ubuntu package.

### 18.98 Task 82: the stored traffic history by device (v0.78.0)

**The gap.** The stored history of 18.96 kept the application only. The question "which device is it" had an answer only for the newest 500 flows in memory.

**What it does.** `internal/apphist` also adds each flow to a device bucket: for each end of the flow that is a local address, the bytes that end sent and received, under the application. A device is a private, link local or loopback address, the rule of `isLocal` on the Traffic screen; the panel does not read HOME_NET. A flow between two local addresses counts for both, each with its own direction, so the sum over devices is not the sum over applications (a flow to the internet counts once in the first and once in the second, a flow inside the network twice in the first and once in the second). Device buckets are 15 minutes and kept 7 days, in the same `traffic.json`, which is now version 2; a version 1 file is read as it is and its devices start empty.

`GET /api/traffic/history` takes `by=device` (the five busiest devices and the rest as "Other devices") or `device=ADDR` (the applications of one device, ADDR a local address), with the same ranges. The points are never finer than 15 minutes, so 1 hour shows 4 points and 7 days points of an hour. Both together, an unknown `by`, or an address that is not local get a 400.

On the Overview the chart has two buttons, Applications and Devices. In the list of devices a name opens the applications of that device ("Traffic of 10.0.0.7 by application"), and "All devices" goes back. The buttons hide with Newest flows, which has no stored devices, and stay when a choice has nothing stored so the way back is there.

The fixture of the browser check had its timestamps moved to "yesterday" in task 80. A fixed day slides out of the 24 hour window during the day, and the check failed in the afternoon of the same day it passed in the morning. `run.sh` now moves every timestamp by the same amount so that the newest event is one hour old, with `jq`, keeping the order and the gaps.

**Tested.** In `apphist`: the rule for a local address, the addresses taken from the event, both directions of a flow between two devices and none for an outside address, the steps of the device queries and what is refused, the devices beyond the top, the bound and that no byte is lost to it, save and load of version 2, a version 1 file, old device buckets dropped on load. The API: by device, of one device, and each refusal. The browser check clicks through Devices, a device, All devices and Applications and asserts the legend each time (addresses for devices, names for applications), and that the buttons hide with Newest flows.

| id | decision |
| --- | --- |
| D292 | **Device buckets are 15 minutes, application buckets stay 5.** A device list has many more series than an application list; the coarser bucket keeps the file small enough to rewrite every 5 minutes |
| D293 | **A device is a local address by the rule of the Traffic screen, both ends of a flow counted.** The two screens must agree on what a device is; the cost is that device totals and application totals are not the same number, and the screen says that a flow between two devices counts for both |
| D294 | **A device bucket holds at most 256 (device, application) pairs;** a new pair beyond it is added under "Other devices". A scan of the network cannot make the file grow without a limit, and no byte is lost to the bound |
| D295 | **`traffic.json` is version 2 and a version 1 file is still read.** An upgrade keeps the history it had |
| D296 | **A device opens its applications from the list, and the chart has no per device and per application view at once.** One axis at a time keeps the chart readable with five series |
| D297 | **The fixture of the browser check is placed relative to now.** A fixed day or a fixed hour makes the check depend on when it runs |

Not in this task: an interface history that survives a restart of the panel (D284), a hostname or a label for a device (the history has the address only), and checking `suricata -T` of the version the installer builds (8.0.8).

### 18.99 Task 83: the interface history across restarts, a stop that waits for every save (v0.79.0)

**The gap.** The sparklines of the Network screen (18.96) started empty after every restart of the panel and took a few minutes to fill. Reading how the panel stops showed a second defect, in the history of 18.96 and 18.98: shutdown waited for the metrics collector and for nothing else. The traffic history is saved every 5 minutes and once more when the panel stops, but that last save ran in a goroutine that nothing waited for, so a stop could end the process before it was written, and a restart lost up to 5 minutes of history. It did not show in the tests: the save is fast and the process lingers while the web server shuts down. It was found by reading, not by a failure.

**What it does.**

*Interface history.* `interfaces.json` is saved next to `traffic.json`, in the directory of the panel user (D288), every 5 minutes and when the panel stops, and read when it starts. The points of the last hour come back; the time the panel was down is put in as one empty point for each missed step, so the sparkline keeps the shape of time instead of joining the two sides. The first reading after a start has nothing to subtract and gives no rate, as before. A file of another version or another step, a file that cannot be read, and a point that goes back in time are not used.

*A stop waits.* The collector, the interface history and the traffic history run as workers of one wait group, and both ways out of `main` (a stop, and a server that ended) wait for all of them.

*The unit.* `-traffic-file` is now always in the unit. It was only there with `EVE_FILE=yes`, because only the traffic history needed it; the interface history does not need eve.json, and without the option an install with `EVE_FILE=no` would lose its sparklines at every restart. The panel counts flows only when it has an event file, so with `EVE_FILE=no` the option only places the interface history.

**Tested.** `ifhist`: the points come back over the file with their gaps (a counter that went down stays a gap), the downtime is empty points and the times keep their distance, points older than the capacity are dropped, a file of another step or version or one that is not a history is not used and is said, a point that goes back in time is not trusted, nothing is written without a file or without a new point. The panel step (bats): the unit names the file with and without eve.json. By hand, with the built panel as an unprivileged user in a state directory that is root's: both files are written when it is stopped, and after a restart the first points are still there with the downtime between them.

| id | decision |
| --- | --- |
| D298 | **The interface history is saved and read again.** It still holds one hour; the file only carries it over a restart. Replaces D284 |
| D299 | **The time the panel was down is empty points, not nothing.** A history that closes the gap would draw an hour with a hole in it as a short, smooth one |
| D300 | **The panel waits for every worker when it stops.** A save that runs in a goroutine nobody waits for is lost when the process ends first |
| D301 | **`-traffic-file` is always in the unit.** The interface history is saved in its directory whether or not there is an event file |

Not in this task: a name or label for a device (the history has the address only), and checking `suricata -T` of the version the installer builds (8.0.8).

### 18.100 Task 84: a Russian interface with a language switch (done, v0.80.0)

*Revised in task 89 (18.105): the globe no longer flips the language on a click; it opens a menu of languages.*

**The gap.** The panel was English only, and i18n was on the out-of-scope list (section 1, rule 13). The owner asked for the whole interface in Russian, with the globe icon of the panel switching the language.

**What was built.**

1. `panel/web/modules/i18n.js` and `panel/web/i18n/ru.json`. The globe button of the top bar (`#translate-btn`, which used to say that translation was not available) and a second one on the sign-in page switch between English and Russian; the code of the language that is on (EN or RU) sits beside the globe. The choice is kept in `localStorage` (`dpistack.lang`); a first visit takes the language of the browser (`ru*` gives Russian, anything else English). `<html lang>` and the title of the page follow the choice, and the page is painted before the first screen is shown.
2. The translation happens where a text meets the page: text nodes, the attributes `aria-label`, `title`, `placeholder` and `alt`, the title of the page, and the messages of `confirm()` and `alert()`. A `MutationObserver` translates what the screens draw later, and switching back restores the English text exactly. A text with no entry is shown as it is. A write of text that is already there is skipped: the browser counts it as a change and the observer would call itself without end (found by the browser check, and a test counts the writes of the stand in for the page). Not translated by design: the content of `<code>`, `<pre>`, `<textarea>`, the code editor and anything marked `data-no-i18n`.
3. The dictionary has `strings` (the English text as the key) and `patterns` (a text with holes such as `{n}`, with the forms one, few, many and other for Russian numbers, picked by `Intl.PluralRules`). A hole that holds words is translated on its own, so `Add interface "eth1"? Suricata will be restarted.` needs one pattern. A text in several lines is translated line by line; a line joined with ` · ` is translated part by part, and one joined with `, ` only when every part has an entry.
4. About 1,080 texts and 185 patterns: `index.html`, every module, the sign-in steps, dialogs, tooltips, the explanations of every setting (taken from `scripts/config-hints.ru`, which the CLI already used), and the errors that the API sends (`writeError` in `panel/internal/api`).
5. Dates and numbers: `dateLocale()` and `numberLocale()` give `ru-RU` in Russian and `en-GB` and `en-US` in English; every `toLocale...("en-GB")` of the modules was changed to them.
6. Texts that were made with `+` out of pieces were rewritten as one template literal each, because a piece cannot be translated; an English plural (`flow` and `flows`) became two whole texts or a pattern. The English text, and the 329 tests of the pure logic, did not change.
7. The check is the test `panel/web/test/i18n.test.mjs` in the stage that runs `node --test`: the engine (language, plural forms, holes, lines, joins), the rules of the dictionary (no empty text, the same holes in both languages, all four plural forms), **every text found in `index.html` and in the scripts has a Russian text** (`test/i18n-scan.mjs` reads them, `i18n/ignore.json` lists the names and values that are not text), no text is made with `+`, every `writeError` text of the API has a Russian one, and a stand in for the page (the switch and back, `<code>`, `data-no-i18n`, the title, `confirm`). A negative case: a text with no entry fails the test and is named in its message.
8. `scripts/ui-check/check.mjs` presses the globe after the English pass and visits every screen in Russian at every width: no sideways scroll, no heading or button left in English, the choice kept, and a screenshot of each (`ru-<screen>-<width>.png`).
9. Docs: `docs/dashboard.md` and `.ru.md` (Language), the README in both languages, AGENTS.md rule 8 and CONTRIBUTING.md (a new text goes into `ru.json` in the same change).

**Shown as the program wrote them.** The Russian text covers what the panel writes. These come from programs and stay as they are: log lines, the output of the checks and of `dpistack` commands (the apply log, the update plan), the details that the watchdog reports in the checks list, the descriptions of Suricata rules and the text of an alert, and an error that a program returns inside an answer. The command line, the installer and the logs stay English (section 13).

**Decisions.**

| id | decision |
| --- | --- |
| D302 | **Revised.** An own translation over one dictionary, plurals and formats from `Intl`; `Intl` is the ready-made part. **The English text is the key and the translation is done at the page**, not by `t("id")` calls in the modules: the modules and their 329 tests return English text, and rewriting about 10,000 lines and every test to ids would have changed what is already checked and tested. A library such as i18next would add a vendored file and a build step for two languages. The cost is that a text must be one whole piece (D314) |
| D303 | The language is kept in the browser, not on the server: the sign-in page needs it before anyone is known. Task 86 may add a per-user copy |
| D304 | "English only" is replaced for the panel interface and for nothing else (section 13) |
| D313 | **The check is a test in the `node --test` stage, not a new script.** It needs no browser and runs with the other tests of the interface; the browser pass of `ui-check` covers the layout in Russian |
| D314 | **A text of the panel is never made with `+`.** A template literal is one text that can have an entry; a plural is two whole texts or a pattern. The test fails for a piece |
| D315 | **Server and program text is not translated** (the list above): its words are not known in advance, and a wrong translation of a check detail would hide what the program said |
| D316 | **Dates and numbers follow the language** (`ru-RU`), through one place (`dateLocale`, `numberLocale`) |

Not in this task: a third language, and a translation of the texts in the list "shown as the program wrote them".

### 18.101 Task 85: a new design, Material Design 3 and liquid glass (done, v0.81.0)

*Revised in task 90 (18.106): the theme button no longer goes round the three themes on a click; it opens a menu of them.*

**The gap.** The owner asked for a more modern look: animations, blur, a liquid glass style and Material Design 3. Earlier decisions had made the panel dark only (D65, D120), without blur (D258), without pills (D35) and without a moving background (D266); the new rules below replace the first three and keep the last one in force for ambient motion.

**What was built.**

1. **Colours.** `scripts/theme/gen-theme.mjs` (`npm ci` and `npm run build` in `scripts/theme`, development only) writes `panel/web/theme.css` from one seed colour (`#0097a7`) with the official `@material/material-color-utilities` (Apache-2.0): the MD3 roles `--md-*` for a light and a dark scheme, the tokens of `app.css` mapped on them, the colours of meaning (state, severity, chart series) chosen per theme, and the glass tokens. The output is committed; no colour library runs in the browser. `app.css` has no colour of its own except the white behind a QR code (a test).
2. **Three themes.** System (the first), light and dark. The switch is a button with the icon of the theme in the top bar and on the sign-in page (`modules/theme.js`); `data-theme` on `<html>` is the choice and is kept in `localStorage` (`dpistack.theme`). `theme-init.js` is a classic script in the head that applies the saved choice before the first paint (the content security policy allows scripts of the own origin only), so the page does not flash. The colour of the browser's bar follows the surface.
3. **Liquid glass.** The top bar, the sidebar, dialogs, menus and the backdrop of dialogs have a translucent fill, `backdrop-filter: blur() saturate()` and a light edge; the page has a soft static glow behind it, so there is something to blur. It is added under `@supports (backdrop-filter)`; under `prefers-reduced-transparency` every glass surface is solid. A card in a list is not glass.
4. **Material Design 3.** The shape scale (`--r-xs` to `--r-xl`, `--r-full`), elevation levels, state layers (hover, pressed), pill buttons and chips, a navigation item that is on with the secondary container for its indicator, dialogs with the large radius.
5. **Motion.** MD3 easing and duration tokens; a dialog and its backdrop come in; a change of screen cross fades through the View Transitions API (`startViewTransition` in `showView`) where the browser has it. Nothing moves on its own: the live dot no longer pulses (the loading shimmer stays, it shows that something is loading). Under `prefers-reduced-motion` every animation and transition is off.
6. **Tests.** `test/theme.test.mjs`: the contrast of every text pair of both themes is at least 4.5:1, every mark and control edge 3:1, text on the glass over each surface 4.5:1, both themes define the same tokens, the theme module (order, labels, saved choice, no storage, the early script). `test/design.test.mjs` was changed for the new rules: colours only in `theme.css`, glass only on the named surfaces and under `@supports`, reduced transparency and reduced motion, no loop but the loading shimmer. `test/topbar.test.mjs` no longer says "dark by design". `scripts/ui-check/check.mjs` goes through every screen in light and in dark at 1440 and 390 px (no sideways scroll, the top bar and the sidebar blur, the choice is kept, the third click removes `data-theme`) and takes a few screenshots of each.
7. **Texts.** The three labels of the switch are whole texts in `ru.json`; the check of task 84 covers them.

**Decisions.**

| id | decision |
| --- | --- |
| D305 | **Revised.** MD3 as tokens and own CSS, not `@material/web`: the official components are Lit modules, large, and in maintenance mode; the panel has a content security policy and no build step. The palette is generated with `@material/material-color-utilities` at development time, so the browser loads one CSS file. **This replaces D65 and D120 (dark only)** |
| D307 | **Revised.** D266 stays in force for ambient motion: nothing loops or drifts. A motion is the answer to a click or a change of state |
| D317 | **Replaces D35 for buttons and chips: they are pills.** MD3 asks for the full radius; the heading stays a solid colour and nothing has a gradient between hues |
| D318 | **Glass is a short list of surfaces, and a test names it.** A blur costs paint time, so it is for what sits above scrolling content only; a card in a long list stays solid. This replaces the "no blur" rule of D258 and keeps the blur of the HTTPS notice (D265) |
| D319 | **The browser check paints without the glass, except in the theme pass.** Without a graphics card a blurred sidebar and top bar made each screenshot about 1.5 s slower and the check would not fit in its 15 minutes; a constructable style sheet (the policy lets it through) switches the blur and the glow off for the passes that look at content and layout, and the theme pass removes it and looks at the glass in both themes |
| D320 | **The system's theme is the default.** A person who never touches the switch gets the light or dark setting of the computer; the choice is per browser, as the language is (D303) |

Not in this task: a high contrast theme, colours from the wallpaper (dynamic colour), a theme per user kept on the server (task 86 may add it).

### 18.102 Task 86: multi-user panel, the gaps of task 34 (done, v0.87.0)

**The gap.** The out-of-scope line said "a multi-user panel", but the panel already has accounts: `users.json`, the roles viewer, analyst, operator and admin, per-permission checks, API tokens with scopes, a second factor (tasks 34, 65, 68, 69) and the Users screen. What a team still lacks is listed below as candidates. The first step of the task is an audit that confirms for each one whether it exists; only a missing one is built.

**Candidates.**

1. A list of sessions per account, with the device and the last use, and a button to end one or all of them; an admin can end the sessions of another user.
2. Who did it: the user shown on the acknowledge, snooze and assign of an alert, on a rule or exception change and on a backup, in the Alert Center and the Audit screen.
3. Assigning an alert to a user in the Alert Center, and a filter "mine".
4. A person changes their own password in the panel (the old password asked) and sees their own role and permissions.
5. A lockout after repeated wrong passwords, per account and per address, shown on the Users screen and in the audit.
6. Per-user preferences kept on the server (language, theme, first screen), which follow the account to another browser.
7. Safe concurrent edits: two admins editing the same file or setting get a clear conflict, not a silent overwrite.

**Audit (2026-12-08, against v0.83.0).**

| # | candidate | result |
| --- | --- | --- |
| 1 | sessions per account | exists for one's own sessions (`GET /api/security/sessions`, end one, end the others, with the address and the client); an administrator could list every account's sessions with `?all=1` but not end one. **Built:** `DELETE /api/security/sessions/{handle}?all=1` for users managers, the audit line names whose session ended |
| 2 | who did it | exists: `AlertsAct` receives the user name, the state file keeps `by`, the history and the audit log name the user on every change, and the Alert Center shows it under the state. Nothing to build |
| 3 | assigning an alert, filter "mine" | missing (the verbs of `alerts-state.json` had no owner field). **Built in v0.86.0**, see below |
| 4 | own password and own role | exists: `POST /api/me/password` asks the current password and ends the sessions; `GET /api/me` gives role and permissions. **Gap found:** the current password could be guessed without limit by whoever held a session; it now counts toward the lock of the account |
| 5 | lock after wrong passwords | only an address limiter existed (5 in 5 minutes) and a replay guard for second-factor codes. **Built:** a lock per account name, see below |
| 6 | preferences on the server | missing (theme, language and the system block lived in `localStorage` only). **Built in v0.87.0**, see below |
| 7 | safe concurrent edits | missing: `PUT /api/config/{name}` took no base version. **Built in v0.85.0**, see below |

**Built in v0.84.0.** `auth.Lockout` counts wrong passwords and wrong second-factor codes (sign-in, the second step, the first code of a forced set-up, and the current password in Account) per account name. `accountFailMax` is 10 inside `accountLockWindow` of 15 minutes; while locked, `POST /api/login` answers 429 with `Retry-After` even to the right password, and a failure during the lock is not counted, so a stream of guesses cannot keep an account shut. A completed sign-in clears the count. `GET /api/users` gives `locked_until` and `POST /api/users/{name}/unlock` (permission `users.manage`, 409 when the account is not locked, audited as `user=NAME unlocked`) clears it; the Users table shows a "locked" mark and an Unlock button. Tests: `internal/auth/lockout_test.go` and `internal/api/lockout_test.go` (the lock from many addresses and its end, the count cleared by a right sign-in, a made-up name answered like a real one, unlock and its refusals, the password check in Account, ending another account's session); the per-address test of the second factor now expects the account's lock after ten wrong codes.

**Built in v0.85.0 (candidate 7).** `GET /api/config/{name}` answers with `version` (the first 8 bytes of the SHA-256 of the text, in hex) and the same value as `ETag`. `PUT /api/config/{name}` with `If-Match` compares it with the file as it is now and, when they differ, answers 409 with `current_version` and writes nothing. A save without `If-Match` works as before, so tokens and scripts are not broken; a check (`/check`) saves nothing and ignores the header. A successful save returns the new `version`, read back after the write. Saves are serialised by one mutex in the panel, so of several saves against one version exactly one wins. The Configs screen keeps the version it loaded and, on a 409, asks whether to load the new version (the edits are lost unless the user cancels and copies them); the local.rules editor of Rules sends it the same way and its Reload button loads the new file. Tests: `internal/api/config_conflict_test.go` (a stale save is refused and changes nothing, a save after reload works, no `If-Match` and the weak or unquoted form, eight concurrent saves with one winner) and the source checks in `configs.test.mjs` and `rules2-page.test.mjs`.

**Built in v0.86.0 (candidate 3).** `alerts-state.json` gets a second map, `assign`: `{"<key>": {"to","by","at","note"}}`, apart from the decisions, so an alert can be assigned before anything is decided about it and a decision does not clear it. New verbs: `alerts assign <key> --to NAME [--note T] [--by NAME]` and `alerts unassign <key>`; `alerts list --assignee NAME|none`; every alert of the list has `assignee`, `assigned_by` and `assigned_at` (null when nobody). The history records `assign` with `to`. An assignment is dropped on the next change once its alert is neither listed now nor younger than 30 days, like a decision. The API: `POST /api/alert-center` with `{"action":"assign","key":..,"to":"user"|"me"}` or `"unassign"` (the permission of `ack`; `to` must be an enabled panel user, 404 otherwise, and is refused on any other action), and `GET /api/alert-center?assignee=mine|none|NAME`, where `mine` is the user who asks. The Alert Center shows "Assigned to NAME" under the alert, offers Assign to me, Take over (for another user's alert) and Unassign, and has a filter: anyone, mine, unassigned. Tests: five cases in `tests/alerts.bats`, `internal/api/alertassign_test.go` and the model tests in `alertcenter.test.mjs`.

**Built in v0.87.0 (candidate 6).** `internal/prefs` keeps, per user, three settings and nothing else: `theme` (light, dark, system), `lang` (en, ru) and `system_box` (0, 1, whether the system block of Overview is open). The file is `prefs/prefs.json` in the state directory, written through a temporary file and a rename; a missing or damaged file starts empty, keys and values the code does not know are dropped on load, and a write that fails leaves memory as it was. `GET /api/me/prefs` and `PUT /api/me/prefs` (a session, not a token; only the keys sent change, `""` removes one, an unknown key or value is 400) serve it; deleting a user forgets theirs. The host step makes the `prefs` directory the panel user's (0750, as for the traffic history), the unit gets `-prefs-file`, and an existing file is kept. In the browser `modules/prefs.js` asks once after each sign-in, before the first screen (it waits at most 2.5 seconds), and `plan` in `prefs-model.js` decides: the server wins where it has a different value, and a value only this browser stored is sent up, but a default the browser never stored is not. Each later change of the theme menu, the language menu or the system block is sent, and the sync stops at the sign-in page. `localStorage` stays the first source, so the page is painted before anyone is signed in. Tests: `internal/prefs/prefs_test.go`, `internal/api/prefs_test.go`, `web/test/prefs.test.mjs` and two cases in `tests/panel_step.bats`.

**Acceptance criteria.** Every built candidate has a test of the success path and of the refusal path, a command in `dpistack users` where it is an account matter (the CLI and the panel keep the same settings), an entry in the audit, and text in both languages.

**Decision taken now.**

| id | decision |
| --- | --- |
| D308 | **No external identity provider in this task.** An own SSO stays out of scope; for company sign-in the panel is put behind `nginx` or `caddy` with an authenticating proxy, which section 5 already allows |
| D329 | **The lock is per account name and counts names that do not exist.** The address limiter stops one source, not a guess spread over many; counting only real accounts would let the answer tell a real name from a made-up one. The table of names is capped at 2048 |
| D330 | **A locked account refuses the right password, and failures during the lock are not counted.** Accepting the right password would leave the guess open; counting during the lock would let anyone keep a known account shut for ever. The cost is that anyone who knows a name can lock it for 15 minutes; a manager unlocks it at once, and root can restart the panel |
| D331 | **The count is in the memory of the panel.** A restart clears it, like the address limiter, and nothing is written to `users.json` for a failed sign-in |
| D332 | **A version is a hash of the text, sent as `If-Match`, not a counter or a time.** It needs nothing stored, survives a restart and also changes when the file is edited by hand on the host; a modification time would miss two saves in one second |
| D333 | **`If-Match` is optional.** The panel's screens always send it; a token or a script that does not keeps the old last-write-wins behaviour, because refusing it would break existing automation. The answer to a refused save is 409, not 412, to stay with the other conflicts of the API |
| D334 | **The comparison and the write are serialised by a mutex in the panel, not by a lock in ctl.** It covers the panel's users, which is what task 86 is about; a change made by hand on the host between the comparison and the write is not covered, and the next save then sees the new version |
| D335 | **Assignment is stored apart from the decision, in its own map.** Who looks after an alert is not what was decided about it: it can be set on a new alert, and ack, snooze, resolve and reopen leave it as it is. A `new` alert with an owner would otherwise need a fake decision |
| D336 | **Anyone who may acknowledge may assign, to any enabled user, and take an alert over from another.** A separate permission for assigning would be one more role to explain for a feature that moves no data and is audited with the name of who did it; the history shows every hand-over |
| D337 | **`mine` is resolved by the panel from the session, and the verb only knows names.** The verb stays free of the panel's idea of "me", so `dpistack alerts list --assignee an` works the same from a shell; the panel refuses names that are not users of the panel only when assigning, not when filtering, so the alerts of a removed user can still be listed |
| D338 | **Only three settings, with a fixed list of values, for any signed-in user.** A viewer keeps their own theme too, so the two routes use plain `authed` and are on the allowed list of `TestNoRouteIsWithoutAPermission`. A free key and value would make the file a place for anything the page wants to keep, and a screen of another version could fill it; an unknown pair is refused, and one that is no longer known is dropped on load |
| D339 | **The server wins, but only where the browser has a stored choice that differs; a default is never uploaded.** Otherwise the first browser to sign in after the update would write its guess of the language over the choice of a user who made it elsewhere. A choice made in this browser before the update is sent once, when the server has none |
| D340 | **`localStorage` stays, the server is a second copy.** The theme and the language must be on before the first paint, which is before anyone is known; and a server that cannot be reached or a page that cannot write the file must cost nothing. A failed save is silent |
| D341 | **A directory of its own and no part in a backup.** The panel saves through a temporary file and a rename, which needs a directory it owns, as for the traffic history; the settings are looks that a user sets again in a click, and a backup that carries them would restore a theme over a newer choice |

### 18.103 Task 87: GeoIP (done, v0.93.0)

**The gap.** D197 left GeoIP out because it could not be shown working without a real sensor. The owner now asks for it. The reason stays true for one part: the lookup in the panel can be proved with a test database; the keyword `geoip` in Suricata rules depends on how Suricata was built and is reported, not assumed.

**Acceptance criteria.**

1. `GEOIP=off|on` (default `on`), a source for each of the three databases (`GEOIP_COUNTRY_SOURCE`, `GEOIP_CITY_SOURCE`, `GEOIP_ASN_SOURCE`: `dbip`, `open`, `maxmind`, `custom`, `off`; default `dbip`), `GEOIP_CUSTOM_URLS` (a database of one's own), `GEOIP_MAXMIND_KEY` (a secret, only for `maxmind`) and `GEOIP_DIR`. Every key is in the menu, the panel Settings and the generated docs, and the CLI and the panel behave the same. The defaults need nothing entered.
2. `dpistack geoip status|update`: downloads the country, city and ASN databases in the `.mmdb` format into `GEOIP_DIR`, checks them, and replaces the old ones in one rename. The databases are downloaded by themselves at install and reconfigure when they are missing, and a systemd timer renews them (`GEOIP_UPDATE`, `GEOIP_UPDATE_CALENDAR`, with a randomized delay); the user enters nothing. A failed download keeps the old database and is said in the watchdog.
3. The panel looks addresses up locally (`github.com/oschwald/maxminddb-golang`, a ready-made reader) and shows country, city and the autonomous system next to an address in Events, the Alert Center, Traffic, Network and History, plus a "top countries" list in History. Private and reserved addresses show as local. No address leaves the host: the database is downloaded, no address is sent anywhere.
4. ntopng gets the same files under the names it looks for (`GeoLite2-City.mmdb`, `GeoLite2-ASN.mmdb`), and Suricata gets `geoip-database` where `suricata --build-info` reports GeoIP support. The source build adds `libmaxminddb`; `dpistack status` says whether the installed Suricata supports the `geoip` keyword.
5. DB-IP Lite is licensed CC BY 4.0, so the attribution "IP Geolocation by DB-IP" with a link is in the panel and in the docs.
6. The tests use a small database written by the ready-made `mmdbwriter` library; a missing, old or corrupt database must not break a screen (the columns stay empty and the Settings screen says why).

**Decisions taken now.**

| id | decision |
| --- | --- |
| D309 | **DB-IP Lite is the default, MaxMind GeoLite2 is the option.** DB-IP needs no account and no key, which keeps the install unattended; GeoLite2 needs a licence key and is for owners who already have one. Both files use the same format, so one reader serves both |
| D310 | **Replaces D197 for GeoIP.** The blocklists part of D197 stands: IP and domain lists are `suricata-update` sources |
| D342 | **A verb reads the GeoIP keys from the files, not from a loaded configuration.** The verbs of `dpistack` do not load the whole configuration (the panel calls them too); `geoip_conf` reads the one key from `dpistack.conf` and the secret one from `secrets.conf`, as `backup_conf` does |
| D343 | **`GEOIP_DIR=auto` is `/var/lib/dpistack/geoip`, and a path is taken under the installer's root.** A fixed default in the schema would break the tests that run under a temporary root, and `auto` is the word the other path-like keys use |
| D344 | **A set of databases is a directory and a symlink, not three files moved one by one.** Three renames cannot be one step, and a reader that opened `city.mmdb` between two of them would see a city file of one month and a country file of another. One symlink rename is atomic. The cost is the disk for two sets for the moment of the switch |
| D345 | **A file is accepted when the gzip is whole and the MaxMind DB marker is in its last 128 KiB.** It catches a cut download and an error page without a reader in the shell; the panel opens the files with the real reader in slice 3, and a file it cannot open leaves the columns empty |
| D346 | **The MaxMind permalink with `license_key` is used, and the URL goes to curl on its standard input.** The newer endpoint wants an account number as well as a key; the criteria name only the key. Passing the URL through `-K -` keeps the key out of `ps` |
| D347 | **GeoIP is a card on the existing Components screen, not a new menu.** It is a component with a source, an age and an update, like the ones that screen already lists; a menu of one item would be one more place to look, and the settings are already in the group `components` |
| D348 | **A source for each kind, not one provider for all three.** The best free city database (DB-IP) and the best free ASN database (IPtoASN, public domain, daily) are different projects; one key for the provider would force the user to take all three from one place. The old single `GEOIP_PROVIDER` of the first draft (never released) is gone |
| D349 | **No key is needed by default, and a key is asked for only by `maxmind`.** `dbip` and `open` are keyless, so a user who changes nothing gets working databases that renew themselves. The two sources chosen are the ones whose terms allow a host to fetch them without an account: DB-IP Lite (CC BY 4.0, with attribution) and IPtoASN (public domain). GeoLite2 stays available for those who have a key |
| D350 | **A file is unpacked by what it is, not by its name.** The first two bytes say gzip, and a gzip that lists members is an archive; a custom address may end in anything (`/download?id=3`). A short non-archive gzip is read by tar as an empty archive, so an archive is a listing with at least one member |
| D351 | **The age limits of `geoip.age` are fixed, 45 and 90 days.** The sources renew monthly (DB-IP) or daily (IPtoASN), so a database 45 days old has missed a whole month; two more keys to tune that would be two more things to explain, and the check is `na` when the user has turned the renewal off |
| D352 | **`geoip_conf` prefers the loaded configuration and falls back to the files.** The installer has the effective values (flags included) in memory before they are written; a verb run by hand or by the timer has not loaded them, and reads the file, as the other verbs do |
| D353 | **The first download is part of the install, but its failure is not.** A database is a nice-to-have, and an install on a host that is offline for the moment should not fail for it; the timer, which is `Persistent`, runs at the next boot or on the next calendar time, and the watchdog says so if nothing arrives |
| D354 | **The reader is `maxminddb-golang` v1, and the test databases are written by a small generator of our own.** v1 is on GitHub under its own name and brings no new version of any other module; v2 and `mmdbwriter` need `golang.org/x/sys` v0.50 and a vanity import that a build here cannot verify. The generator (`geoiptest`, about 150 lines) writes the few value types of the GeoLite2 layout, and the reader opens its files and the real IPtoASN files alike |
| D355 | **The lookup is a read of a local file and no address leaves the host.** An online lookup service would be simpler to build and would tell a third party every address the panel sees; that is the opposite of what a monitor on a private network is for. The cost is the disk for the databases and their renewal, which the timer does |
| D356 | **The server sends a country code and the screen names it.** The databases carry names in a few languages at most and the open ones none; `Intl.DisplayNames` names every country in the language of the user, and a browser that does not know a code shows the code |
| D357 | **Two levels of the setting: the administrator's default `GEOIP_SHOW` and the choice of each user.** A host owner may want the panel to show nothing of the sort to anyone by default (the addresses of visitors can be personal data), and a user may want more or less; the user's own choice wins, and the default applies until they make one. The mode is a preference like the theme, so it follows the user to another browser |
| D358 | **The lookup is asked for what is on the screen, in one request, once per address.** The Overview shows at most six remote addresses and six alerts; the cache lives as long as the page, and the databases change monthly, so there is no reason to ask again. A failure is silent and the addresses show without the extra line |
| D359 | **The Databases card is a card of its own, not a component of `status`.** It reads `GET /api/geoip` and sits at the top of the side column of Components. Putting `geoip` in `COMPONENTS` would change the `status` and `health` JSON, the Go contract and the watchdog for a thing that has no unit to start or stop (the timer is the unit, and `rules` is the only timer listed); the card has its own tone, taken from the same 45 and 90 day limits as `geoip.age` (D351). Narrows D347: the card is on the Components screen, as decided, but it is not one of its components |
| D360 | **No "Update now" button in this half.** Reaching the update from the panel is a new route and a new privileged verb (`ctl` allows only start, stop and restart of a listed component), which is a contract change of its own and is written with the next half. The card says that a timer renews the databases and names `dpistack geoip update` |
| D361 | **The remote end is shown where an event or a connection has an address.** Events (`src_ip`, `dest_ip`) and the connections of Traffic (`src`, `dst`) have one, so they get the line; the rows of the Alert Center are alerts of the watchdog and of Suricata keyed by name and carry no address field, so there is nothing to look up there. Network and History (with the top countries) come with the next half |
| D362 | **"Update now" is `POST /api/geoip/update`, with `components.control`, and runs the existing verb.** No new privileged verb and no change to sudoers: the panel user may already run all of `dpistack`, `geoip update` is already audited (`audit_wanted`) and takes its own lock, so two clicks do not download twice. The call has its own 5 minute limit (the city database is the biggest file) and answers 404 when the lookup is off. Settles D360 |
| D363 | **The day file keeps `remotes`, because the roll-up had no remote address.** The report had private devices, applications and rules only, so "top countries" had nothing to add up. `history_delta` now records, per day, the addresses of a flow that are not private, multicast or loopback with their flows and bytes (the busiest 100 of each run), and `history_update` cuts the day to the busiest 200 (`HISTORY_REMOTES_MAX`) so that a file stays small; `dpistack report` hands on the 50 biggest (`HISTORY_REMOTES_TOP`). Old day files have no `remotes` and give an empty list; the countries start from the day this runs |
| D364 | **The countries are added up in the browser, from the addresses the report names.** The panel already answers `GET /api/geoip?ip=` and keeps a cache (D358), so no new Go route or aggregation is needed; `countryTotals` in `geo-model.js` groups by country code and an address with no country is not counted as a country. The section is shown only in the modes that show a country (`country`, `full`) |
| D365 | **Network gets no column.** It draws the capture interfaces and the state of the components, not remote addresses, so there is nothing to look up there (like the Alert Center in D361). Criterion 3 is met for every screen that has an address |
| D366 | **The databases are published as the files that ntopng and Suricata already look for, in a fixed directory, and no key is added.** ntopng reads `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb` from `/var/lib/GeoIP` (`/usr/share/GeoIP` is also valid) on Linux, per the ntopng documentation; Suricata is given `GeoLite2-Country.mmdb` by `geoip-database`. All sources use the GeoLite2 record layout (D345), so the names are only names. `path_geoip_share_dir` is `/var/lib/GeoIP` under `DPISTACK_ROOT`; a key for it would need the menu, the panel Settings and the docs for a path nobody needs to change. Files are put there by a hard link, and by a copy across file systems, each by a rename, after the set is in use and before the old set is removed |
| D367 | **A file that this verb did not write is never replaced or removed.** The directory is shared with the `ntopng-data` package and `geoipupdate`. `published.list` in the databases directory names what `geoip update` wrote; any other file of the same name is left as it is and the verb says so. A kind that is switched off loses only the file the verb put there. What the ntopng package keeps in its own `httpdocs/geoip` is not touched, and the ntopng documentation does not say which place wins when both have a file, so a host with the package's files may keep showing them: this is not verified on a real ntopng |
| D368 | **`geoip-database` is on only when it will work, and it is written when `suricata.yaml` is rendered, not when a database arrives.** The line is active when `GEOIP=on`, Suricata runs on the host, the country file is published and `suricata --build-info` says `GeoIP2 support: yes`; in every other case it stays the comment Suricata ships. The `geoip` step runs after `suricata` and the timer renews the databases later, so on a first install the line appears at the next render (`dpistack reconfigure` or any install run), and `status` says `pending` until then. Reordering the steps for this was left alone: it changes every plan and the `STEPS_ORDER` copy in `config.bats`, for a keyword that the shipped rules do not use. A Suricata in a container is not wired (`container`): its image and paths are not ours to check. A source build adds `--enable-geoip` and `libmaxminddb-dev` or `libmaxminddb-devel`, as it does for hiredis |
| D369 | **ntopng reads the files when it starts, so nothing is restarted by an update.** A weekly restart of ntopng would drop its live data for a database that changes slowly; the new set is used at the next start, and the old file stays valid for the running process because the link keeps it. ntopng in a container gets `/var/lib/GeoIP` mounted read-only, and the host directory is created with the others so that Docker does not create it as root |

**Requirements added by the owner (2026-12-10).** (a) Different databases must be connectable: each of the three databases has a source of its own, and a database of the user's own can be added. (b) The user must not have to enter keys or similar: the databases download and renew themselves, and the default source needs nothing. (c) The place in the interface: a separate menu or part of an existing one.

**Where it lives in the interface.** No new top-level menu. GeoIP is a component with an age, a source and an update, which is what the existing Components screen shows for Suricata, nDPI, ntopng and EveBox, so the databases are a "Databases" card there: the source of each kind, its age, an "Update now" button and the attribution. The keys themselves are the group `components` of Settings and of the console menu, so they are found where the other component settings are. (D347)

**Slices.** 1 (v0.88.0, done): the keys, the sources and `dpistack geoip status|update`. 2: automation: `GEOIP_UPDATE` and `GEOIP_UPDATE_CALENDAR`, a step `geoip` that downloads the databases at install and reconfigure when they are missing (an offline host is only a warning) and a systemd timer that renews them, a watchdog line for an update that failed or is too old, the copies for ntopng and the `geoip-database` of Suricata, a line in `dpistack status` and the build with `libmaxminddb` (criteria 2 and 4). 3: the lookup in the panel (criterion 3, `maxminddb-golang`, and criterion 6, a test database written by `mmdbwriter`) with the API. 4: the Databases card on Components, the columns on the five screens, the "top countries" list in History and the attribution in the panel (criteria 3 and 5).

**Built in v0.93.0 (slice 5: criterion 4).** `geoip_publish` (`lib/geoip.sh`) runs at the end of `geoip update`, and the `geoip` step publishes a set that was downloaded before this version (`geoip_published_ok`, `geoip_publish_current`); `suricata_render_geoip` and the placeholder `@@GEOIP_DATABASE@@` in `suricata.yaml.tpl` (D368); `geoip_suricata_has_support`; `ctl_suricata_geoip` and the field `suricata_geoip` of `status` (the Go side ignores a field it does not know); the mount and the directory for ntopng in a container (D369). Tests: `tests/geoip.bats` (published and linked, a foreign file kept, a kind switched off, a failed download publishes nothing), `tests/geoip_step.bats` (a set from before is published without a download), `tests/suricata_step.bats` (the line in the five cases), `tests/ctl_basic.bats` (each value of `suricata_geoip`), `tests/runtime_docker.bats` (the mount). Not proved here: a real ntopng and a real Suricata with GeoIP2, nor which of two places ntopng prefers (D367). With this task 87 meets its five criteria, except the two noted: the screens that have no remote address (D361, D365) and the unverified ntopng precedence.

**Built in v0.92.0 (slice 4, second half).** `ctl.Runner.GeoIPUpdate` and `POST /api/geoip/update` (D362); the button "Update now" on the Databases card (asks first, then reports what ctl printed, and the card refreshes with the components); `remotes` in the day file and in `dpistack report --json` (D363); the "Countries" section of History (D364) with `countryTotals` and `countriesShown`. Tests: `internal/api/geoip_test.go` (a viewer is refused and ctl is not reached, an admin runs the verb, 404 when off) and the route table in `users_test.go`; `tests/history.bats` (public addresses only, summed over runs, the cut at 200) and `tests/report.bats` (the biggest first, only 50, an old file gives none); `test/geo.test.mjs`. The Go tests were run here with Go 1.27.5 from conda-forge and the `golang.org/x` modules taken from their GitHub mirrors through a private modfile (nothing in the repo changed). Still open in 18.103: criterion 4 (the files for ntopng, `geoip-database` for Suricata and the line in `dpistack status`).

**Built in v0.91.0 (slice 4, first half: the card and two screens).** `components.js` draws the card from `GET /api/geoip` after each refresh of the components (a failure to read it leaves the components as they were): the source and state of the country, city and ASN databases (`databaseCard` in `geo-model.js`: no database yet, up to date, getting old at 45 days, last update failed, old at 90 days), when the set was updated (never, today, yesterday, N days ago), the last error of an update and the notices that the sources ask for (`creditOf`); it hides when the lookup is off. `events.js` adds the line of origin and owner under an event whose `src_ip` or `dest_ip` is outside this network, and `traffic.js` has a "Remote end" column in the list of connections, both through `fillGeo`, which moved from `overview.js` to `geo.js` so that the three screens share it. New texts are in `ru.json` (the names of the sources are in `ignore.json`). Tests: `test/geo.test.mjs` (the tone of the card for each state, the wiring of the three screens). Not in this half: the button "Update now" (D360), Network, the top countries of History.

**Built in v0.90.0 (slice 3, the lookup and the Overview).** `internal/geoip` opens the three databases of `<GEOIP_DIR>/current/` with `maxminddb-golang` v1 (the files of every source have the GeoLite2 record layout; checked on the real IPtoASN files, where 8.8.8.8 is Google, AS15169, US), looks again every 30 seconds for a changed `current` link or `geoip.json` and swaps its open files, marks an address that is not on the internet `private` without looking it up, lets the country database answer when the city one has no entry, and skips a damaged file. `GET /api/geoip[?ip=a,b,c]` (permission `view`, at most 100 addresses, a bad address is 400) gives `enabled`, the databases that are open, the age and sources from `geoip.json`, the notices to show, `default_mode` and, for each address, `country` (the code), `city`, `region`, `asn`, `org` and `private`. The install passes `-geoip-dir` and `-geoip-show` to the panel when `GEOIP=on`; `GEOIP` and `GEOIP_DIR` name the step `panel` too. `GEOIP_SHOW` (`full`, `country`, `owner`, `off`) is the default of what is shown beside an address, and the preference `geo` of each user (kept with the theme and the language, `localStorage` first) overrides it. The Overview has a block "Remote addresses" (the busiest addresses that are not on this network in the newest flows, by bytes, each with its country, city and owner and a menu for the setting) and the latest alerts show the same line under their remote end; a private address says "private network". The country is a code on the wire and is named in the language of the user by `Intl.DisplayNames`. The notices that DB-IP and MaxMind ask for are shown under the block. Tests: `internal/geoip` (with `geoiptest`, a small writer of MMDB files), `internal/api/geoip_test.go`, `web/test/geo.test.mjs`, the cases added to `overview-traffic.test.mjs`, `panel_step.bats`. Not done: the other screens, the top countries list of History and the Databases card, which are slice 4.

**Built in v0.89.0 (slice 2, without the copies for ntopng and Suricata).** The step `geoip` (after `rules`, before `redis`) runs when `GEOIP=on`: it fetches the databases when one that is on is missing or comes from another source than the one configured, and writes `dpistack-geoip.service` and `.timer` (`OnCalendar=GEOIP_UPDATE_CALENDAR`, `Persistent=true`, `RandomizedDelaySec=3600`, the service runs `dpistack geoip update`) when `GEOIP_UPDATE=on`. A host without a network, or a server that is down, is a warning and the install goes on; the timer tries again. `GEOIP=off` removes the units and fetches nothing; what was downloaded stays. All GeoIP keys name the step `geoip` and have the label "the GeoIP databases and their updater". The watchdog check `geoip.age` is `na` when the feature or its renewal is off or the step has not run yet, `warn` when the databases are 45 days old, when the last update failed, or when it was tried and nothing was fetched, and `crit` at 90 days; the numbers are fixed, as no one has a reason to tune them (D351). During an install `geoip_conf` takes the value in force from the loaded configuration, and from the files when a verb is run by hand (D352). Tests: `tests/geoip_step.bats` (8 cases), three cases in `tests/watch.bats`.

**Built in v0.88.0.** The schema has `GEOIP` (`on`, `off`), `GEOIP_COUNTRY_SOURCE`, `GEOIP_CITY_SOURCE` and `GEOIP_ASN_SOURCE` (`dbip`, `open`, `maxmind`, `custom`, `off`; `open` is not offered for the city database), `GEOIP_CUSTOM_URLS` (`kind=https://...` pairs), `GEOIP_DIR` (`auto` or an absolute path) and the secret `GEOIP_MAXMIND_KEY`, in the group `components`; all of them are hidden while `GEOIP=off`. The sources: `dbip` is DB-IP Lite (`dbip-<kind>-lite-<yyyy-mm>.mmdb.gz`, the month before when this month's file is not out yet; CC BY 4.0, attribution); `open` is IPtoASN through the `latest` release of `sapics/ip-location-db` (`iptoasn-country.mmdb`, `iptoasn-asn.mmdb`, public domain, renewed daily, no attribution, GitHub release assets, which an installer already reaches); `maxmind` is the `geoip_download` permalink of GeoLite2 with the key; `custom` is an address of the user's own. `lib/geoip.sh` has `geoip status [--json]` and `geoip update`. An update checks the configuration before it downloads anything (a source that has no such database, a custom source without an address, every source off, a MaxMind source without a key: exit 5), takes a lock, downloads each kind that is on, unpacks it by what the file is and not by its name (a plain `.mmdb`, a gzip of one, or a `.tar.gz` with an `.mmdb` in it), checks that the gzip is whole and that the file ends with the MaxMind DB marker, puts the files in `db-<epoch>/`, moves the `current` symlink with a rename, removes the older set and writes `geoip.json` (the source of each kind, time, sizes, last attempt, last error). Any failure removes the work directory, keeps `current`, records the error and exits 1. The URL, with a licence key inside it, goes to curl on its standard input (`-K -`), so it is not in the argument list; no message and no file written holds the key. `status` says, for each kind, its source and size or that it is off or not downloaded, the age, the sources changed since the last update, the last error and the notices the sources in use ask for (DB-IP, MaxMind). `update` is written in the audit log, `status` is not. Tests: `tests/geoip.bats` (14 cases with a stub curl that serves fixture files: the default, the month before, the open set, mixed sources, a database of one's own in the three forms, refusals before a download, MaxMind archives with the key kept out of every argument and file, a failed update, damaged files, changed sources).

### 18.104 Task 88: capture of a whole network, capture modes (done, v0.115.0)

**The gap.** A sensor sees the packets that reach its interface and no others. On a switched network that is the sensor's own traffic, plus broadcast, unless the network sends it a copy. The out-of-scope line said "capturing the traffic of a whole network without a suitable topology". Taken literally, the only way that needs no help from the network is ARP or NDP spoofing, which turns the sensor into a man in the middle and disturbs every host; it is not built (D306). What can be built is a set of ways to get the traffic to the sensor from topologies where a mirror port is not available, and a check that tells the owner which case they are in.

**Acceptance criteria.**

1. `CAPTURE_TOPOLOGY=local|gateway|bridge|tunnel` (default `local`, the present behaviour), in the menu, the panel and the docs.
2. `gateway`: the host forwards for the LAN (`net.ipv4.ip_forward`, `net.ipv6.conf.all.forwarding`, the forwarding rules in `nft` or `iptables`, as the IPS backend already chooses) and captures on the LAN side. The rules are applied with the rollback timer of the IPS mode, because the change can cut an SSH session.
3. `bridge`: two interfaces joined by a kernel bridge, the traffic passes through the host and is captured on the bridge; with IPS the queue rules apply to the bridged traffic.
4. `tunnel`: the host terminates a mirror sent by a switch, router or another Linux host: ERSPAN, GRE, GRETAP or VXLAN, as kernel tunnel devices (`ip link add ... type gretap|erspan|vxlan`), so the decapsulated frames appear on an interface that the capture reads. Keys: the local and remote address, the tunnel key or VNI, the type.
5. `dpistack capture remote-script` prints a script for a Linux host or router (for example OpenWrt) that mirrors its traffic to the sensor with `tc ... action mirred` into a tunnel, so a remote host is a source without a mirror port on any switch.
6. `dpistack test capture` and a card on the Network screen count the distinct hosts seen in a window. When only the host's own addresses and broadcast are seen, it says so and names the modes above; the same check is a watchdog warning.
7. Tests: the generated `ip`, `nft` and `tc` command lines for each mode and the refusal paths (a missing interface, a clash with the management interface, a missing key) with stubs, as the firewall tests do; and, where the environment gives a root shell with network namespaces, a run on `veth` pairs that checks the check itself.

**Built in v0.111.0 (criterion 6, the command only).** `dpistack test capture [--json]` reads the events of the last 15 minutes of `eve.json` (at most 200000 lines) and passes when at least one unicast event has neither end at an address of this machine; it says how many such events and how many local hosts. It fails when only own, broadcast and multicast traffic is there, when there are no events, and when the addresses of the machine cannot be read. It is not part of `test all`. Tests are in `test_cmd.bats` on stubs.

**Built in v0.112.0 (criterion 6).** The watchdog reports `suricata.capture` and the Network screen shows it under Capture visibility (D447). Tests: `watch.bats` covers warning and recovery, `network.test.mjs` covers all three states and loss of data, and `ui-check` checks the count and time at three widths. The warning now lists local capture with SPAN, gateway, bridge and tunnel.

**Built in v0.113.0 (criterion 1, selector).** The menu, Settings and both configuration references list the four modes. Existing configurations default to local capture.

**Gateway (criterion 2, v0.113.0).** Native IDS captures on one LAN interface in `IFACES`. An unambiguous default route selects a separate uplink. Both IP families use the same pair. The shared timer starts before any change to forwarding. In `mode status`, pending IDS means gateway confirmation, pending IPS means an IPS switch. Components uses the existing confirmation endpoint. The root-only file `/var/lib/dpistack/gateway.state` records the interface pair, firewall backend and prior forwarding values. Unconfirmed changes roll back on timeout or boot. Confirmed settings return at boot via `fw restore`. Switching back to local or uninstalling removes the dedicated rules and restores the original values. Tests in `ips.bats` exercise the commands on stubs.

**Bridge (criterion 3, v0.114.0).** `IFACES` holds two distinct Ethernet ports. A missing port, an existing master, a non-link-local address, a default route or a known SSH management route prevents attachment. Only IPv6 link-local addresses are allowed. The installer stores the pair and originally down ports in `/var/lib/dpistack/bridge.state` and marks the kernel bridge with the pair in its alias. The boot unit waits for the devices and restores the bridge. Local capture and uninstall remove the owned bridge and return previously down ports to their original state. The Network screen and `iface list` report the capture device. Tests cover refusal, rollback, boot, setup failure and private veth pairs in `ips.bats`.

**Tunnel (criteria 4, 5 and 7, v0.115.0).** Native IDS reads the kernel device. Suricata and the Network screen use its name while `IFACES` stays available for local capture. The installer records its alias in `/var/lib/dpistack/tunnel.state`. Boot restores it before Suricata starts. Local mode and uninstall delete only a matching device. The owner approved the four keys above. `ips.bats` covers commands, reversed endpoints, input validation, setup failure, retry and cleanup. Tested with a client, a sender and a sensor in separate network namespaces. Suricata recorded ICMP in both directions for each type.

**Criterion 7, visibility integration test.** On hosts with network namespaces and veth support, `test_cmd.bats` runs the command twice against the same EVE fixture in a private network namespace. The first run sees the peer's address on this machine. Removing that address makes the same unicast event count as traffic between two other hosts. The /25 broadcast event never counts. The namespace and its links disappear when the test exits.

**Overview.** A `suricata.capture` warning appears under Needs attention with a short summary and a Capture visibility link to Network. The full explanation stays on Network. An inconclusive window (`na`) and recovery (`ok`) both clear the warning.

**Decisions taken now.**

| id | decision |
| --- | --- |
| D306 | **ARP and NDP spoofing is not built.** It is an attack technique: it breaks the network for every host when the sensor is slow or stops, it defeats the guarantees of the switch, and it cannot be told apart from an attacker by anyone looking at the network. The modes above reach the same goal with the cooperation of the network |
| D311 | **Flow collectors (NetFlow, IPFIX, sFlow) are not added.** nDPI and Suricata need packets, and the ready-made collector for ntopng (nProbe) is commercial |
| D312 | **Tunnels are kernel devices, not a userspace decapsulator.** `iproute2` and the kernel are ready-made, and Suricata also decodes GRE, ERSPAN and VXLAN inside a capture |
| D446 | **Proof of visibility is a flow between two other hosts, not a count of addresses.** Every connection of the sensor itself has a remote address, so counting hosts would pass on any machine with internet access. The command is kept out of `test all`, which runs at install, when there is no traffic to judge yet. Chosen by the developer |
| D447 | **Network reads the watchdog result.** The watchdog runs the same check without writing manual test history. An inactive sensor, disabled EVE file, missing data or unreadable addresses give `na`, not a warning about the topology. Network shows the verdict, detail and sample time (`health.ts`, not the last state change) from `/api/status`. It omits the card until the check is present. Opening the page never starts an extra scan. |
| D448 | **Enable each topology with its implementation.** Until its setup and rollback are ready, each reserved mode is disabled in Settings and rejected by schema validation. Local capture leaves the network unchanged. |
| D449 | **Gateway scope.** Use a single LAN and default uplink with native IDS. Refuse missing, ambiguous or overlapping interfaces, including the SSH route when available. Change back to local before switching interfaces, backend or protection mode. Reuse the 120 second mode timer and confirmation. Keep foreign chains, routes and NAT unchanged. The dedicated iptables chain is `DPISTACK_GW`, the nft table is `inet dpistack_gateway`. |
| D450 | **Bridge capture uses native Suricata on `dpistack-br0`.** Start in IDS. Change to IPS through `mode ips` with confirmation. Require nft and an NFQUEUE-capable build. The `bridge dpistack` table queues forwarded IPv4 and IPv6 frames only on this bridge with bypass. It replaces the host chain selection for this topology. Pending IPS at boot returns to IDS before Suricata starts. Change back to IDS and local capture before replacing the pair. |
| D451 | **Kernel mirrors.** Use an IPv4 transport. ERSPAN version 1 uses the session identifier as the index with sequence numbers. VXLAN uses UDP 4789 without learning. Return to local capture before changing an active tunnel. Record a reconfigure snapshot after successful application so a failed tunnel setup can be retried. |
| D452 | **Explicit sender setup.** The script takes the source port and optional `remove`. It refuses the transport port, creates `dpistack-tx0`, and mirrors ingress and egress using a new clsact qdisc. A FIFO on the new tunnel keeps mirrored ingress timestamps from causing losses observed with fq. No remote login or execution is part of the command. |

Not in tasks 84 to 88: a third interface language, an external identity provider, a flow collector.

### 18.105 Task 89: the top bar with five controls and a menu of languages (done, v0.82.0)

**The gap.** The owner asked for three changes: the top bar must hold only the account button, the link to GitHub, the version, the language switch and the theme switch, and everything else must go; every place that said the panel "speaks two languages" must use a plainer word; and a click on the language switch must not change the language at once but open a small menu of languages (the owner's picture shows rows with a country code and the name of the language in its own script).

**What was built.**

1. **The top bar.** The Live chip, the host name, the overall state, the IDS or IPS mode and the bell of the Alert Center were removed from `index.html`, with `topbar.start` that polled four routes for them, the CSS for chips of a state level (`.chip[data-level]`, `.chip.static`) and the tests that covered them. What is left in the corner, in order: the theme switch, the language menu, the version, the GitHub link and the user menu. The title of the screen (`h1`) stays on the left of the bar: it is the heading of the page, not a control, and a screen without it has no name for a screen reader. The "Under development" note above the bar is not part of the bar and stays. Where to see what the chips showed: the state on the Overview and Components, the mode on IPS, the host name on Network, the new alerts on Alerts (a menu entry, as before).
2. **The language menu.** The globe button (`#translate-btn` in the bar, `#login-lang` on the sign-in page) has `aria-haspopup="menu"` and `aria-expanded`, and a click on it opens a menu under it and changes nothing. The menu has a row for each language: the letters of the country (`GB`, `RU`), the name in its own language (`English`, `Русский`), the language that is on marked (`aria-checked`, the secondary container colour). A click on a row changes the language, keeps the choice, closes the menu and gives the focus back to the button. Escape and a click outside close it; ArrowDown opens it from the button, ArrowUp, ArrowDown, Home and End move between the rows. The button still shows the code of the language that is on (`EN`, `RU`) and is labelled "Language". The menu is made by `langMenu` in `modules/topbar.js` from the list `LANG_OPTIONS` in `modules/i18n.js`; the names are not translated (`data-no-i18n`). In the bar the menu opens under the button toward the right so that it stays on a phone screen; on the sign-in page it opens toward the left.
3. **The wording.** "The panel speaks English and Russian" (and the Russian "Панель говорит по-английски и по-русски") became "The panel is available in English and Russian" ("Панель доступна на английском и русском") in `README.md`, `README.ru.md`, `docs/dashboard.md`, `docs/dashboard.ru.md` and the version line of this file; the docs describe the menu and the five controls.
4. **Removed with the switch.** `toggle()` of `i18n.js` and the two texts "Switch to Russian" and "Switch to English" (the label is the one text "Language" now).
5. **Tests.** `test/topbar.test.mjs`: the corner holds exactly the five controls and the ids of their menus, none of the old chip ids is on the page, both language buttons are menu buttons inside a menu anchor, and `langMenu` on a stand in for the page (a click on the button opens the menu and chooses nothing, a click on a row chooses and closes and returns the focus, Escape and an outside click close it, arrow keys move and wrap, the mark follows the choice). `test/i18n.test.mjs`: every language of the menu has a dictionary and a two letter tag. `scripts/ui-check/check.mjs` checks in a real browser that the visible controls of the bar are the five, that a click on the globe opens the menu with `GB English` and `RU Русский` without changing `<html lang>`, that a choice switches the page and closes the menu, and takes a screenshot of the open menu.

**Decisions.**

| id | decision |
| --- | --- |
| D321 | **The title of the screen stays in the bar.** The owner's list names the controls; the heading is not one, and removing it would leave each screen without a name |
| D322 | **The menu lists the languages that have a dictionary: English and Russian.** The owner's picture also shows Persian and Chinese, but a row for a language without a dictionary would switch to English text under a Persian name. A language is added by one row of `LANG_OPTIONS` and one file `i18n/<code>.json`; Persian also needs a right-to-left layout, which is a task of its own |
| D323 | **The menu is own markup and CSS, not a library.** It is two rows; the user menu of the bar already has the same shape (`.menu-pop`), and the new one reuses its look and its rules for Escape and outside clicks |
| D324 | **The country letters are `GB` and `RU` as in the picture, drawn from `LANG_OPTIONS`, not flags.** A flag is an emoji that some systems draw as two letters and that stands for a country, not a language |
| D325 | **The wording is "is available in".** It says what the panel offers and does not give it a voice |

Not in this task: Persian and Chinese (D322), a language kept per user on the server (D303).

### 18.106 Task 90: a menu of themes, like the menu of languages (done, v0.83.0)

**The gap.** The owner asked for the same choice for the theme as for the language: the button must not change the theme on a click (it went round system, light, dark) but open a small menu.

**What was built.**

1. **The theme menu.** The theme button (`#theme-btn` in the bar, `#login-theme` on the sign-in page) has `aria-haspopup="menu"` and `aria-expanded` and is labelled "Theme". A click opens a menu under it and changes nothing; the rows are "System default", "Light" and "Dark", the one that is on is marked; a click on a row sets and keeps the theme, closes the menu and returns the focus to the button. The button still draws the sun, the moon or the screen of the theme that is on. Escape, a click outside and the arrow keys work as in the language menu, and opening one menu closes the other.
2. **One component.** The menu of languages and the menu of themes are both made by `choiceMenu` in `modules/topbar.js` (`langMenu` and `themeMenu` give it their rows); the class of the open menu is `.choice-pop`. The names of themes are plain page text and are translated ("Как в системе", "Светлая", "Тёмная"); the names of languages are not.
3. **Removed.** `nextPref`, `label` and `toggle` of `modules/theme.js` and the three sentences "Theme: …, click for …" (the label is the one text "Theme").
4. **Tests.** `test/topbar.test.mjs`: both theme buttons are menu buttons in a menu anchor; the theme menu on a stand in for the page opens without choosing, marks the theme that is on, chooses, closes and returns the focus. `test/theme.test.mjs`: the menu lists each theme once. `scripts/ui-check/check.mjs`: in a real browser the button opens the menu with the three rows without changing `data-theme`, a choice sets light, dark and the system's theme (no `data-theme`), and a screenshot of the open menu is taken.

**Decisions.**

| id | decision |
| --- | --- |
| D326 | **The first row is "System default".** It is the default of the panel (18.101) and says that the computer decides; "System" alone is already a menu group of the panel |
| D327 | **One `choiceMenu`, not a copy.** The two menus differ only in their rows, so the behaviour (focus, Escape, outside click, arrows) is written once and tested once for both |
| D328 | **The rows have no icons.** The button shows the icon of the theme that is on; icons in the rows would need SVG markup built in script for a three row menu |

### 18.107 Task 91: panel v2, a SIEM layout, tooltips, a tour and AI access (planned, mockups only)

**Status:** planned. This entry is the design: wireframes and decisions, **no code**. The slices are not started: for now this file is written and filled in, and nothing else changes. Requested by the owner on 2026-12-13 in twelve points (the menu layout, ntopng and EveBox inside the dashboard, Network, Traffic, Metrics, Alerts and their channels, Rules, Exceptions, a Mode selector in place of IPS, Tests, Account, Settings, and an MCP server with an API endpoint). The implementation is split into tasks 92 to 108 (section 16). **Sections 13 to 17 are the owner's revision of 2026-12-13 and take precedence over anything above that they contradict; the superseded decisions are marked.** Where something is not possible, the entry says so under the wireframe and does not draw it.

**How to read the wireframes.**

1. Every figure names its source on a line that starts with `Data:` and carries a mark: `[have]` the program already measures it, `[reader]` the data exists and a new reader or API field is needed, `[new]` a new collector, key or file is needed. A wireframe never shows a number that no source can give.
2. The text in the wireframes is the intended interface text: sentence case, no hyphens in visible words, no exclamation marks (9.1). English and Russian ship together (`i18n/ru.json`).
3. State is never colour alone: a dot is always followed by a word (`ok`, `warn`, `crit`).
4. The look does not change: the tokens, the type, the Material Design 3 roles and the charts of 9.1 stay. This task changes structure, content and help, not the design language.
5. Menus that the owner did not name (History, Components, Logs, Backups, Configs, Audit, Security) keep their content. They are only regrouped and renamed where the table below says so.

**Summary of the twelve points.**

| # | Point | Screen | What it becomes | Size |
| --- | --- | --- | --- | --- |
| 1 | SIEM layout, ntopng and EveBox inside | all, Events, Traffic | six menu groups, a global search and time range, a pivot menu on every address, the views of both tools built into the panel | XL |
| 2 | Network with more insight | Network | assets, topology, interfaces and segments | L |
| 3 | Traffic with more insight | Traffic | flows, hosts, applications, domains, countries, TLS | XL |
| 4 | More metrics, host always open | Metrics | five groups, the host group cannot be folded | M |
| 5 | Informative alerts, channels | Alerts | an inbox with a detail pane, a notification matrix per channel | L |
| 6 | Rule templates, a friendlier editor | Rules | templates inserted at the cursor, a builder, live checks | L |
| 7 | Exceptions | Exceptions | state, expiry, impact preview, review queue | M |
| 8 | IPS becomes Mode | Mode | an IDS or IPS selector, each with its own page | M |
| 9 | More in Test | Tests | a catalogue of checks, a history, a schedule, custom checks | M |
| 10 | Account | Account | everything personal in one place | M |
| 11 | Settings | Settings | a health strip, impact chips, a better look | M |
| 12 | MCP and an API | AI | `/mcp`, `/api/ai/v1`, tokens, approvals | L |

#### 1. A SIEM layout

A SIEM is a way of working more than a list of pages: **detect** (a queue of alerts), **investigate** (search and pivot), **understand** (assets, flows, history), **respond** (rules, exceptions, blocking), **prove** (tests, audit). The menu follows that order, and one device, the **pivot menu**, joins the screens: any address, domain, application, rule number or country anywhere in the panel is a chip, and a click opens the same small menu.

```
+--------------------------------------------------------------------------------------------+
| dpistack   [ Search events, hosts, rules, sids   /  ]   Last 24 hours v   o Live   bell 12  ? |
+-------------------+------------------------------------------------------------------------+
| OVERVIEW          |                                                                        |
|  > Overview       |                                                                        |
| DETECT            |    (the current screen)                                                |
|    Alerts      12 |                                                                        |
|    Events         |                                                                        |
|    Traffic        |                                                                        |
|    Network     !  |                                                                        |
| INSIGHTS          |                                                                        |
|    Metrics        |                                                                        |
|    History        |                                                                        |
| PROTECT           |                                                                        |
|    Rules          |                                                                        |
|    Exceptions  2  |                                                                        |
|    Mode    [IDS]  |                                                                        |
| VERIFY            |                                                                        |
|    Tests          |                                                                        |
| PLATFORM          |                                                                        |
|    Components     |                                                                        |
|    Logs           |                                                                        |
|    Backups        |                                                                        |
|    Configs        |                                                                        |
| AI                |                                                                        |
|    AI             |                                                                        |
| ADMIN             |                                                                        |
|    Settings       |                                                                        |
|    Audit          |                                                                        |
|    Security       |                                                                        |
|    Account        |                                                                        |
+-------------------+------------------------------------------------------------------------+
```

Data: the counters beside the names are numbers the panel already has: new alerts `[have]` (Alert Center), exceptions that expire within 7 days `[have]` (`exceptions list`), the mode `[have]` (`ips status`), the `!` on Network is the worst warning of the watchdog for the capture chain `[have]`.

| Old group and item | New group and item | Change |
| --- | --- | --- |
| Monitoring: Overview | Overview: Overview | none |
| Monitoring: Alerts, Events, Traffic, Network | Detect: Alerts, Events, Traffic, Network | the order follows the work: queue first |
| Monitoring: Metrics, System: History | Insights: Metrics, History | the two screens that read time |
| Protection: Rules, Exceptions, IPS | Protect: Rules, Exceptions, **Mode** | IPS becomes Mode (point 8) |
| System: Tests | **Verify**: Tests | a group of its own, it is the proof of the rest |
| System: Components, Logs, Backups, Configs | Platform: the same four | none |
| (none) | **AI**: AI | point 12, on by default and inert until a token or a provider is added (D405) |
| Admin: Settings, Audit, Security, Account | Admin: the same four | Security loses the personal parts, Account gains them (point 10) |

The sidebar keeps what it has: a fold to icons, a floating bar under 60 rem, `aria-current`. A group a role may not see is not drawn (a viewer sees Overview, Detect, Insights, Verify and Account).

**The top bar** gets two things the SIEM needs and loses nothing (the five controls of task 89 stay, the account menu moves to the right end):

```
 [ Search events, hosts, rules, sids   /  ]   Last 24 hours v    o Live    bell 12    ?    admin v
   |                                          |                    |                  |
   |  src:10.0.0.5 app:tls sev:1 "bad.com"    |  15 min .. 7 days  |  new alerts      |  Help, the tour, shortcuts
   +-- a result opens in Events                +-- one range for    +-- Alert Center    +-- a tooltip list of the page
                                                  every screen
```

- **Global search** is one box with a small, documented syntax: `src:` `dst:` `ip:` `port:` `app:` `sni:` `domain:` `sid:` `sev:` `country:` `host:` and free text. A bare address, a bare sid or a bare domain is recognised. The result opens in Events with the query kept in the URL, so a search can be shared. Data: `eve.json` and its rotated files, the alert index `[have]`, the device history `[have]`. It reads the flow and alert store (D392) and the newest `eve.json` files, and the screen says how far back the data goes.
- **One time range** for Detect and Insights (15 minutes, 1 hour, 24 hours, 7 days, a custom range). Today every screen has its own `since`; the range is kept per account and put in the URL.
- **`?`** opens the help menu: the tour, the shortcut list, the page tooltips on or off, the documentation.

**The pivot menu.** One component, `pivot.js`, used on every chip:

```
        10.0.0.5  (printer, first seen 2026-11-02)
   +-----------------------------------------------+
   |  Search events with this address             |
   |  Show its traffic                            |
   |  Open the asset                              |
   |  Create an exception                         |
   |  Block in IPS            (only in IPS mode)  |
   |  Look up owner and country                   |
   |  Copy                                        |
   +-----------------------------------------------+
```

The items depend on what the chip is (an address, a domain, a rule number, an application, a country) and on the role: a viewer sees searches and look ups only, an operator sees the exception and the block. Every item is a link or a call that exists (`#events?q=...`, `#traffic?host=...`, `#network?asset=...`, `exceptions add`, `ips block`).

**ntopng and EveBox inside the dashboard (point 1).** The panel does not embed the two tools (an `<iframe>` or a proxy would meet their own sign-in, their own plain HTTP ports and the frame and CSP rules of the panel, and would still need both installed). The panel instead builds the views that people use them for, from the data it already reads (D373). The honest scope (the column "not possible" is the first draft; section 15 plans those parts):

| What people use | Where it lives after the task | Possible from `eve.json` | Not possible, and said so |
| --- | --- | --- | --- |
| EveBox inbox: alerts, archive, escalate | Alerts (an inbox, 18.43 states) | yes: new, acknowledged, snoozed, resolved, assigned; **archive** is "resolved" and **escalate** is "assigned with a note" | none |
| EveBox search and the event page | Events and the global search | yes: filters, a query syntax, the raw JSON of an event, the events of the same flow, the history of the rule | a query over data older than the rotated files of `eve.json` (the roll ups of History remain) |
| ntopng live flows and hosts | Traffic (flows, hosts) and Network (assets) | yes, from `flow` and `netflow` events: addresses, ports, application, bytes, packets, age | per packet detail |
| ntopng applications, domains, countries, ASN | Traffic (applications, domains, countries and owners) | yes, with the nDPI names, `dns`, `tls` and the GeoIP of task 87 | behaviour checks of ntopng, "engaged" scores |
| ntopng interface charts | Network (interfaces) and Metrics | yes, the interface history of task 83 | SNMP devices, active monitoring (ping and latency probes) |
| ntopng historical flows for months | History (daily roll ups by application, device and remote address) | counts and totals per day, not single flows | any single flow older than the retention of `eve.json` |
| ntopng pcap download of a flow | not built | no | the panel does not store packets; Suricata `pcap-log` is outside this task |

A **parity checklist** per tool (a table of the rows below with a test for each) ships with the tasks that build the views. ntopng and EveBox **stay optional components** (D391): the built in views work with or without them, so a host that does not install them loses nothing; when every row has its test, **new** installs default to `NTOPNG_ENABLE=no` and `EVEBOX_ENABLE=no` and say so in the final report, and an **existing** install is never changed. Nothing is removed.

**First sign in: a short guided tour (point "intuitive").**

```
   +--------------------------------------------------------------------------------------+
   | Overview     |                                                                       |
   | DETECT       |        +------------------------------------------+                    |
   | >>  Alerts 12| <------|  3 of 9   Alerts                         |                    |
   |     Events   |        |  New alerts wait here. Open one to see   |                    |
   |     Traffic  |        |  why it fired, who it involves and what  |                    |
   |     Network  |        |  to do next.                             |                    |
   |              |        |                                          |                    |
   |              |        |  [ Back ]   [ Next ]        Skip the tour|                    |
   |              |        +------------------------------------------+                    |
   +--------------------------------------------------------------------------------------+
```

- Nine steps at most, each of 25 words or fewer: Overview, Detect (Alerts, Events), Traffic and Network, Insights, Protect (Rules, Exceptions, Mode), Verify, Platform, AI (only when on), Admin and Account. The sidebar item of the step is lit, the rest is dimmed.
- It starts at the **first sign in of an account** and only for a person, never for a token. Whether it was shown is a preference of the account (`tour` in the preferences of task 86, so it follows the person to another browser). It can be replayed from `?` and from Account, and the steps skip the menus the role cannot see.
- `Esc` or "Skip the tour" ends it and it is not shown again; it never blocks work, it is not a modal over a form in progress, it follows `prefers-reduced-motion` and works with the keyboard and a screen reader (a focus trap inside the popover only while it is open).

**Tooltips everywhere.** A `(?)` beside every term that a new person may not know: each card title, each column header with a unit or a rule behind it, each key of Settings, each status word. The rules:

- The text comes from one dictionary, `panel/web/help/en.json` and `ru.json`, keyed by an id (`alerts.severity`, `traffic.flow`, `settings.HOME_NET`); an element carries `data-help="alerts.severity"`. A test fails when an id used in the page is missing in either language, or a text is longer than 280 characters (D376).
- A tooltip is never the only place for something a person must read before acting (a warning stays visible text). It opens on hover, on keyboard focus and on a tap, closes on `Esc`, and ends with a "More" link to the documentation anchor where there is one.
- Where a tooltip explains a number, it says what is counted and over which range ("Flows seen in the chosen time range, not only the connections open now").

#### 2. Network: assets, topology, interfaces, segments

Today Network draws the capture chain, the other parts and one table of interfaces (18.50). It answers "is the capture working", not "what is on my network". The new screen keeps the chain and adds the second question. Four tabs; the chain stays above them.

```
Network                                                         Last 24 hours v          [ Export ]
 host -> eth0, eth1 -> Suricata (IDS) -> eve.json (fresh, 2 s) -> EveBox        other: ntopng, Redis
 ---------------------------------------------------------------------------------------------------
 +----------------+ +----------------+ +----------------+ +----------------+ +-------------------+
 | Assets seen    | | Talking now    | | External peers | | Countries      | | New in 24 hours   |
 | 47        (?)  | | 12        (?)  | | 318       (?)  | | 21        (?)  | | 3 devices   (?)   |
 +----------------+ +----------------+ +----------------+ +----------------+ +-------------------+
 [ Map ]  Assets   Interfaces   Segments
 ---------------------------------------------------------------------------------------------------
  Map: one circle per asset, sized by traffic, grouped by segment; a line is one of the 40 busiest pairs
        (Servers)                         (Clients)                          (Internet, by country)
         ( nas )--------------------------( laptop-1 )-------------------------( DE )  ( US )
            \                                 |                                    ( NL )  ( RU )
             ( cam-1 )                  ( phone )   ( printer )   * new            and 17 more
  Click a circle: the asset opens on the right.   Legend: size = bytes, ring = has alerts, * = new
 ---------------------------------------------------------------------------------------------------
```

```
 Assets                                                       search: [ address, name, tag ]   Tag v
 +--------------+---------------+----------+-----------+--------+-----------+--------+------------+
 | Address      | Name          | Tags     | First seen| Peers  | Traffic   | Alerts | Applications|
 +--------------+---------------+----------+-----------+--------+-----------+--------+------------+
 | 10.0.0.5     | printer       | office   | 11-02     | 4      | 12 MB     | 0      | IPP, DNS   |
 | 10.0.0.23    | laptop-1      | staff    | 10-14     | 118    | 3.1 GB    | 2 warn | TLS, QUIC.. |
 | 10.0.0.77    | (no name)     | new      | today     | 3      | 40 KB     | 0      | DNS         |
 +--------------+---------------+----------+-----------+--------+-----------+--------+------------+
   Asset drawer (a click on a row):
   +------------------------------------------------------------------------------------------+
   | 10.0.0.23  laptop-1   tags: staff [ + ]        first seen 2026-10-14  last seen 2 min ago |
   | Traffic by hour (24 h)  ~~~~~~~~~~~~~~~~~~~~~~~~~~~~   In 2.9 GB   Out 0.2 GB             |
   | Applications: TLS 61%  QUIC 22%  DNS 3%  other 14%                                         |
   | Top peers: 142.250.x.x (US, Google) 1.1 GB | 151.101.x.x (US, Fastly) 0.4 GB | ...          |
   | Names asked (DNS): example.org, cdn.example.net ...   TLS server names: ...               |
   | Alerts (7 days): 2 warn  ET POLICY ...   [ open in Alerts ]                                |
   | [ Search its events ] [ Show its traffic ] [ Create exception ] [ Block in IPS ] [ Tag ]   |
   +------------------------------------------------------------------------------------------+
```

```
 Interfaces                                              Segments (east to west traffic, 24 hours)
 eth0  up  1 Gb/s   capturing  ok                        from \ to      Clients   Servers   Internet
   in  ~~~~~~~~~~~~~~  41 Mb/s now  peak 220 Mb/s         Clients          -        1.2 GB    5.9 GB
   out ~~~~~~~~~~~~~~   9 Mb/s now                        Servers        0.3 GB       -       0.8 GB
   drops 0   errors 0   MTU 1500   utilisation 4% (?)   Segments are named CIDR lists you define:
 eth1  up  100 Mb/s capturing  warn  drops 112 in 1 h     Clients  10.0.0.0/24    [ Edit ]
   (?) "Drops mean the kernel gave up on packets..."     Servers  10.0.1.0/24    [ Add segment ]
```

Data: assets, first and last seen, peers, traffic by address `[have]` (`devices.json` with `HISTORY_ENABLE=yes`, the flow events); the name of an asset from DNS answers, DHCP and mDNS names `[reader]` (`dns` and `dhcp` events); the traffic by hour `[have]` (the stored history by device, task 82); the owner and country of a peer `[have]` (task 87); interface rates, drops and errors `[have]` (interface history, task 83); utilisation = rate over speed `[reader]`; **tags** `[new]` (a file `assets.json`, written by the panel through a `dpistack assets tag` verb, audited); **segments** `[new]` (a key `NET_SEGMENTS`, a list of `name=cidr`); a MAC address and its vendor `[new]` only when `ethernet: yes` is set in the `eve-log` types (the panel does not guess it).

Limits, written on the screen: the map shows the 40 busiest pairs and says "and N more"; an asset with no name shows the address; a device behind a router shows the router's MAC if MAC is on, and the panel says it cannot tell two devices apart then; the list covers what the capture saw, not what is switched on in the building.

#### 3. Traffic: flows, hosts, applications, domains, countries, TLS

Today Traffic has four tabs over the newest events (18.39). The new screen answers the questions people ask ntopng: who talks, to whom, with what, how much, and what is new. Every table is filtered by the global range and by facets on the left; every address, domain and application is a pivot chip.

```
Traffic                                                          Last 24 hours v      [ Export CSV ]
 [ Flows ]  Hosts  Applications  Domains  Countries and owners  TLS
 +--------------------+  Bits per second, stacked by application                       (?)
 | Facets             |   ##########################################################           |
 | Direction          |   ####  TLS  ####  QUIC  ##  DNS  #  other     (hover: every series)    |
 |  (*) both          |   alerts as dots on the axis:   .    . .                      .          |
 |  ( ) out  ( ) in   |  ---------------------------------------------------------------------- |
 | Application        |  Live flows (newest first)                       sort: Bytes v   1,204    |
 |  [x] TLS      812  |  +-----------+--------------+---------------+-------+-------+----------+ |
 |  [x] QUIC     201  |  | Time      | From         | To            | App   | Bytes | Duration | |
 |  [x] DNS      164  |  +-----------+--------------+---------------+-------+-------+----------+ |
 | Country            |  | 12:04:11  | 10.0.0.23    | 142.250.x.x   | TLS   | 4.2MB | 31 s     | |
 |  [x] US       640  |  |           |              | google.com (US, Google)|       |          | |
 |  [ ] DE       120  |  | 12:04:09  | 10.0.0.5     | 10.0.0.1:53   | DNS   | 0.2KB | 0 s      | |
 | Encrypted          |  +-----------+--------------+---------------+-------+-------+----------+ |
 |  [x] yes   [ ] no  |  A click opens the flow:                                                  |
 | Alerts             |  +--------------------------------------------------------------------+ |
 |  ( ) only flows    |  | Flow 1747...  TCP 10.0.0.23:52144 -> 142.250.x.x:443               | |
 |      with alerts   |  | App TLS (nDPI)  Bytes out 18 KB in 4.2 MB  Packets 3,100  31 s     | |
 +--------------------+  | TLS: server name google.com, version 1.3, JA3 ..., certificate ... | |
                         | DNS before it: google.com -> 142.250.x.x      Alerts: none         | |
                         | [ Same flow events ]  [ Search this host ]  [ Create exception ]   | |
                         +--------------------------------------------------------------------+ |
```

The other tabs, in one line each:

| Tab | What it shows | Data |
| --- | --- | --- |
| Hosts | one row per address with in and out bytes, flows, peers, applications, countries, alerts, a sparkline; a click opens the asset of Network | `[have]` (flows, device history) |
| Applications | traffic and flows per application with a share bar and the trend against the previous range; the "unknown" class is shown, not hidden | `[have]` (`app_proto`, the nDPI name) |
| Domains | names asked in DNS and named in TLS with the hosts that asked; **new domains** (first seen in the range) and the share of NXDOMAIN answers | `[have]` names, `[reader]` first seen (a small first seen store), `[have]` NXDOMAIN (`dns.rcode`) |
| Countries and owners | traffic by country and by network owner, a ranked list and a bar, the peers inside | `[have]` (task 87 databases, the lookup in the panel) |
| TLS | versions (share of 1.0 and 1.1 is flagged), the top server names, JA3 fingerprints where Suricata logs them, certificates that expire soon or are self signed where logged | `[reader]` (`tls` events; JA3 needs `ja3-fingerprints` on in `suricata.yaml`, the screen says when it is off) |
| Flows | the table above | `[have]` |

New tiles above every tab: bytes, flows, hosts, countries, **encrypted share**, **new destinations in the range** (`[reader]`). Direction in and out is decided against `HOME_NET` `[have]`.

Limits, written on the screen: a flow is what Suricata logs (a `flow` event when the flow ends, a `netflow` record when it is exported), so a connection that is still open and long is seen when it ends or at the next record; the numbers are not packet exact; a range longer than the kept `eve.json` files falls back to the roll ups of History and says so.

#### 4. Metrics: more of them, the host always open

Today Metrics shows CPU, memory, disk, load, interfaces and packets, and the group can be folded (task 22, 18.91). The new screen has five groups. **The Host group has no fold button** (D378): it is the first thing a person checks when a sensor misbehaves. The other groups can be folded and the state is kept per account.

```
Metrics                                           Last 1 hour v  (the global range)       Refresh: 30 s
 HOST  (always open)
 +-----------------+ +-----------------+ +-----------------+ +-----------------+ +-----------------+
 | CPU       23 %  | | Load  0.9 1.1 1 | | Memory    61 %  | | Swap       0 %  | | Disk /    74 %  |
 | ~~~~~~~~~~~~~~  | | ~~~~~~~~~~~~~~  | | 4.8 of 7.8 GB   | | 0 of 2 GB       | | 22 GB free (?)  |
 +-----------------+ +-----------------+ +-----------------+ +-----------------+ +-----------------+
 CPU per core   c0 ##....  c1 #.....  c2 ####..  c3 ##....      Memory: used / cache / free  ======
 Disk I/O  read 3 MB/s  write 12 MB/s  busy 8 %   (?)           Mounts: /  74%   /var  41%   inodes ok
 Network by interface   eth0 41 Mb/s in  9 out   packets 5.2k/s   errors 0   drops 0
 Uptime 41 days   Processes 212   Temperature 54 C (sensor shown only where the host has one)
 ---------------------------------------------------------------------------------------------------
 SURICATA  v                                                   (a group that can be folded)
   Packets/s 5.1k   Kernel drops 0.0 % (?)   Active flows 1,840   Memory 612 MB   Rules loaded 48,211
   Decoder events/min 2    TCP reassembly gaps 0    Last rule reload 03:00 ok    Detect engine time ~~~
 PIPELINE  v
   eve.json 1.2 GB (+8 MB/h)   Freshness 2 s   Events/s by type: flow 31 alert 0.1 dns 12 tls 4   Redis stream 0
 TRAFFIC  v
   Bits per second by application   DNS queries/s and NXDOMAIN share   Top countries over time
 ALERTS AND PANEL  v
   Alerts per minute by severity   Panel memory 48 MB   API latency p50 / p95 4 / 21 ms   Sessions open 3
```

| Group | Metrics | Data |
| --- | --- | --- |
| Host | CPU total and per core, load 1, 5 and 15, memory used, cache and free, swap, disk use per mount, inodes, disk I/O and busy time, network per interface, uptime, process count | `[have]` CPU, load, memory, disk, interfaces; `[new]` per core, swap, inodes, disk I/O (from `/proc` and `/sys`, read by the collector tick of 30 s); temperature `[new]` only where `/sys/class/thermal` has a sensor |
| Suricata | packets per second, kernel drops as a share, active flows, memory, decoder events, TCP reassembly gaps, rules loaded, last reload, detect engine time | `[reader]` (the `stats` events of `eve.json`, already used by IPS) |
| Pipeline | size and growth of `eve.json`, freshness, events per second by type, the Redis stream length | `[have]` freshness (watchdog), `[reader]` the rest |
| Traffic | bits per second by application, DNS queries per second and NXDOMAIN share, countries over time | `[have]` and `[reader]` |
| Alerts and panel | alerts per minute by severity, the panel's memory, API latency, open sessions | `[reader]` alerts, `[new]` panel memory and latency (the panel measures itself) |

How long a chart reaches back is what the ring of the collector keeps; a longer reach is the metrics backend (`METRICS_BACKEND`, Prometheus and Grafana), and the screen says so in a line under the range. Each tile has a threshold colour (the tokens of 9.1) with a word, and a tooltip that says what the number means and what to do when it is bad (for "Kernel drops": "The kernel dropped packets before Suricata saw them. Fewer threads than traffic, or a slow disk. See Components, then Settings, Capture.").

#### 5. Alerts: more to read, and the delivery channels

Today the Alert Center is a list with states (18.43) and the delivery of messages is a set of keys (`ALERT_CHANNELS`, `DETECT_NOTIFY_*`). The new screen has two tabs: **Inbox** and **Notifications**.

```
Alerts      [ Inbox ]  Notifications                         Last 24 hours v     group by: Rule v
 New 12 | Mine 3 | Acknowledged 5 | Snoozed 1 | Resolved 48          [ Acknowledge ] [ Snooze v ] [ Assign v ]
 +----------------------------------------------+---------------------------------------------------+
 | |sev1| ET MALWARE Possible C2 beacon      x14 | ET MALWARE Possible C2 beacon            sev 1 high |
 |        10.0.0.23 -> 203.0.x.x (RU)   12:04    | New  assigned to: nobody   [ Assign to me ]          |
 | |sev2| ET POLICY Dropbox client             x3 | 14 alerts in 2 hours, first 10:02, last 12:04 (?)     |
 |        10.0.0.31 -> dropbox.com    11:40      | Why it fired                                         |
 | |sev3| SURICATA STREAM reassembly gap      x40 |   Rule 2027865, category trojan-activity (?)           |
 |        many hosts                  11:12      |   Technique: Command and Control T1071 (from the rule)|
 | |warn| Disk 91 % on /var                  x1 | Who and where                                         |
 |        watchdog                    10:55      |   10.0.0.23 laptop-1 (staff) -> 203.0.x.x Russia,     |
 |   ...                                         |   hosting provider X          [ pivot chips ]         |
 +----------------------------------------------+   Payload (printable, first 256 bytes): GET /beacon..  |
                                                 | Around it                                            |
                                                 |   Same flow: 3 events   Same host, 1 hour: 6 events   |
                                                 |   This rule before: 9 times in 7 days, 2 hosts       |
                                                 | What to do                                            |
                                                 |   [ Investigate the host ] [ Create exception ]       |
                                                 |   [ Disable this rule ]  [ Block in IPS ] (IPS only)  |
                                                 | Notes (who, when)                                     |
                                                 |   admin 12:10  checked, it is the backup agent        |
                                                 |   [ Add a note ... ]                                  |
                                                 +---------------------------------------------------+
```

Data: the list, the states, who decided and why `[have]` (18.43, 18.102); the group counts and "this rule before" `[have]` (`alerts-index.json`); the technique from the rule `[reader]` (rule metadata fields such as `mitre_technique_id` where the rule set has them, checked in assumption 3 of this entry; nothing is shown when the rule has none); the payload `[new]` and off by default (`EVE_ALERT_PAYLOAD=yes` turns on the `payload-printable` field in the alert records; the panel escapes it and says it can hold private data); the recommended actions are links to existing verbs, shown according to the mode and the role; the watchdog alerts show their own detail and the same buttons that apply (acknowledge, snooze, assign).

```
Alerts      Inbox  [ Notifications ]
 Channels                                              Delivery log (last 50)
 +------------------+ +------------------+ +------------+  12:04 telegram  sent      ET MALWARE ...
 | Panel      on    | | Log file    on   | | Telegram   |  12:04 webhook   sent      ET MALWARE ...
 | the bell and     | | journal and      | |  on        |  11:40 mail      failed    SMTP refused
 | the inbox        | | file             | | chat 123.. |  11:12 telegram  deduped   SURICATA STREAM
 | (always on)      | |                  | | [ Edit ]   |  10:55 mail      sent      Disk 91 % on /var
 +------------------+ +------------------+ | [ Test ]   |
 +------------------+ +------------------+ +------------+
 | Email      on    | | Webhook    on    | | Syslog off |
 | to a@b, from ... | | format: Slack    | | host:port  |
 | [ Edit ] [ Test ]| | [ Edit ] [ Test ]| | [ Set up ] |
 +------------------+ +------------------+ +------------+

 Routing: which events go to which channel                                          (?)
 +--------------------------------+-------+-----+----------+-------+---------+--------+
 | Event                          | Panel | Log | Telegram | Email | Webhook | Syslog |
 +--------------------------------+-------+-----+----------+-------+---------+--------+
 | Suricata alert, severity 1     |  [x]  | [x] |   [x]    |  [x]  |   [x]   |  [ ]   |
 | Suricata alert, severity 2     |  [x]  | [x] |   [x]    |  [ ]  |   [ ]   |  [ ]   |
 | Suricata alert, severity 3     |  [x]  | [x] |   [ ]    |  [ ]  |   [ ]   |  [ ]   |
 | Watchdog critical              |  [x]  | [x] |   [x]    |  [x]  |   [ ]   |  [ ]   |
 | Watchdog warning               |  [x]  | [x] |   [ ]    |  [ ]  |   [ ]   |  [ ]   |
 | A new device appears           |  [x]  | [x] |   [ ]    |  [ ]  |   [ ]   |  [ ]   |
 | A check test fails             |  [x]  | [x] |   [x]    |  [ ]  |   [ ]   |  [ ]   |
 | Backup failed                  |  [x]  | [x] |   [ ]    |  [x]  |   [ ]   |  [ ]   |
 +--------------------------------+-------+-----+----------+-------+---------+--------+
 Limits  at most [ 20 ] messages an hour per channel (?)    the same alert once in [ 60 ] minutes (?)
 Quiet hours  [ ] from 22:00 to 07:00: only severity 1 and critical are sent
 Message  [x] short   [ ] with details      Preview:  "[high] ET MALWARE Possible C2 beacon 10.0.0.23 -> ..."
```

Data: the six channels and the limits are keys that exist `[have]` (`ALERT_CHANNELS`, `ALERT_TG_CHAT_ID`, `ALERT_MAIL_*`, `ALERT_WEBHOOK_FORMAT`, `ALERT_SYSLOG_*`, `DETECT_NOTIFY_MAX_PER_HOUR`, `DETECT_NOTIFY_DEDUP_MIN`); the **matrix** `[new]` generalises `DETECT_NOTIFY_SEVERITY` and `DETECT_NOTIFY_CHANNELS` (a key `ALERT_ROUTES` that replaces `ALERT_CHANNELS`, `DETECT_NOTIFY_SEVERITY` and `DETECT_NOTIFY_CHANNELS`; `dpistack migrate` converts them, D390); **quiet hours** `[new]`; the **short or detailed message** with a preview `[new]` (fixed variables only, escaped); the **delivery log** `[new]` (a bounded file written by the sender, one line per attempt with the result: sent, failed with the reason, deduped, rate limited); **Test** sends one clearly marked message through one channel and writes the result to the log `[reader]`. Secrets (the bot token, the webhook URL) are write only: the screen shows that one is set and never the value (as Settings does today).

#### 6. Rules: templates, and an editor that helps

Today Rules v2 has the rule sets, the update history, a search and a `local.rules` editor with Check (18.41). The new layout puts **templates on the right of the editor** and inserts them in place.

```
Rules      Sets   Search   [ Editor: local.rules ]                                    [ Check ] [ Save v ]
 +-------------------------------------------------------------+--------------------------------------+
 |  1  # Alert when a laptop asks for a bad domain             | Templates                search [   ] |
 |  2  alert dns $HOME_NET any -> any any (msg:"LOCAL DNS bad";| DNS                                  |
 |  3    dns.query; content:"|bad|.example.org"; nocase; endswi|  > Domain asked          [ Insert ]   |
 |     ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~    |  > Long name (tunnel)    [ Insert ]   |
 |  3    classtype:bad-unknown; sid:1000001; rev:1;)           | TLS and HTTP                         |
 |  4                                                          |  > Server name           [ Insert ]   |
 |  5  |#|  (the cursor is here: a template lands at this line)|  > User agent            [ Insert ]   |
 |                                                             |  > JA3 fingerprint       [ Insert ]   |
 | Problems (live, 0.6 s after you stop typing)                | Applications and countries           |
 |  ! line 2: the option "endswith" needs a content before it  |  > Application (nDPI)    [ Insert ]   |
 |                                                             |  > Country (GeoIP)       [ Insert ]   |
 | Explain (what this rule says, in words)                     | Scans and floods                     |
 |  "Alert on DNS traffic from your network to anywhere when   |  > SYN burst             [ Insert ]   |
 |   the name asked ends with bad.example.org"                 |  > SSH burst             [ Insert ]   |
 | [ Build with a form ]   [ Test with a capture ]   [ Diff ]  | Block and allow  (IPS)               |
 +-------------------------------------------------------------+  > Drop an address       [ Insert ]   |
                                                               |  > Pass an address       [ Insert ]   |
                                                               +--------------------------------------+
```

**Inserting.** A click on **Insert** (or a double click on the template name) puts the template **into the editor at the cursor**, with the fields marked and selected one after another with `Tab` (`${domain}`, `${sid}`), and the next free `sid` already filled. No dialog opens. `Esc` leaves the fields. A template shows a preview on hover and says what it needs ("Needs the nDPI plugin", "Needs Suricata built with GeoIP2: see `dpistack status`"); a template that cannot work on this host is dimmed with the reason, the way settings are (18.44).

**The editor** (the vendored CodeMirror 6 of 9.1):

- syntax colours for a Suricata rule: action, protocol, addresses and ports, options, the message and the values `[have]` (the editor already has a Suricata rule language, `panel/web/vendor` built by `scripts/codemirror`);
- problems under the line, **as you type** (0.6 s after you stop), from the same check as the Check button (`rules-local check`: syntax, a missing sid, a sid used twice, what `suricata -T` says): the check and the diagnostics of the editor exist `[have]`, running them while typing is `[new]`;
- completion of keywords and options, and a hover text with a link to the Suricata documentation, from the keyword list of the installed Suricata (`suricata --list-keywords`) `[reader]`, so it matches the version that runs;
- the next free `sid` and `rev` handled for you, `Ctrl` `/` to comment a line, a line count of rules and of how many alerts each local rule produced in 7 days (`alerts-index`) `[have]`;
- **Explain**: one sentence that restates the rule in words, from a small parser of the header and the common options `[new]`; it says "cannot explain" for what it does not know and never guesses;
- **Build with a form**: action, protocol, source, destination, ports, a message, a class and one or two matches; the form and the text stay in step in both directions for the rules the parser knows, and the rest opens as text only;
- **Test with a capture** is the existing rule test (`ips test`, 18.42) with this rule, **Diff** is the existing diff before save `[have]`.

**Templates** are data, not code: one JSON file per template (`panel/web/rules/templates/*.json`: id, group, title, text with fields, needs, mode). The first set (the text is checked by a test, below):

| Group | Template | Rule text (fields in `${}`) | Needs |
| --- | --- | --- | --- |
| DNS | Domain asked | `alert dns $HOME_NET any -> any any (msg:"LOCAL DNS query ${domain}"; dns.query; content:"${domain}"; nocase; endswith; classtype:bad-unknown; sid:${sid}; rev:1;)` | none |
| DNS | Long name (tunnelling hint) | `alert dns $HOME_NET any -> any any (msg:"LOCAL DNS name longer than ${n}"; dns.query; bsize:>${n}; classtype:bad-unknown; sid:${sid}; rev:1;)` | none |
| TLS and HTTP | Server name | `alert tls $HOME_NET any -> any any (msg:"LOCAL TLS to ${domain}"; tls.sni; content:"${domain}"; nocase; endswith; classtype:bad-unknown; sid:${sid}; rev:1;)` | none |
| TLS and HTTP | User agent | `alert http $HOME_NET any -> any any (msg:"LOCAL user agent ${text}"; http.user_agent; content:"${text}"; classtype:bad-unknown; sid:${sid}; rev:1;)` | none |
| TLS and HTTP | JA3 fingerprint | `alert tls any any -> any any (msg:"LOCAL JA3 ${name}"; ja3.hash; content:"${hash}"; classtype:bad-unknown; sid:${sid}; rev:1;)` | JA3 logging on |
| TLS and HTTP | Old TLS version | `alert tls any any -> any any (msg:"LOCAL TLS 1.0"; tls.version:1.0; classtype:policy-violation; sid:${sid}; rev:1;)` | none |
| TLS and HTTP | Password in clear (HTTP basic) | `alert http $HOME_NET any -> any any (msg:"LOCAL HTTP basic auth in clear"; http.header; content:"Authorization|3a| Basic"; nocase; classtype:policy-violation; sid:${sid}; rev:1;)` | none |
| Applications | Application (nDPI) | `alert ip $HOME_NET any -> any any (msg:"LOCAL application ${app}"; requires: keyword ndpi-protocol; ndpi-protocol:${app}; classtype:policy-violation; sid:${sid}; rev:1;)` | the nDPI plugin |
| Applications | nDPI risk | `alert ip $HOME_NET any -> any any (msg:"LOCAL nDPI risk ${risk}"; requires: keyword ndpi-risk; ndpi-risk:${risk}; classtype:policy-violation; sid:${sid}; rev:1;)` | the nDPI plugin |
| Applications | To a country (GeoIP) | `alert ip $HOME_NET any -> any any (msg:"LOCAL traffic to ${country}"; geoip:dst,${cc}; classtype:policy-violation; sid:${sid}; rev:1;)` | Suricata with GeoIP2 (`suricata_geoip` is `active`) |
| Applications | Address list | `alert ip $HOME_NET any -> any any (msg:"LOCAL destination in list ${list}"; ip.dst; dataset:isset,${list},type ip,load ${list}.lst; classtype:bad-unknown; sid:${sid}; rev:1;)` | Suricata 7 |
| Scans and floods | SYN burst from one source | `alert tcp any any -> $HOME_NET any (msg:"LOCAL many SYN from one source"; flags:S,12; threshold:type both, track by_src, count 30, seconds 10; classtype:attempted-recon; sid:${sid}; rev:1;)` | none |
| Scans and floods | SSH burst | `alert tcp any any -> $HOME_NET 22 (msg:"LOCAL SSH connection burst"; flow:to_server; flags:S; threshold:type both, track by_src, count 5, seconds 60; classtype:attempted-admin; sid:${sid}; rev:1;)` | none |
| Scans and floods | Login burst on a web page | `alert http any any -> $HOME_NET any (msg:"LOCAL login burst"; http.method; content:"POST"; http.uri; content:"${path}"; threshold:type both, track by_src, count 10, seconds 60; classtype:attempted-admin; sid:${sid}; rev:1;)` | none |
| Scans and floods | Large upload | `alert tcp $HOME_NET any -> $EXTERNAL_NET any (msg:"LOCAL large upload"; flow:to_server,established; stream_size:client,>,${bytes}; classtype:policy-violation; sid:${sid}; rev:1;)` | none |
| Block and allow | Drop an address (IPS) | `drop ip $HOME_NET any -> ${ip} any (msg:"LOCAL drop to ${ip}"; classtype:policy-violation; sid:${sid}; rev:1;)` | IPS mode |
| Block and allow | Pass an address | `pass ip ${ip} any <> any any (msg:"LOCAL pass ${ip}"; sid:${sid}; rev:1;)` | none |

**Every template is tested**: a test inserts each one with sample values and runs `rules-local check` and `suricata -T` on a stub or the real binary, so a template that does not load fails the build (D380). The ones marked "needs" are tested for the right dimming as well. The set grows by adding a file. **Checked on 2026-12-13 on Suricata 7.0.3 (the Ubuntu package):** 14 of the 16 load. The two that do not are expected: the nDPI one (that build has no plugin) and the GeoIP one, because Suricata refuses a `geoip` rule while no `geoip-database` is set ("GeoIP rule matching is disabled"), which is why task 87 writes that line only when the file exists and why the template is dimmed without it. A capture replayed through the engine fired the domain, server name, SYN burst and clear password rules. Not checked here: the nDPI plugin (a template on `ndpi-risk` is added below) and Suricata 8.

#### 7. Exceptions: state, impact, review

Today Exceptions lists the entries of `threshold.config` with who, when, until when and why (18.40). The new screen adds the answer to "what does this hide, and is it still needed".

```
Exceptions                                          [ Add exception v ]   search [          ]  State v
 Review queue: 2 expire within 7 days   [ Review ]                                       (?)
 +---------------------+------------------+-------------+---------+------------+--------------------+
 | Rule                | Applies to       | By, when    | State   | Expires    | Hits, 7 days       |
 +---------------------+------------------+-------------+---------+------------+--------------------+
 | 2001219 ET SCAN ... | source 10.0.0.5  | admin 11-08 | active  | in 25 days | 214 times, 7 days  |
 | 2027865 ET MALWARE..| both 10.0.0.23   | ana   12-01 | expiring| in 3 days  | 9 times            |
 | 2100498 GPL ICMP .. | any              | admin 09-20 | expired | 2 days ago | 1,020 times        |
 +---------------------+------------------+-------------+---------+------------+--------------------+
   A row opens: reason "printer scans", the rule text, the history of the rule, [ Renew 30 days ] [ Edit ] [ Remove ]
 New exception (from an alert, a flow or by hand)
 +--------------------------------------------------------------------------------------------------+
 | Rule  [ 2001219 ET SCAN Potential SSH Scan  ]     Applies to  (*) this source  ( ) this pair  ( ) any |
 | Address [ 10.0.0.5 ]   Expires [ 30 days v ]   Reason [ printer scans (templates: backup, scanner) ] |
 | Impact preview:  in the last 24 hours this would have hidden 41 of 57 alerts of this rule  (?)    |
 |                  and 0 alerts of other rules                                                      |
 |                                                       [ Cancel ]   [ Create exception ]          |
 +--------------------------------------------------------------------------------------------------+
```

Data: the entries, who, when, until when and why `[have]` (`exceptions list`); the **state** (active, expiring in 7 days, expired) `[reader]`; the **review queue** `[reader]`; **renew** is `exceptions add` with a new date `[have]`; the **impact preview** is computed from the newest `eve.json` events with the same matching rule `[reader]`, before anything is written; "Hits" is counted by the panel for each active exception from the suppressed log of section 15 `[new]`.

The old limit (Suricata logs nothing for a suppress, so a hit cannot be counted) no longer applies: exceptions work in the panel layer and every hit is logged (D396, section 15). Import and export are the lines of `threshold.config` with their comments (`exceptions list --json`, `exceptions add` per line).

#### 8. Mode: IDS or IPS, one page that follows the choice

Today the page is called IPS and is useful only in IPS; the switch lives on Components (18.42, 18.19). The new item **Mode** shows the current mode in the menu (`Mode [IDS]`) and the page adapts. The switch itself stays a confirmed action with the countdown and the way back that exist today (D382); it is now also on this page.

```
Mode                                                    Current:  [ IDS ]  [ IPS ]     (?)
 IDS watches a copy of the traffic and tells you. It never stops anything and cannot break the network.

 In IDS mode
 +------------------+ +------------------+ +------------------+ +--------------------------------+
 | Capture          | | Detection        | | Alerts, 24 hours | | Ready for IPS?                 |
 | eth0, eth1  ok   | | 48,211 rules     | | 57  (sev1 3)     | | ok   Suricata runs             |
 | 5.1k pkt/s       | | 4,102 drop rules | | 12 from drop     | | ok   queue rules can be added  |
 | drops 0.0 %      | | 3 local rules    | |    rules  (?)    | | warn  eth1 has drops           |
 +------------------+ +------------------+ +------------------+ | [ Check again ] [ Switch to IPS ]|
                                                              +--------------------------------+
 What IPS would have done in the last 7 days (?)
   Blocked 41 flows from 3 hosts. The top reasons:
   +--------------------------------------+----------+------------------+
   | Rule                                 | Flows    | Hosts            |
   | ET MALWARE Possible C2 beacon        | 14       | 10.0.0.23        |
   | ET DROP Dshield Block Listed Source  | 22       | 5 sources        |
   +--------------------------------------+----------+------------------+
   Nothing was blocked. Review these before you switch: a rule that is wrong for your network would drop real traffic.
 Detection coverage
   Rule sets in use, enabled and disabled by category (bar), local rules, the age of each set, the last update
 Capture quality
   Packets per second, kernel drops, per interface and the last 24 hours; what a drop means and what to try
 Top alerting rules and hosts (24 hours), each a pivot chip
```

```
Mode                                                    Current:  [ IDS ]  [ IPS ]
 In IPS mode  (everything that the IPS page has today, in the same order)
   Readiness (the checks)    Counters (accepted, blocked, rejected)    Drop rules (active, disabled)
   Latest blocked            Analyze a capture                          Blocked and allowed hosts
   Block list, Allow list    Rule test                                  [ Switch to IDS ]  (countdown, way back)
```

Data: the readiness checks, counters, drop rule counts, latest blocked, block and allow lists and the rule test `[have]` (`ips status`, `ips test`, 18.42); capture and detection cards `[reader]` (the stats events, `rules-stats`); **what IPS would have done** `[reader]`: checked on 2026-12-13 by replaying a capture, a `drop` rule in IDS mode logs `action: allowed`, exactly like an `alert` rule, and 7.0.3 has no `verdict` field, so the panel reads the action of the rule from the loaded rule set by its sid (`rules-find`) and counts the alerts of drop rules. The old address `#ips` keeps working and opens Mode (a redirect).

#### 9. Tests: a catalogue, a history, a schedule

Today `dpistack test` has two checks, `bittorrent` and `https`, and keeps the last result (section 10). The new screen is a catalogue grouped by what it proves. Each check says what it does, whether it touches live traffic and how long it takes.

```
Tests                                              [ Run all ]   Schedule: daily 04:00 v   (?)
 Last run 2026-12-13 04:00   18 of 20 passed   1 failed   1 skipped
 +--------------------------------------------------------------------------------------------------+
 | Capture and pipeline                                                                              |
 |  ok    Capture is alive          5.1k packets in 10 s                   0.9 s   ~~~~~~ (10 runs)   [ Run ] |
 |  ok    eve.json is fresh         newest event 2 s old                   0.1 s   ~~~~~~              [ Run ] |
 | Detection                                                                                         |
 |  ok    BitTorrent pcap           alert found                            3.2 s   ~~~~~~              [ Run ] |
 |  ok    Local rule fires          your rule 1000001 on a sample capture  2.8 s   ~~~~~~              [ Run ] |
 |  skip  Known test alert (live)   needs the internet                      -       (?)                 [ Run ] |
 | Applications                                                                                      |
 |  ok    HTTPS and server name     tls event with sni example.org         2.1 s                       [ Run ] |
 |  ok    DNS lookup                dns event for example.org              1.2 s                       [ Run ] |
 |  ok    Plain HTTP                http event                             1.4 s                       [ Run ] |
 | Enrichment                                                                                        |
 |  ok    nDPI plugin               loaded, version ...                    0.1 s                       [ Run ] |
 |  ok    GeoIP lookup              203.0.113.9 -> a known country         0.2 s                       [ Run ] |
 | Delivery                                                                                          |
 |  fail  Telegram                  HTTP 401: the bot token was refused    0.8 s   ~~~~~~ ! [ Run ] [ Fix: Alerts ] |
 |  ok    Email, Webhook            test message accepted                  1.1 s                       [ Run ] |
 | Protection                                                                                        |
 |  ok    IPS rule test             3 drop rules would block               4.0 s                       [ Run ] |
 | Platform                                                                                          |
 |  ok    Disk space, clock, panel certificate (41 days left), last backup (1 day)      [ Run ]     |
 +--------------------------------------------------------------------------------------------------+
 [ Add a custom check ]
```

```
 Custom check                                                   (operator, audited)
   Name [ intranet portal ]   Kind ( ) HTTP request   ( ) DNS lookup
   Address [ https://portal.example.org/ ]   Expect an event of type [ tls ] with [ sni = portal.example.org ]
   Timeout [ 15 ] s       [ Run once ]   [ Save ]
```

Data: the two checks that exist, their JSON result and the exit code `[have]`; `dns`, `http`, `icmp` live checks `[new]` (the same shape as `https`: send, wait for the event, report); the nDPI and GeoIP checks `[reader]` (the plugin state and a lookup in the shipped databases); the **delivery** checks send one marked message per channel `[reader]` and share the sender with Alerts; the IPS rule test `[have]`; the platform checks `[reader]` (disk, clock, certificate, last backup are read by the watchdog already); the **history of runs** `[new]` (a bounded `tests-history.jsonl`, 90 days, the sparkline and the trend); the **schedule** `[new]` (a key `TEST_SCHEDULE`, a systemd timer, and a failed scheduled check goes to the channels through the routing matrix of Alerts, "a check test fails"); **custom checks** `[new]` (`tests.d/*.json`, written by `dpistack test add`, audited).

Rules and limits: a check that sends traffic (`https`, `dns`, `http`, `icmp`) says so on its line and in the tooltip; the live replay of a capture stays opt in (`TEST_BT_LIVE`, section 10) and is marked "touches the interface"; a custom check allows `http` and `https` addresses only, a timeout of at most 30 seconds, no more than 20 saved checks, the operator role at least, and every run is in the Audit; the "known test alert" check uses an external address that the owner may not want to reach, so it is **off until the person turns it on** and shows the address (D383).

#### 10. Account: everything that is personal, in one place

Account today holds the second factor, a list of users, "Add a user", an HTTPS notice, build info and the update panel, while sessions, API tokens and the sign in history sit on Security (18.102, 18.80). The new Account is only about the signed in person; what belongs to administration moves out (D384).

```
Account                                                          admin   role: admin   2 factor: on
 [ Profile ]  Sign in  Sessions  Tokens  Preferences  My activity
 ---------------------------------------------------------------------------------------------------
 Profile            Name  [ admin ]     Role  admin (set by another admin)     Created 2026-10-01
 Sign in            Password  [ Change password ]     Second factor  on (app)   [ Show recovery codes ] [ Turn off ]
                    Last sign in 2026-12-13 08:02 from 192.168.1.20      Failed attempts since: 0
 Sessions           This browser (Firefox, Linux)   now          [ This one ]
                    Phone (Safari)                   2 hours ago  [ End ]         [ End all others ]
 Tokens             Name         Kind    Scopes          Expires      Last used      
                    backup-bot   api     view            2027-01-01   yesterday      [ Revoke ]
                    claude       ai      ai:read         2026-12-31   2 min ago      [ Revoke ]      [ New token ]
 Preferences        Language [ English v ]  Theme [ System v ]  Start screen [ Overview v ]
                    Default time range [ 24 hours v ]   Help tooltips [ on ]   [ Replay the tour ]
 My activity        the last 50 entries of the Audit with this account as the actor
```

Moves, each with its reason:

| Item | From | To | Why |
| --- | --- | --- | --- |
| Your sessions, end one or all | Security | Account, Sessions | it is about the person |
| API tokens (and the new AI tokens) | Security | Account, Tokens | a token is the person's key |
| Sign in history | Security | Account, Sign in | the person's own record; the admin view stays in Audit |
| Language, theme, start screen, default range, tooltips, tour | top bar and nowhere | Account, Preferences (the top bar keeps its quick switches) | one place to see all of them (task 86 preferences) |
| Users, Add a user, roles | Account | **Security**, a tab "Users and roles" | it is administration, and Account is open to every role |
| Use HTTPS notice | Account | Security | it concerns the panel, not the person |
| Build info, the update panel | Account | **Settings**, category "About and updates" | it is about the installation |

Data: all of it exists `[have]` (sessions, tokens, 2 factor, preferences of task 86, users); "My activity" is a filter of the Audit `[reader]`; the moves change where a thing is, not what it does, so the routes and permissions stay as they are.

#### 11. Settings: informative and easy on the eye

Settings v2 already has three columns, a search, a standard and an advanced level, dependencies, a staged change and profiles (18.44). The weak points are that it reads as a long list and does not say what is changed, risky or waiting for a restart. The new screen adds a **health strip**, **impact chips**, grouped categories with icons and a calmer, denser key row. It keeps every behaviour of 18.44 (staging, profiles, the heavy job, secrets).

```
Settings                                                          search [ key, word, value      ]
 +--------------------------------------------------------------------------------------------------+
 | 142 settings | 23 changed from the default | 3 staged  [ Review ] | restart needed: suricata (2) | 1 risky |
 +--------------------------------------------------------------------------------------------------+
 Simple  [Advanced]        Profiles: [ Home v ]  [ Save current ]       Recently changed: HOME_NET (admin, 2 h)
 +----------------------+---------------------------------------------+--------------------------------+
 | Categories           | Capture                           9 settings | HOME_NET                        |
 |  [i] Capture    (2)  |                                              | Your own networks. Suricata uses|
 |  [i] Detection  (1)  | IFACES      [ eth0, eth1        ]  (?)       | it to tell inside from outside. |
 |  [i] Alerts     (0)  |   changed   [restart suricata] [reload]       | Default: 192.168.0.0/16, ...    |
 |  [i] Access     (3)  | HOME_NET    [ 10.0.0.0/24        ]  (?)       | Needs: nothing.                 |
 |  [i] Storage    (0)  |   changed*  [restart suricata]                | Touches: suricata.yaml, rules   |
 |  [i] Panel      (1)  | CAPTURE_MODE [ af-packet  v ]    (?)         | Used by: Network, Traffic, Mode |
 |  [i] About and       | ...                                          | Staged: 192.168.0.0/16 -> ...   |
 |      updates         | A key that does not apply is dimmed with     | [ Stage ] [ Reset to default ]  |
 |                      | the reason ("LAN_CIDR applies in lan mode"). |                                |
 +----------------------+---------------------------------------------+--------------------------------+
```

What is new:

- **The health strip** counts what the schema and the config already know: settings, how many differ from the default `[have]` (`settings list --json`), how many are staged `[have]`, which component needs a restart or a reload for the staged changes `[have]` (the "what a change touches" of 18.44), and a **risky** count `[new]` (a small table of risky values: `ACCESS_MODE=public`, TLS off, two factor off, a wide `LAN_CIDR`; each links to the key and to the Security screen).
- **Impact chips** on every key and on the staged change: `instant`, `reload`, `restart suricata`, `restart panel`, `rebuild` (a heavy job) `[have]` as data, drawn as chips.
- **Where used**: "Used by: Network, Traffic, Mode" links to the screens that read the key `[new]` (a table in the schema).
- **Default and reset** on each row, a changed dot, a one line help and a `(?)` with the long text.
- **Category cards** with an icon and a count of changed keys; categories in the order of a first set up: Capture, Detection, Alerts, Access, Storage, Panel, AI (when on), About and updates (the build info and the update panel moved from Account).
- **Visual**: the same tokens; a calmer key row (label, control, chips on one line), the staged diff as before, a sticky "Staged: 3 changes" bar with Review and Apply, the apply progress as today.

#### 12. AI: an MCP server and an API endpoint

A new menu item, **AI**, on by default (`AI_ENABLE=yes`; one switch in Settings turns it off and then `/mcp` and `/api/ai/v1` answer 404). With no token and no provider added it does nothing and nothing leaves the host. It makes the panel's data and a small set of safe actions available to AI clients (Claude Desktop, an IDE, an agent) in two forms that use one code path: an **MCP server** at `/mcp`, and a plain REST API at `/api/ai/v1` with an OpenAPI document. The Model Context Protocol is an open protocol: a client connects, lists the **tools** of a server and calls them; a server can also offer **resources** and **prompts**.

```
AI      [ Connect ]  Tools  Activity  Approvals 2  Assistant (off)                          (?)
 AI access is ON (the default).  No token and no provider yet: nothing can connect and nothing leaves this host.   [ Turn off ]

 Connect an AI client
   MCP endpoint   https://sensor.local:8443/mcp            [ Copy ]     transport: HTTP, JSON
   REST endpoint  https://sensor.local:8443/api/ai/v1      [ Copy ]     OpenAPI  [ Open ]
   Token          claude  (scope ai:read, expires 2026-12-31)           [ New token ]  [ Revoke ]
   Configuration for a client   ( ) Claude Desktop  ( ) Cursor  ( ) Other
   +------------------------------------------------------------------------------------+
   | { "mcpServers": { "dpistack": { "url": "https://sensor.local:8443/mcp",           |
   |     "headers": { "Authorization": "Bearer <paste the token>" } } } }                |
   +------------------------------------------------------------------------------------+
   This token can read alerts, events, traffic and status. It cannot change anything.
```

```
AI      Connect  [ Tools ]  Activity  Approvals 2
 Tool                      Kind       What it does                                   Enabled
 list_alerts               read       the Alert Center queue with filters               [x]
 get_alert                 read       one alert with its context                        [x]
 search_events             read       the events of the global search (limit 200)        [x]
 get_flow                  read       one flow and the events of the same flow           [x]
 top_talkers               read       hosts, applications, countries for a range         [x]
 host_summary              read       one address: asset, traffic, alerts, owner         [x]
 rule_lookup               read       a rule by sid: text, state, history                [x]
 system_status             read       components, checks, metrics headline               [x]
 geo_lookup                read       country and owner of an address                    [x]
 run_check                 act        one check from Tests (operator scope)              [ ]
 propose_exception         propose    an exception that a person must approve            [x]
 propose_block             propose    a block (IPS only) that a person must approve      [ ]
 propose_rule              propose    a local rule that a person must approve            [ ]

 Approvals (2)           Proposed by claude via MCP                      Approve = the normal verb runs, audited
  12:10  Exception  rule 2001219, source 10.0.0.5, 30 days, reason "scanner (confirmed by the analyst)"
         Impact preview: would have hidden 41 of 57 alerts   [ Approve ]  [ Reject ]  [ Edit ]
```

**The design (all of it is a decision, D385 to D388):**

- **MCP server.** An endpoint `POST /mcp` on the **2026-07-28 revision** of the protocol (D397): stateless JSON-RPC 2.0 over Streamable HTTP, no `initialize` and no session, `server/discover`, the version and client capabilities in `_meta` of each request, the headers `Mcp-Method` and `Mcp-Name`, a 403 for a bad `Origin`, a `resultType` in each result; `tools/list`, `tools/call`, `resources/list`, `resources/read`, `prompts/list` and `prompts/get`. Resources: `dpistack://status`, `dpistack://rules/local`, `dpistack://exceptions`. Prompts: "triage this alert", "summarise the day", "review exceptions".
- **A dedicated REST API.** `/api/ai/v1/` with the same functions as the tools (`GET /summary`, `/alerts`, `/alerts/{id}`, `/events`, `/hosts/{ip}`, `/rules/{sid}`, `/status`), stable names and descriptions written for a model, and `GET /api/ai/v1/openapi.json`. The MCP tools are thin wrappers over these functions, so there is one implementation and one set of tests.
- **Access.** Tokens of a new kind `ai` (Account, Tokens) with a scope: `ai:read` (the read tools), `ai:propose` (adds the propose tools). **There is no scope that writes directly.** A token must expire (at most 365 days), can be limited to an address list, is rate limited per token, and the call is refused unless the panel is served over HTTPS (D385). The `Origin` header is checked (protection against a web page calling a local panel).
- **Safe by construction.** (1) Read tools return at most 200 rows and 64 KB, with a field allow list; no secret, token, password hash or config secret is ever in an output. (2) The text of events comes from the network and an attacker controls it (a domain name or a user agent can carry an instruction), so every result is marked **untrusted data** in a field and in a one line wrapper, and the tool descriptions tell the client not to follow instructions found in it (D388). (3) The **propose** tools only write a proposal to `ai-proposals.json`; a person with the operator role approves it in AI, Approvals, and the normal verb runs (`exceptions add`, `ips block`, `rules-local`) with the audit entry "via AI token `claude`, approved by `admin`". A proposal expires after 7 days. (4) Every call is in the Audit with the token name, the tool and the arguments (not the result).
- **The Assistant tab** (in scope, task 107, D398): an in panel "Explain this alert", "Triage", "Summarise the day", "Investigate a host", "Write a rule from a sentence" and a natural language box that becomes a search. It calls an AI provider that the person adds (any service, D406), so alert and event text may reach a third party: the first call to an address outside this host shows a consent line, a mask for internal addresses can be turned on, and nothing runs by itself.

**What the AI item does not do:** it does not give a client the power to change a rule, an exception or a block by itself, it does not run shell commands, it does not read the settings secrets, and it is not reachable without a token.

#### Decisions of this entry ("choose yourself")

| No | Decision |
| --- | --- |
| D370 | **This task is a design, and the design is text.** The wireframes are in this file as plain text so they are reviewed in a diff, travel with the code and cannot drift into a picture that nobody updates. Each carries `Data:` marks (`[have]`, `[reader]`, `[new]`) so no screen promises a number that has no source. No code and no version change |
| D371 | **The menu is regrouped, and only the named screens change.** Six groups in the order of the work (Detect, Insights, Protect, Verify, Platform) plus Overview, AI and Admin. History, Components, Logs, Backups, Configs, Audit and Security keep their content; Security loses the personal parts and gains Users |
| D372 | **One pivot menu joins the screens.** Every address, domain, application, rule number and country is a chip with the same small menu, whose items depend on the kind and the role. It is the one idea that makes a set of screens feel like a SIEM, and it needs no new data |
| D373 | **ntopng and EveBox are rebuilt in the panel, not embedded.** An iframe or a proxy meets their sign in, their plain HTTP ports and the CSP of the panel, and would still need both installed. The panel builds the views people use them for from the data it reads; the table above says what cannot be done |
| D376 | **Tooltips come from one dictionary and a test.** `help/en.json` and `help/ru.json` by id, 280 characters at most; a test fails for a missing or an unused id. A tooltip is never the only place for a warning |
| D377 | **The tour is nine steps, once per person, and replayable.** It is a preference of the account, never starts for a token, skips menus the role cannot see and ends with `Esc` |
| D378 | **The Host group of Metrics cannot be folded;** the other groups can, and the state is kept per account |
| D380 | **Rule templates are data files, inserted at the cursor, and every one is tested.** The test loads each template with sample values through `rules-local check` and `suricata -T`; a template that needs a plugin or a build option is dimmed with the reason |
| D382 | **Mode replaces the IPS item and keeps its address.** `#ips` redirects to Mode; the switch keeps its confirmation, countdown and way back, and appears on Components and on Mode |
| D383 | **Tests may be added by an operator, with limits,** and a check that reaches an outside address is off until the person turns it on and sees the address |
| D384 | **Account is for the person, Security for access, Settings for the installation.** Sessions, tokens and sign in history move to Account; Users and the HTTPS notice move to Security; build info and the update panel move to Settings, About and updates |
| D385 | **AI access is on by default and does nothing until it is set up.** MCP at `/mcp` (Streamable HTTP, JSON responses, no session) and REST at `/api/ai/v1` share one implementation; tokens of kind `ai` with `ai:read` and `ai:propose`; HTTPS only; a person approves a change unless an admin has switched on auto approve for a named tool. Settles D405 |
| D387 | **Changes by an AI go through a person.** A propose tool writes a proposal; an operator approves it; the existing verb runs and the Audit names the token and the approver |
| D388 | **Anything from the network is untrusted text to a model.** Tool results are marked untrusted, bounded in rows and bytes, filtered by a field allow list, and never contain a secret |

#### 13. Revision of 2026-12-13: the owner's decisions

The owner reviewed the design and decided eight things. They change the scope of this entry; where an earlier decision of this entry says otherwise, it is marked **superseded** above and the new one is here.

| # | Owner decision | What it changes |
| --- | --- | --- |
| 1 | Full AI integration, **on by default**, any provider | The in panel Assistant is in scope; MCP is rebuilt on the current revision (D397); the AI item is enabled by default and inert until a token or provider is added, with a switch to turn it off (D405, D406) |
| 2 | ntopng and EveBox are fully migrated, **and stay optional** | The panel does everything they did, with or without them installed. The parts the first draft called impossible are built (D392). The two components are not removed (D391) |
| 3 | Compatibility with earlier versions is not required | New keys may replace old ones; every break comes with a step in `dpistack migrate`. The README already says that everything is subject to change (D390) |
| 4 | List the assumptions | Section 14 below: what was verified, what must be verified, what the owner decides |
| 5 | The IDS must see everything | A "Visibility" part of Mode, log and rule defaults that remove blind spots, and an honest list of what is skipped on purpose (a bypass, a BPF filter) or cannot be seen (encrypted content). Bypass and offloads keep their defaults (D393) |
| 6 | MITRE ATT&CK, "it seems necessary" | Explained below; built into alerts, a matrix view and rule coverage (D395) |
| 7 | A log of the alerts that an exception suppresses | Exceptions work in the panel by default, so nothing is lost and every hit is counted (D396) |
| 8 | Small screens are not a priority | Wireframes are for a desktop screen; only basic care for small ones, a task of its own later (D389) |

**What MITRE ATT&CK is.** MITRE is a non profit that keeps ATT&CK, a free public catalogue of how attackers behave. It has **tactics**, the goal of a step ("Initial Access", "Command and Control", "Exfiltration"), and **techniques**, the way it is done, each with an id ("T1071: Application Layer Protocol", used by malware to talk to its server over ordinary web or DNS traffic). A security team uses the ids as a shared language: "this alert is T1071 under Command and Control" tells an analyst what stage of an attack it is and what to look for next. Emerging Threats rules carry these ids in their `metadata` (`mitre_tactic_id`, `mitre_tactic_name`, `mitre_technique_id`, `mitre_technique_name`) and Suricata puts the metadata in the alert; about half of the rules were tagged when Proofpoint reported on it, so a rule without a tag shows none.

```
Alerts      Inbox  Matrix  Notifications                              Last 7 days v      (?)
 ATT&CK matrix: alerts per technique (a darker cell is more alerts)                    [ Rule coverage ]
 +--------------+--------------+--------------+---------------+--------------+--------------+
 | Reconnaissance| Initial access| Execution   | Persistence   | C2           | Exfiltration |
 | T1595  scan 9 | T1190  web  4 | T1059  .. 0 | T1053   ..  0 | T1071  C2 14 | T1041   ..  2|
 | T1046  svc  3 | T1133  ..   0 | T1204  .. 1 |               | T1573  enc 6 | T1567   ..  1|
 +--------------+--------------+--------------+---------------+--------------+--------------+
  A click on a cell: the alerts of that technique.  Rule coverage: how many enabled rules map to each
  technique (a technique with no enabled rule is a blind spot of the rule set, not proof of safety).
  Alerts whose rule carries no ATT&CK tag: 31 (shown as "untagged", never guessed).
```

Data: the tags `[reader]` (the `metadata` of the alert, and the rule text for coverage); the names and the tactic of each technique from a **bundled snapshot of the ATT&CK enterprise data** `[new]` (MITRE's own JSON, redistributed with the attribution its terms ask for, refreshed by `dpistack update`); where a rule has no tag, an **estimate** from the `classtype` may be offered as a hint **marked "estimated"** and kept out of the matrix counts (D395).

#### 14. Assumptions: checked, decided, left for the build

The checks of 2026-12-13 ran on **Suricata 7.0.3** (the Ubuntu 24.04 package: GeoIP2 yes, no nDPI plugin), Go 1.27.5 and the repository's own editor build, with a capture made for the purpose (DNS, HTTP, TLS client hello, a SYN burst). The installer targets a newer Suricata, so each check that touches Suricata becomes a test of the task that depends on it, run on the Suricata that is installed (skipped when none is) and in CI; a check that fails there stops the build (D410).

**Checked, with the result**

| No | Assumption | Result |
| --- | --- | --- |
| V1 | The MCP revision to implement | The latest stable revision is **2026-07-28**: stateless, no `initialize`, no `Mcp-Session-Id`, `server/discover`, error `-32022` for a version mismatch, `_meta` per request, the headers `Mcp-Method` and `Mcp-Name`, 403 for a bad `Origin`, `resultType` in each result; SSE resumption removed, HTTP+SSE and dynamic client registration deprecated. The first draft (initialize, negotiation) was wrong for it (D397). Source: the specification changelog and a third party summary dated 2026-11-26, to be read again when task 106 starts |
| V2 | A `drop` rule in IDS mode | **Replayed:** all five test alerts, the drop rule included, logged `action: allowed`; no `verdict` field in 7.0.3. The record does not say it was a drop rule, so the panel reads the action of the rule by sid |
| V3 | Rule metadata and ATT&CK in an alert | **Replayed:** a bare `- alert` (as `EVE_TYPES` renders it) carries the rule `metadata`, with `mitre_tactic_id`, `mitre_tactic_name`, `mitre_technique_id` and `mitre_technique_name` as lists. Emerging Threats tags only part of its rules, so a missing tag is normal |
| T2 | MAC addresses | Not logged by default. With `ethernet: yes` in `eve-log` an alert carries `ether.src_mac` and `ether.dest_mac` (replayed) |
| T3 | The keyword list | `suricata --list-keywords=csv` prints `name;description;app layer;features;documentation`, the last column a link to the documentation of that version: 278 keywords on 7.0.3. Enough for completion and hover |
| T4 | The editor bundle | The build in `scripts/codemirror` rebuilds the vendored file byte for byte (436,645 bytes). Adding `@codemirror/autocomplete` (completion and snippets) makes it 467,751 bytes: +31 KB, +7.1 %, about +11 KB gzipped. Accepted. The editor already has a Suricata rule language and a diagnostics API, so the first draft's "new syntax colours" was wrong (section 6 is corrected) |
| T5 | The rule templates | 14 of 16 load on 7.0.3; the other two need the nDPI plugin and a GeoIP database, as expected (section 6). A GeoIP rule without `geoip-database` is refused by the engine, which confirms D368 |
| T6 | The flow store | Measured with a pure Go SQLite (`ncruces/go-sqlite3`, no CGO), 1 CPU core: 1,000,000 flow rows inserted at **74,876 rows/s**, **147 bytes per row** with three indexes, top 10 sources over the range in 583 ms, a filtered count in 68 ms. Insert speed is far above a sensor's need; **disk is what binds**, so the page shows rows per day, size per day and the days left at the current rate (D409) |
| T7 | The packet ring | `pcap-log` needs a file `limit` of **at least 4 MiB** and, in `multi` mode, a `%n` in the file name. `conditional: alerts` kept 16 of 58 packets and **5 of 8 packets of the HTTP flow: the ring keeps the flow from the alerting packet on, not the handshake before it**; whole flows need the `all` mode. `tcpdump -r ... 'tcp port N'` cuts one flow out (replayed). See D407 |
| T8 | nDPI risks | Partly. The plugin has an `ndpi-risk` keyword and exports nDPI metadata into alert and netflow events (the plugin documentation and its pull request). The exact field names need the plugin running, which was not possible here; a template on `ndpi-risk` is in section 6 as the fallback |
| T9 | Keep logging and stop the drop for one address | **No such thing in Suricata.** A `suppress` hides the alert but **the drop still happens** in IPS (OISF feature 1247 and bug 455, still open); `rate_filter` changes an action by counters (by rule, source or destination), not by an address. Section 15 and D396 are corrected: an exception that must let a host through in IPS is an **Allow** (a `pass` rule, the existing allow list), and it cannot keep an alert log |
| T10 | Go libraries | `gosnmp` v1.47.0 and `ncruces/go-sqlite3` v0.39.0 build and run with `CGO_ENABLED=0`. `modernc.org/sqlite` could not be fetched from here (its host is blocked), so it is not measured; the flow store task runs the same benchmark on both and takes a pure Go driver that gives at least 20,000 rows/s and a 1,000,000 row aggregate under 2 s on one core |
| T11 | Tunnels and decoders | `decoder.teredo`, `vxlan` and `geneve` are in the shipped configuration of 7.0.3. GRE and ERSPAN have no key there: whether they are decoded is replayed in task 94 |
| T14 | ATT&CK redistribution | The MITRE terms grant a non exclusive, royalty free licence for research, development and commercial use if MITRE's copyright designation and the licence are reproduced in every copy. The bundle carries both texts and the About page shows them (D408) |

**No longer assumptions**

| No | Why |
| --- | --- |
| T12 offloads | The owner keeps the defaults: `NIC_OFFLOADS_OFF` stays `no`. Offloads are explained and offered as a one click option, never changed behind the user's back (D393) |
| T13 cost of logging everything | Not a fixed claim: the settings that raise the logging show an estimate in plain words from the sensor's own rate, and the owner accepted the defaults |
| T15 MCP clients | Bearer tokens first (answer to Q3); the shim for the two older revisions stays |

**Decided by the owner on 2026-12-13**

| No | Answer | Where it is written |
| --- | --- | --- |
| Q1 | Any AI service: Anthropic, OpenAI, Chinese services, local models | D406 |
| Q2 | An AI action may run without approval, but not by default | D399 |
| Q3 | Bearer tokens | D397 |
| Q4 | The defaults stay (30 days, 10 GB); any value may be set, in days or hours and in MB, GB or TB | D403, D409 |
| Q5 | Packet capture as proposed; the buffer size is a setting | D407 |
| Q6 | ntopng and EveBox stay optional; their functions work without them | D391 |
| Q7 | All logging and rules on in IDS; **bypass and offloads keep their defaults**; the cost shown in readable words | D393 |
| Q9 | SNMP if needed: built, optional | D401 |
| Q10 | The first behaviour checks as proposed | D400 |
| Q12 | Everything in Russian too | D404 |
| Q8, Q11 | Not answered; the defaults apply: one sensor per panel; `pcap.download` and `ai.manage` for operator and admin, `assets.edit` for analyst and above | D402 |

**Left for the build** (it cannot be checked from here, and each has a place where it is checked)

| Item | Checked in |
| --- | --- |
| Suricata 8: keywords, `verdict`, the templates, `metadata` | the live tests of D410, in tasks 94 to 96 |
| The exact nDPI risk fields in EVE | task 102, with the plugin |
| GRE and ERSPAN decoding | task 94 |
| The flow store driver choice | resolved in 18.117 |
| The owner's MCP client against the 2026-07-28 endpoint | task 106 |
| The disk a busy sensor needs | shown on the page from the sensor's own rate (D409) |


#### 15. The new and changed screens

**Mode, IDS: Visibility (point 5).** An IDS only reports what it can see. This part of Mode measures what the sensor cannot see and says what to do. It runs on the numbers Suricata and the host already give.

```
Mode  [ IDS ]  IPS                                                           Visibility score 78 / 100  (?)
 Where the sensor looks                                      Skipped on purpose (you chose it)
 +-------------------------------------------------------+   +-------------------------------------------------------+
 | ok    Promiscuous mode on eth0, eth1                  |   | info  BPF filter "not port 22": SSH is not captured   |
 | ok    VLAN tags decoded (3 VLANs seen)                |   |       about 9 % of the packets the card received (?)  |
 | ok    Tunnels decoded: VXLAN, Geneve                  |   | info  Flow bypass is on: 1,204 flows were let go once |
 | info  Offloads on eth1: gro, lro                      |   |       judged; their later packets are not inspected   |
 |       Packets can arrive glued. [ Turn off ] (?)      |   |       [ Settings: bypass ] (?)                        |
 | warn  Kernel drops 0.4 % on eth1 in the last hour     |   +-------------------------------------------------------+
 |       [ Capture tuning ]                              |   Blind spots found
 +-------------------------------------------------------+   +-------------------------------------------------------+
 What is logged                                              | warn  Only 2 hosts talk to each other inside the LAN  |
   alert, anomaly, flow, netflow, dns, http, tls, ssh,       |       Looks like a port mirror without the LAN side.  |
   smb, smtp, ftp, files, dhcp, rdp, sip, nfs, krb5, mqtt    |       [ Capture modes ]                               |
 What is detected     48,211 rules, all sets on              | warn  41 % of flows are seen in one direction only    |
   4,102 drop rules (would drop in IPS)   3 local rules      |       Asymmetric routing or a one way mirror (?)      |
                                                             | info  63 % of traffic is encrypted (TLS 1.3, QUIC)    |
                                                             |       The IDS sees names and sizes, not content (?)   |
                                                             +-------------------------------------------------------+
```

| Check | Source | Fix the page offers |
| --- | --- | --- |
| Promiscuous mode, VLAN, tunnels | the shipped `suricata.yaml` as rendered `[have]`, the interface flags | none needed, or the key to change |
| Offloads on a capture interface | `ethtool -k` `[new]` | an info line and a button that runs `ethtool -K`; the default stays as the host has it (`NIC_OFFLOADS_OFF=no`, D393) |
| Kernel drops, decoder errors, TCP gaps, memcap hits | the `stats` events `[reader]` | the tuning keys with a recommended value (ring size, threads, memcap) |
| Mirror covers only one side, or no east west traffic | the share of flows seen in one direction `[reader]`; the number of host pairs inside `HOME_NET` `[reader]` | the capture modes of task 88 (gateway, bridge, tunnel) |
| Encrypted share, DoH and DoT, QUIC | the `tls`, `quic` and `dns` events and the destination ports `[reader]` | an explanation; there is **no TLS decryption** in this program (D394) |
| What is skipped on purpose: the BPF filter, flow bypass | `BPF_FILTER`, the bypass settings and the counters `flow.bypassed` of the stats events; the share the filter removes is the interface packet counter against the packets Suricata saw `[reader]` | the keys, named in words (D393) |
| What is logged and what is detected | `EVE_TYPES`, the rule sets `[have]` | one switch, "Log and detect everything" |

**What "sees everything" means here, and what it cannot mean.** Three things in this stack are called a bypass or a skip, and each makes traffic invisible **by design**: the **BPF filter** (`BPF_FILTER`: packets that do not match never reach Suricata), Suricata's **flow bypass** (after a flow is judged, its later packets skip inspection) and the IPS **queue bypass** (traffic passes unchecked when nothing listens on the queue). The owner keeps all of them as they are (D393); the page lists what each skips and by how much, in words, so nobody mistakes a skipped flow for a quiet one. Beyond that the sensor can inspect every packet that reaches it, and the defaults of IDS mode remove the other blind spots: every application layer type in `EVE_TYPES`, every shipped rule set enabled (an IDS cannot break traffic, so the cost is noise and disk), VLANs and tunnels decoded, the memory limits and ring sizes raised against drops. It cannot read inside encrypted traffic (D394), and it cannot see traffic that the network never sends to it; for that the page names the capture modes of task 88 and measures whether the mirror is complete.

**Exceptions with a suppressed log (point 7).**

```
Exceptions      [ Exceptions ]  Suppressed log                                       (?)
 Suppressed log   Last 7 days v   Rule v   Exception v   Host v                      [ Export ]
 +----------+---------------------------+------------+---------------+------------------------+------+
 | Time     | Rule                      | Source     | Destination   | Exception              | Hits |
 +----------+---------------------------+------------+---------------+------------------------+------+
 | 12:04:11 | ET SCAN Potential SSH Scan| 10.0.0.5   | 10.0.0.9:22   | #12 printer scans      |  3   |
 | 11:58:40 | ET SCAN Potential SSH Scan| 10.0.0.5   | 10.0.0.9:22   | #12 printer scans      |  1   |
 +----------+---------------------------+------------+---------------+------------------------+------+
  A row opens the full alert, exactly as Suricata logged it, with a badge "suppressed by #12".
  Per exception:  hits 24 hours 41   7 days 214   total 1,020   last hit 12:04   would have notified 38 times
  [ Disable for a day ]  [ Renew ]  [ Remove ]   (an exception on a rule that drops in IPS says: "this still drops, use Allow")
```

How it works (D396): Suricata still logs the alert. The panel's ingester compares each alert with the active exceptions (the same fields as `threshold.config`: rule, track by source or destination, address) and marks it `suppressed_by`. A marked alert is **kept in the alert store and in `suppressed.jsonl`** (bounded by days), counted for its exception, and kept out of the inbox, the bell, the delivery channels, the counters of Overview and the default answers of the AI tools. Events and the global search show it with the badge and can filter on it. **An exception never touches the engine.** A `suppress` line would hide the alert and still let a `drop` rule drop (checked, T9), so it is not used. When a host must be let through in IPS, the page offers **Allow** instead: a `pass` rule from the existing allow list, which stops the packets being inspected at all, so that host has no alert log; the page says so before it is created.

**Network: monitors and SNMP devices (point 2, the part of ntopng that is not packets).**

```
Network   Map  Assets  Interfaces  Segments  [ Monitors ]  Devices (SNMP)
 Monitors: probes the sensor sends on a schedule                                  [ Add a monitor ]
 +------------------+-----------+------------------------------+---------+----------+---------------+
 | Name             | Kind      | Target                       | Every   | Last     | 24 hours      |
 +------------------+-----------+------------------------------+---------+----------+---------------+
 | Gateway          | ping      | 192.168.1.1                  | 30 s    | ok 1 ms  | ~~~~  100 %   |
 | Internet DNS     | dns       | example.org via 1.1.1.1      | 60 s    | ok 18 ms | ~~~~  100 %   |
 | Portal           | https     | https://portal.example.org   | 60 s    | fail 504 | ~~~~   97 %   |
 +------------------+-----------+------------------------------+---------+----------+---------------+
 A failure for N probes in a row is an alert (source "monitor") that goes through the routing matrix.
 Devices (SNMP): switch-1  up 41 days   ports 24   in 310 Mb/s   out 120 Mb/s   errors 0    [ Ports ]
```

Data: probes are sent by the panel (ping, TCP connect, HTTP and HTTPS, DNS) `[new]` (a file `monitors.json`, a bounded results store); SNMP devices are polled by the panel with `gosnmp` `[new]` (a list of devices, v2c community or v3 user as secrets, interface counters, uptime, errors). Both are optional and off until a person adds one.

**Traffic and Events, the parts that finish the migration (point 2).**

```
Flow detail   (extra rows over 3)
 | Packets     [ Download packets (pcap) ]   ring: alerts only, 5 GB, oldest 2026-12-09     |
 | Risks (nDPI): obsolete TLS version, known protocol on a non standard port                |
 | Seen before: this host talked to this destination on 9 of the last 30 days               |
 Flows over 30 days: a date range and a table, from the flow store (Task 100), not only the newest events
```

```
Alerts   Inbox  Matrix  Behaviour  Notifications
 Behaviour checks: what the sensor notices from traffic patterns, with no signature      [ Thresholds ]
 +--------------------------+------------------------------------+----------+--------------------+
 | Check                    | Latest finding                     | 24 hours | State              |
 +--------------------------+------------------------------------+----------+--------------------+
 | New device               | 10.0.0.77 first seen 12:01         | 1        | on                 |
 | New country              | 10.0.0.23 -> first flow to BR      | 2        | on                 |
 | Scan                     | 10.0.0.31 reached 240 hosts in 1 m | 0        | on                 |
 | DNS tunnelling hint      | 10.0.0.23 long names, 400 in 10 m  | 0        | on                 |
 | Large upload             | 10.0.0.5 sent 2.1 GB to 203.0.x.x  | 1        | on                 |
 | Beaconing                | 10.0.0.23 -> 203.0.x.x every 60 s  | 1        | on                 |
 | Old TLS version          | 3 flows with TLS 1.0               | 3        | on                 |
 +--------------------------+------------------------------------+----------+--------------------+
```

A behaviour finding is an alert like any other (the same inbox, states, channels and exceptions) with the source "behaviour". The checks run in the ingester over the flow store; every threshold is a setting with a default and a tooltip.

**What replaces what, with the new parts (the table of 1 completed):**

| What people use | Where it lives | Built by |
| --- | --- | --- |
| EveBox: inbox, archive, escalate, comment, tags | Alerts (states, assign, notes, tags) | task 96 |
| EveBox: search and the event pages | Events and the global search over the flow and alert store | tasks 100, 101 |
| ntopng: live flows, hosts, applications, domains, countries, ASN, TLS | Traffic | task 102 |
| ntopng: historical flows | Traffic with a date range, from the flow store | tasks 100, 102 |
| ntopng: interfaces, topology, devices | Network (assets, interfaces, segments, devices) | task 103 |
| ntopng: active monitoring | Network, Monitors | task 103 |
| ntopng: SNMP | Network, Devices | task 103 |
| ntopng: behaviour and flow risks | Alerts, Behaviour, and the nDPI risks on a flow | task 105 |
| ntopng: pcap download | the flow detail, from a packet ring | task 104 |
| EveBox with several sensors | not built (Q8) | none |

#### 16. Tasks 92 to 108 (replaces the table of tasks 92 to 104)

The order puts the structure and the foundations first. The flow store (100) is the base of search, Traffic, behaviour checks and the history beyond `eve.json`, so it comes before the two migrations that need it.

| Task | What | Size | Depends on |
| --- | --- | --- | --- |
| 92 | The shell: the six groups, the top bar (global search, one range, `?`), the pivot menu, the tooltip dictionary and its test, the guided tour | XL | none |
| 94 | Mode and Visibility | **done** (18.110). Mode, drop rule review, detection coverage, capture history, visibility checks and IDS presets | v0.128.0 | 18.110 |
| 93 | Account, Security and Settings: the moves of point 10, the health strip and impact chips | L | 92 |
| 94 | Mode and Visibility: the IDS page, the IPS page kept, the redirect from `#ips`, the visibility checks and the list of what is skipped on purpose, the IDS defaults of D393 (all log types, all rule sets, memory and ring sizes; bypass and offloads unchanged), and task 88 (capture modes) brought forward | XL | 92, 88 |
| 95 | Rules v3 **done** (18.111). Template files and their test, insert at the cursor, syntax language, live problems, completion, Explain, the form | L | 92 |
| 96 | Alerts v2 **done** (18.112). The inbox detail pane, ATT&CK tags and matrix, the notification matrix, quiet hours, the delivery log, Test | L | 92 |
| 97 | Exceptions v2 **done** (18.113). States, the impact preview, the panel level scope, the suppressed log and its counters, the engine scope | M | 96 |
| 98 | Tests v2 **done** (18.114). Live checks, history, schedule and custom checks | M | 96 |
| 99 | Metrics v2 **done** (18.115). Five groups, the host collectors, the Host group without a fold | M | 92 |
| 100 | The flow and alert store **done** (18.117). the ingester, daily SQLite files, retention, the query layer under search and every table | XL | 92 |
| 101 | Events as the EveBox replacement **done** (18.118). the query syntax, the global search, the raw event, the checklist and its tests | L | 100, 96 |
| 102 | Traffic v2 as the ntopng replacement: flows, hosts, applications, domains, countries, TLS, risks, date ranges | XL | 100 |
| 103 | **done** (18.120, v0.137.0) Network v2: assets, tags, segments, the map, interfaces, monitors, SNMP devices | XL | 100 |
| 104 | **done** (18.121, v0.138.0) Packets on demand: the `pcap-log` ring, the download of one flow, the permission and the Audit | L | 102 |
| 105 | **done** (18.122, v0.139.0) Behaviour checks over the flow store | L | 100, 96 |
| 106 | AI, the server side (18.127): `/mcp` on the 2026-07-28 revision with the shim, `/api/ai/v1`, `ai` tokens, the tools, proposals, approvals and the optional auto approve, the Audit entries, `AI_ENABLE` on by default | L | 96, 97, 100 |
| 107 | AI, the Assistant: the provider profiles (D406), the tool loop in the panel, Explain, Triage, Summarise, Investigate, "write a rule", natural language to a search | L | 106 |
| 108 | The optional switch: when the checklists of 101 to 105 pass, new installs default `NTOPNG_ENABLE` and `EVEBOX_ENABLE` to `no`; docs and tests. Nothing is removed and no install is changed | S | 101 to 105 |

Task 88 stays as written in 18.104 and is brought forward, because "the IDS must see everything" cannot be true without it.

#### 17. Decisions of the revision

D374, D375, D379, D381 and D386 were decisions of the first draft; the ones below replace them and the five are removed. A number is never reused.

| No | Decision |
| --- | --- |
| D389 | **Small screens are not a priority.** "Small" means a phone or a narrow window, under about 640 px. Wireframes are drawn for a desktop width. The floating bar and the rules that exist stay, and a screen must not break at a small width (a wide table scrolls inside its box); there is no work on phone layouts, and a task of its own comes later |
| D390 | **Compatibility with earlier versions is not a constraint.** A new key may replace an old one; every break has a step in `dpistack migrate` that rewrites the config and says what it did, the update runs it, and the README keeps saying that everything may change. `ALERT_ROUTES` replaces `ALERT_CHANNELS`, `DETECT_NOTIFY_SEVERITY` and `DETECT_NOTIFY_CHANNELS`, and `migrate` converts them |
| D391 | **ntopng and EveBox are fully replaced in function and stay optional.** The panel does what they did, with or without them installed. They are not removed and no install is changed; when the parity checklists pass (task 108), new installs default both to `no`. Settles Q6 |
| D392 | **What the originals had and the panel did not is built, with ready made parts.** A flow and alert store in daily SQLite files with a pure Go driver (one file per day, so retention is a delete and a range query attaches the days it needs); packets on demand from Suricata's own `pcap-log` ring cut with `tcpdump`; probes and SNMP in the panel with `gosnmp`; behaviour checks over the store. Keys: `FLOW_STORE_DAYS`, `FLOW_STORE_MAX_GB`, `PCAP_MODE`, `PCAP_RING_MB`. The store is the database, and the search uses it |
| D393 | **IDS mode is set up to see everything, except what the user chose to skip.** The installer's defaults for IDS: every application layer type in `EVE_TYPES`, every shipped rule set enabled, VLANs and tunnels decoded, memory limits and ring sizes raised against drops. **Bypass and offloads keep their defaults** (the owner's choice, Q7): the BPF filter, Suricata's flow bypass and the IPS queue bypass make traffic invisible by design, and `NIC_OFFLOADS_OFF` stays `no`. The Mode page lists what is skipped on purpose and by how much, shows the offloads as information with a one click option, and explains each in plain words. A profile "Light" lowers the logging for a small host |
| D394 | **There is no TLS decryption.** It needs a man in the middle with keys, it changes the trust of every client, and it is a different product. The page says what encrypted traffic still reveals (names, sizes, timing, JA3) and counts how much traffic is encrypted |
| D395 | **ATT&CK ids come from the rule, and an estimate is never mixed in.** Tags from the rule metadata feed the alert, the matrix and the rule coverage; a classtype estimate may be shown as a hint marked "estimated" and is not counted. The names come from a bundled snapshot with attribution. A rule with no tag is shown as "untagged" |
| D396 | **An exception hides, and does not delete, and never touches the engine.** The alert is logged by Suricata, marked, stored in the suppressed log, counted per exception and kept out of the inbox, channels and counters. A `suppress` line is not used: in IPS it hides the alert and the drop still happens (T9). To let a host through in IPS the page offers **Allow** (a `pass` rule), which has no alert log, and says so first |
| D397 | **MCP is implemented on revision 2026-07-28, with a shim for the two older ones.** No `initialize` and no session in the new revision; `server/discover`; `_meta` per request; the required headers; 403 on a bad `Origin`; `resultType` in each result. Because clients lag, the endpoint also accepts a request that starts with `initialize` and answers it in the older form. The revision is read again from the specification on the day task 106 starts. **Corrects D385** |
| D398 | **The Assistant is in scope and provider neutral.** Any service (D406). The key is a write only secret. Alert and event text is masked (internal addresses replaced by stable labels) when the person turns that on, and the consent line is shown before the first call to an address outside this host |
| D399 | **The Assistant uses the same tool catalogue as MCP, and acts through proposals.** Conversations are stored per account in a bounded file, can be deleted by their owner, and every call is in the Audit. A switch, off, lets an admin allow named low risk tools without approval (Q2) |
| D400 | **Behaviour checks are alerts.** They share the inbox, the states, the channels and the exceptions with the other alerts, with the source "behaviour"; each has a threshold setting |
| D401 | **Monitors and SNMP are optional and off until added.** The panel sends nothing on the network until a person adds a monitor or a device, and the secrets are write only |
| D402 | **Defaults for what the owner left open (Q8, Q11).** One sensor per panel (several sensors in one panel are not built). New permissions: `pcap.download` and `ai.manage` for operator and admin, `assets.edit` for analyst and above; each is an entry of the permission table of 4.8 with a test, like every route |
| D403 | **Sizes and durations are typed the way people say them.** A setting of type `size` accepts `500 MB`, `10 GB`, `2 TB` (decimal) and `MiB`, `GiB`, `TiB` (binary); a `duration` accepts `12h`, `7d`, `30 days`, `6 weeks`. The file keeps the normalised readable text (`10GB`, `30d`), the program converts it, and the screen shows the conversion and what it means at the sensor's own rate ("about 160 days at your rate"). Applies to the new keys (`FLOW_STORE_DAYS`, `FLOW_STORE_MAX`, `PCAP_RING_SIZE`, `PCAP_RING_FILES`, the retention of the suppressed log) and, in the task that builds it, to the old size and age keys |
| D404 | **Every setting explains itself, in both languages.** Each key has a plain label, a one sentence summary, a longer help (what it does, when to change it, an example, what it affects), a recommended value, a unit and a type, and the impact chip. A test fails for a key that lacks any of them in English or Russian, or whose help for a `size`, `duration` or list has no example (section 18) |
| D405 | **AI is on by default and inert.** `AI_ENABLE=yes`: the routes exist, answer 401 without an `ai` token, and the Assistant has no provider, so nothing is reachable and nothing leaves the host until a person adds one. One switch in Settings turns it off (the routes then answer 404 and the menu item is hidden) |
| D406 | **Any AI service, by profile.** A provider is a named profile: a style (`anthropic`, or `openai` for the OpenAI compatible chat API, which covers OpenAI, the Chinese services that offer it and local servers such as Ollama or llama.cpp), a base address, a model, a write only key and a per profile consent and masking. Several may exist; one is the default. Profiles live in a file the panel manages, not in `dpistack.conf` |
| D407 | **Packet capture is a ring with settings, off by default.** `PCAP_MODE` is `off`, `alerts` (from the alerting packet on, not the handshake before it) or `all`; `PCAP_RING_SIZE` (a size, D403, at least 4 MiB per file, the limit of `pcap-log`) and `PCAP_RING_FILES` set the buffer; whole flows need `all`; a download needs a permission and is audited |
| D408 | **The ATT&CK data ships with MITRE's copyright and licence text,** in the bundle and on the About page, as the terms require for every copy |
| D409 | **The flow store has two limits and shows its own cost.** `FLOW_STORE_DAYS` and `FLOW_STORE_MAX`, both typed with units (D403); the oldest day is deleted first when either is passed. The page shows rows per day, size per day (about 150 bytes a row) and the days left at the current rate |
| D410 | **An assumption that touches the engine becomes a test.** The checks of section 14 are kept as live tests (a capture replayed through the installed Suricata, `-T` on each template, the ring and the keyword list) that skip when no Suricata is installed and run in CI, so a different Suricata cannot silently break what was checked on 7.0.3 |


#### 18. Every setting explains itself (the owner's first rule)

"All settings must be clear to any user, with tips and explanations." This is a rule for every screen of this task, and Settings is where it matters most. A setting is not finished until a person who has never read this file can tell what it does, what to type and what happens next.

```
Settings > Storage
 FLOW_STORE_DAYS      How long flows are kept                                    [ 30 days       v ]
   Flows older than this are deleted, one day at a time. More days use more disk.
   Recommended 30 days.  At your rate (410,000 flows a day) 30 days is about 1.8 GB.
   You can type: 12h, 7d, 30 days, 6 weeks.       Default 30 days   [ Reset ]     [instant]  Used by: Traffic, Events
 FLOW_STORE_MAX       The most disk the flow store may use                        [ 10 GB         v ]
   When the store reaches this size the oldest day is deleted first, even if it is younger than the limit above.
   You can type: 500 MB, 10 GB, 2 TB (1 GB = 1000 MB; GiB and MiB also work).    Free on this disk: 212 GB
   10 GB = 10,000,000,000 bytes. At your rate the days limit comes first.    Default 10 GB   [ Reset ]   [instant]
 PCAP_RING_SIZE       Size of the packet buffer                                    [ 5 GB          v ]
   Suricata keeps the newest packets of flows that raised an alert in a ring of files. A file is at least 4 MiB.
   Recommended 5 GB.  Larger keeps more history and uses more disk.            Default 5 GB   [ Reset ]   [restart suricata]
```

What a setting carries (the schema of `lib/schema.sh` and the dictionary of D376 grow to hold it):

| Field | What it is | Example |
| --- | --- | --- |
| `label` | a plain name, not the key | "How long flows are kept" |
| `summary` | one sentence, what it does | "Flows older than this are deleted." |
| `help` | what it does, when to change it, what it affects, one example, the risk if any | the text above |
| `recommended` | the value to use if unsure, and why | "30 days" |
| `type` and `unit` | `size`, `duration`, `count`, `percent`, `list`, `enum`, `bool`, `text`; the units it accepts | `size`: B, KB, MB, GB, TB, KiB, MiB, GiB, TiB |
| `impact` | `instant`, `reload`, `restart suricata`, `restart panel`, `rebuild` | the chip on the row |
| `used_by` | the screens that read it | Traffic, Events |
| `live` | a computed line shown under the control, from the sensor's own numbers | "30 days is about 1.8 GB" |

Rules, each with a test:

- **Plain words.** No unexplained abbreviation in a label or summary; a term that must stay (BPF, SNI, ATT&CK) is explained in its tooltip. The help is at most about 600 characters and has an example for every `size`, `duration` and `list`.
- **Typed the human way** (D403): the input accepts what the owner would say, shows the conversion beside it, refuses what it cannot read with a message that says what it accepts ("I can read 500 MB, 10 GB or 2 TB"), and never silently rounds.
- **The same text everywhere.** The panel, the installer menu (`lib/key_hints.sh`, generated from the same source) and `dpistack settings explain KEY` print the same label, summary and help, in the language of the interface.
- **Both languages.** A key without its Russian label, summary or help fails the i18n test (D404).
- **Nothing hidden behind a tooltip.** A warning (a risky value, a restart needed) is visible text on the row, with the chip.


### 18.108 Task 92: the shell of panel v2 (done in v0.94.0 to v0.99.0, except the further items of the pivot menu)

**The gap.** Task 91 (18.107) designed a menu that follows the work of an analyst: detect, understand, protect, verify. The panel still had the three groups of task 74: Monitoring, Protection and System.

**What was built in the first part.**

1. **The menu groups.** `index.html` lists Overview alone on top, then the six groups of the design: Detect (Alerts, Events, Traffic, Network), Insights (Metrics, History), Protect (Rules, Exceptions, IPS), Verify (Tests), Platform (Components, Logs, Backups, Configs) and Admin (Settings, Audit, Security, Account). Each screen sits in exactly one group. The screens, their addresses and the role rules are untouched; `syncGroups` already hides a group whose entries a role may not see, so a viewer loses Protect, Platform and Admin without new code.
2. **The words.** The group names are plain page text, translated in `i18n/ru.json` (Обнаружение, Аналитика, Защита, Платформа; "Verify" already had a Russian text, "Проверить", from the Backups button). The entries "Monitoring" and "System" are removed from the dictionary because no text uses them any more.
3. **Tests.** `test/shell.test.mjs` reads the markup and checks the order of the groups, the screens of each, that every screen of `VIEWS` has one place, and that Overview has no heading. Four tests that looked for a screen inside the old groups (`ips`, `exceptions`, `network`, `traffic`) name the new ones.

**Not in this part (still task 92).** The rest of the pivot menu (18.107 lists asset, traffic, exception, block and look up). The AI group of the design comes with task 106; the Mode rename with task 94.

**The second part (v0.95.0): tooltips and the `?` menu.**

1. **The dictionary.** `panel/web/help/en.json` and `ru.json`, one text for each id (`overview.flow`, `rules.sets` and so on), at most 280 characters. The folder is in the `go:embed` line of `embed.go`. An element that carries `data-help="id"` gets a button `(?)` as its last child (`modules/help.js`); the tip opens on hover, on keyboard focus and on a click, a click keeps it open, Escape closes it and gives the focus back to the button, and it is placed under the button or above it when there is no room. The text of a tip is set with `textContent` and is not run through the page dictionary (it comes from the file of the language that is on, and changes with the language).
2. **The first set.** Eight headings of static pages carry a tip: Remote addresses and Checks on the Overview, Rule sets and Disabled rules on Rules, Capture chain on Network, Readiness on IPS, Alert Center, Security check. The chart title of the Overview is not in the set: `overview.js` rewrites its text and the browser check reads it back, so a button inside it would be lost (the first try broke the `ui` job of CI). Headings that already have a visible explanation under them (Rules that drop, API tokens, Blocked and allowed hosts) were left out on purpose: a tip would repeat the text.
3. **The `?` menu.** A sixth control in the top bar, before the account menu, opens a menu with "Page tooltips" (a checkbox; off hides every (?) and closes an open tip) and "Documentation" (a link to `docs/` of the repository, set by `app.js` like the GitHub link). `popMenu` in `topbar.js` is the one open and close behaviour; `userMenu` and `helpMenu` use it.
4. **Tests.** `test/help.test.mjs`: every id used by the page has a text in both languages and no text is unused, the length limit, the Russian text differs from the English one, the folder is embedded, the switch is kept and survives a browser that refuses storage, the placement, the tip on hover, click, focus and Escape on a stand in for the page, the language change of an open tip, a dictionary that cannot be loaded, and the menu. `test/topbar.test.mjs` lists the six controls.

5. **Found by the browser check.** Closing a tip with Escape gives the focus back to its button, and that focus opened the tip again (the script now mutes its own focus move; the test stand in for the page fires `focusin` on `focus()` so the loop is covered). A tip is fixed to the window, so it closes on scroll and resize instead of being left behind. `scripts/ui-check/check.mjs` knows the sixth control and drives the `?` menu, a tip (open, inside the window, Escape) and the switch.

**The third part (v0.96.0): the search box.**

1. **Syntax.** Words are separated by spaces; `"a phrase"` and `key:"a phrase"` stay whole. Keys: `ip:`, `sid:`, `sev:` (or `severity:`, 1 to 3), `app:` (or `proto:`), `domain:` (or `sni:`), `category:`. A bare address (IPv4 or IPv6), a bare rule number (6 to 9 digits) and a bare domain are recognised; every other word is text for the event search (`q`). `modules/search.js` is pure (`parseSearch`, `hashOf`, `textOf`) and has no DOM work at import.
2. **What it does.** Enter calls `showView("events")` with the parsed filters, which `events.js` puts into its own fields before the first load, so the screen shows exactly what a person could have typed there. The type is "All types" unless the line has a rule number or a severity (only alerts have them). The server still filters by type, text and time only; the other filters work on the loaded events, and the screen already says so.
3. **Words it cannot use yet** (`src:`, `dst:`, `port:`, `country:`, `host:`, a `sev:` outside 1 to 3, a `sid:` that is not a number) are not dropped quietly: the screen prints "Ignored by the search, not supported yet: ..." under the filters. They arrive with the flow and alert store of D392.
4. **The address.** `#events?q=<line>` carries the search, written with `history.replaceState` so no second screen start happens. `viewFromHash` reads only the part before `?`, so a shared link opens the screen and, at the first sign in, the search (`app.js` sets it as pending before the first `showView`). `showView` rewrites the address only when the screen differs, so a search in the address survives.
5. **The box.** First control of the top bar, `/` from anywhere that is not a field moves the focus to it, Escape leaves it. It is hidden for a role without the Events screen. The syntax is in the `title` of the box.
6. **Tests.** `test/search.test.mjs` (words, keys, bare forms, unsupported words, the filters selecting events through the real `filterEvents`, the address, the single use of a pending search, the keys of `wire`, the page); `ui-check` types a line, checks the fields of Events, the address and the message about an ignored word.

**The fourth part (v0.97.0): the pivot menu.**

1. **The component.** `modules/pivot.js`: `chip(doc, kind, value)` makes a button with `data-pivot="kind:value"`; one click handler on the document opens one menu (`#pivot-menu`, fixed to the window, placed by the same `place` as the tips) with the items of the kind (`itemsFor`): "Search events with this address / domain / rule / application" and "Copy". The kind ends at the first colon, so an IPv6 address keeps its own. Escape closes it and gives the focus back to the chip; a click elsewhere, a scroll, a resize and a second click on the chip close it; the focus moves into the menu when it opens.
2. **What each item calls.** Search is the search box: `queryFor(kind, value)` writes the line (`ip:10.0.0.5`, `domain:bad.com`, `sid:2001219`, `app:tls`, with quotes around a value with a space) and `runSearch` of `app.js` runs it, so the filters, the address `#events?q=...` and the box all agree; a test parses every line the menu writes with `parseSearch`. Copy uses the clipboard and, on a page without it (plain http on a local network), a hidden field with `execCommand`.
3. **Where the buttons are.** The open details of an event on Events (its two addresses, the rule number, the domain and the application, each once, from `pivotsOf`) and the remote addresses of the Overview. Other tables (Alerts, Traffic, IPS) get them when each is reworked (D420).
4. **Tests.** `test/pivot.test.mjs` (the lines, the items, `pivotsOf`, open and close, the focus, a value with colons, the clipboard and its fallback, the wiring) and a step of `ui-check` that opens an event, clicks a value, runs Search and compares the address filter, the address bar and the box.

**The fifth part (v0.98.0): the account preferences and the tour.**

1. **Two keys.** `internal/prefs` allows `tips` (`0` or `1`) and `tour` (`done`) besides theme, language, system box and geo; the PUT hint, the Go tests and `prefs-model.js` list them. They follow the same path as the others: the browser keeps its own copy to paint the page before the sign in, the server's value wins where it differs, and a value the browser stored before the sign in is sent up when the server has none. The switch of the `?` menu sends `tips`; the end of the tour sends `tour`.
2. **The tour.** `modules/tour.js`: nine steps (Overview, Alerts, Events, Traffic, Insights, Protect, Verify, Platform, Admin), each of 25 words or fewer (a test counts), each lighting one item of the side menu (`tour-lit`; the other items are dimmed while the tour runs) and showing a card beside it with "n of N", Back, Next (Done on the last) and "Skip the tour". A step whose menu item is hidden for the role is left out; a person who sees none gets no tour. The card is `role="dialog"` with `aria-modal="false"`: nothing behind it is blocked, Tab stays inside it only while it is open, Escape ends it, the focus returns to where it was, and it has no animation, so `prefers-reduced-motion` has nothing to turn off.
3. **When it starts.** 1.2 seconds after the first screen of a sign in, only when `tour` is not `done` (in the browser or in the account) and the focus is not in a field. It is part of the panel for people: tokens cannot reach it (the preferences are session only). `Take the tour` in the `?` menu starts it again at any time.
4. **Tests.** `test/tour.test.mjs` (the steps and their words, the filtering by role, the stored state, the placement, forward and back, Done once, Escape and Skip with the focus restored, the Tab trap, the page wiring), the model tests for the new keys, the Go test of both keys and of the replay by removing `tour`, and a step of `ui-check` that opens the tour from `?`, checks the count, the lit item, the place of the card, Next and Escape (the check sets `tour` to done at the start so the tour does not sit over its other screens).

**The sixth part (v0.99.0): the one time range.**

1. **The control.** A select in the top bar, before the search box: "Range: each screen" (the default), last hour, 6 hours, 24 hours, 7 days. `modules/range.js` holds the value (one module state, `current`, `set`, `subscribe`), the periods that each screen can show (`SUPPORTED`) and the choice of the nearest one (`pickFor`: the shortest period of the screen that covers the range, or its longest).
2. **The screens.** Overview (chart period), Events (time filter) and Metrics (period buttons) take `pickFor(screen, range)` when they start and follow every change until they stop; each says what it used in its own control (6 hours shows as 24 hours on Events, which has 15 minutes, 1 hour, 24 hours and 7 days; 7 days shows as 24 hours on Metrics, which keeps 24 hours of samples). A screen's own control still works and then changes only that screen, until the top bar changes again.
3. **The account.** `range` is a preference (`screen`, `1h`, `6h`, `24h`, `7d`; the Go list, its hint and tests, `prefs-model.js`, the sync in `prefs.js`) with a browser copy, like the others.
4. **Tests.** `test/range.test.mjs` (the mapping table, no range, the clamping, every value is showable by every ranged screen, the single state and its watchers, the stored copy, the preference and the select agreeing, the wiring of the three screens and of `app.js`), the Go test of the values, and a step of `ui-check` that picks 6 hours and reads the period of the three screens.

**Still to come for the tooltips.** Tips on the headings and column headers that scripts draw, on each key of Settings (the settings already have their own help, section 18 of 18.107), and on status words; the preference moves from the browser to the account with the tour.

**Decisions.**

| id | decision |
| --- | --- |
| D411 | **Overview has no heading.** The design draws "OVERVIEW" over the one entry "Overview"; a heading that only repeats its one entry is noise, so the group has an accessible name and no visible label. "Six groups" in point 1 of 18.107 counts the groups under Overview |
| D412 | **"Verify" has one Russian text.** The page dictionary has one translation for one English text, and the Backups button already is "Verify" ("Проверить"). The group uses it; a different word for the group would need a context in the dictionary, which one heading does not justify |
| D413 | **The tips switch lives in the browser for now.** The design keeps it as a preference of the account; the account preferences of task 86 are a Go file with a fixed list of keys, and one switch does not justify a change of the API on its own. It moves there with the tour (the same `PUT /api/me/prefs`), and the browser value is read once as the starting value. **Replaced by D422 in v0.98.0** |
| D414 | **A tip is attached in the page, not drawn by a script, in this part.** `data-help` on a static heading is checkable by a test that reads `index.html` (every id has both texts, none is unused). Headings that scripts make or rewrite get their tips when each screen is reworked; the helper `attach(scope)` is there for them |
| D415 | **The `?` menu holds what works.** The design lists the tour and the shortcuts too; a row that does nothing is worse than no row, so they are added by the tasks that build them |
| D416 | **The search maps onto the filters that Events already has.** A new query language over the same data would be a second place to keep right. The screen shows the result in its own fields, so a person sees how the line was understood and can change it there |
| D417 | **A search is part of the address.** `#events?q=` (a test of the shell module refused any text after the screen name; it now says that a search keeps its screen and that an unknown name with a query is still no screen). The address is set with `replaceState`, so the browser does not start the screen twice |
| D418 | **The one time range waits.** Today every screen keeps its own period; one range for Detect and Insights needs a shared state and a place in the account preferences (D413), and touches every screen. It comes with the move of the preferences, not as a half measure here |
| D419 | **The first pivot menu has two items.** The design lists seven; an item has to be "a link or a call that exists". Search and Copy do; the asset, the traffic of a host, the owner look up exist only when the screens of tasks 102 and 103 do. The Block and Create exception buttons of an event stay where they are until the menu can carry them on every screen, so there is one way to do each thing on each screen, not two |
| D420 | **A value is a button only where the screen draws it from its own data.** Events and the Overview now; the tables of Alerts, Traffic and IPS are rebuilt by their own tasks and take the same `chip()` there. Doing all of them by editing text out of cells would be a second, worse version |
| D421 | **The filters of Events stay when the screen is left.** The fields are part of the page and keep what was typed, a search from the box or a pivot sets them and a new one replaces them. This was already so before the search box; a "clear" button belongs to the rework of Events (task 101) |
| D422 | **The tips switch and the tour state are preferences of the account.** The change of the API that D413 waited for was two words in a list (`tips`, `tour`) and their tests, once the tour needed the same place, so both go there now. The browser still keeps a copy (as for the theme) so the page is right before the sign in |
| D423 | **An account that already exists sees the tour once after this version.** The state is new, so nobody has `tour=done`; a short, skippable tour on the next sign in is the cost of not guessing who "is new". Skipping it stores `done` in the account and it does not come back |
| D424 | **The tour needs the side menu in view.** On a phone the menu is closed and has no items to light, so no step is visible: the tour does not start and is not marked done, and `Take the tour` does nothing until the screen is wide. A tour of a closed menu would point at nothing; one for narrow screens (the steps pointing at the menu button) has no task yet and is left for a later pass |
| D425 | **The range maps to the nearest period a screen has, never a shorter one.** The screens have different periods because their data differs (Metrics keeps 24 hours of samples, Events has 15 minutes, the Overview chart has 7 days). A shorter period would show less than was asked without saying so; a longer one shows more, and the control of the screen says which. The top bar offers only the periods that two or more screens have: 15 minutes is Events only, so it stays on that screen |
| D426 | **\"each screen\" is a stored value, not an empty one.** The account sync sends a browser's value up when the server has none; if \"no range\" were no key, clearing it in one browser would let another browser bring the old range back. `screen` is written like any other value, so the last choice wins everywhere |
| D427 | **Only screens that have a period are covered.** Overview, Events and Metrics. History is counted in days, and Alerts, Traffic and Network have no period today; they take the range when their rework (Alerts v2 is task 96, Traffic v2 task 102, Network v2 task 103) gives them one, with `SUPPORTED` as the only place to change |


### 18.109 Task 93: Account, Security and Settings (done, parts one to eleven: v0.100.0 to v0.110.0)

**The gap.** Point 10 of 18.107 says Account is about the signed in person only: their sign in, sessions, tokens and preferences. Until now the sessions, the API tokens and the sign in history sat on Security, next to the check of the panel, and Account held the user list.

**What was built in the first part.**

1. **Tabs in Account.** The existing tab component (`modules/tabs.js`, the one of Rules) draws four tabs: Sign in (the password and the second factor, as before), Sessions, Tokens and Sign in history. The selected tab is kept for the session (`dpistack.account.tab`). The blocks were moved in `index.html` with their ids, so their texts, styles and tests are the same.
2. **Two screens, one module, two parts.** `security.start(api, areas, onError, perms, parts)` runs the check (`{check: true}`) and/or the personal lists (`{personal: true}`); the default is both, which the old tests use. Security starts `{check: true, personal: false}` and holds only the check; Account starts `{check: false, personal: true}` beside `account.start`, with its own message lines (`acct-sec-error`, `acct-sec-message`) so a poll of the lists does not wipe the message of a password change. Leaving Account stops all three.
3. **Tests.** `test/security.test.mjs`: the check-only start reads only the check and needs no personal element, the personal start reads the three lists and not the check, and the page has the four tabs and panes, the moved ids on Account and not on Security. `ui-check` opens Account, each tab (it is shown, the others are hidden, its list is drawn) and Security (no personal list, the check is drawn).

**The second part (v0.101.0): the Preferences tab.**

1. **The tab.** A fifth tab of Account, "Preferences", with six controls: language, theme, start screen, time range, help tooltips and a button "Replay the tour". `modules/preferences.js` fills them and wires them; `app.js` gives each the function of its switch in the top bar (`chooseLang`, `chooseTheme`, `chooseRange`, `chooseTips`, `tour.start`), so the browser copy, the account and the page agree. A change in the top bar shows in the tab (the language and range watchers), and the tab is read again when it is opened.
2. **The start screen.** A new account preference `start` (the Go list in `internal/prefs`, its hint and tests, `prefs-model.js`, the sync in `prefs.js`, the browser copy `dpistack.start`). It is used when the address names no screen; a screen the role may not use, or an unknown name, opens Overview. The tab offers only the screens the role may use. A test keeps four lists equal: the menu screens of the tab, `VIEWS` of `app.js`, the values of the preference and the Go list.
3. **Tests.** `test/preferences.test.mjs` (the four lists, the offers by role, the saved start screen and a broken storage, the sync, filling the controls and calling the functions, a change from the top bar, stopping) and a step of `ui-check` that opens the tab, counts the options, and checks that the range chosen in the tab reaches the top bar.

**The third part (v0.102.0): Users and roles on Security.**

1. **The tab.** Security gets the tab component (`dpistack.security.tab` keeps the choice): "Security check" and "Users and roles". The user list, "Add a user", the role boxes, Reset two factor and Unlock are the same block with the same ids; only its place changed. The tab button is hidden for a role without `users.manage`, and `tabs.js` skips a hidden tab (the arrow keys and the remembered choice), so a role cannot land on it.
2. **Two functions in `account.js`.** `start` keeps the password and the second factor of the signed in person; the new `startUsers` runs the user list (it hides the block and asks for nothing without `users.manage`). `io` holds the shared `say` and `run` helpers. Security gives `startUsers` its own message lines (`sec-error`, `sec-message`).
3. **The HTTPS note (v0.103.0).** A banner above the tabs of Security, hidden over https, with the title and the words of the pop-up (D436).
4. **Tests.** `test/security.test.mjs`: the note over http and https, no request and a hidden block without the permission, the list drawn with the own row unable to remove or disable itself and a locked account marked, and the page (the tab, the pane, the moved ids, the wiring); `ui-check` opens the tab and checks the list is there and not on Account. The Russian texts "Users and roles" and "Security sections" are in `ru.json`.

5. **About and updates (v0.104.0).** The last category of the Settings list is not a group of keys: it shows the build facts (`facts` of `version.js`, from `GET /api/version`), the state of the update (the question of the update, or "No newer release.", or the error of the check; `statusLine` is shared with the window) and one button, "Open Build info" or, with an update, "Update…" with the accent, which opens the Build info window. A search leaves it, as for any category. Tests in `settings2.test.mjs`: the facts and the status, the question and the accent with an update, a failed check and a refused read, the wiring and the Russian texts; `ui-check` still walks the categories.

6. **The health strip and the impact chips (v0.105.0).** The strip (`#settings-health`, above the columns) counts the settings, those that differ from the default, those staged, and the risky values, and names the components the staged change restarts; it is drawn again on every edit. A risky value is a button that goes to its key. The chips come from `weight` and `touches`, which the schema already had (`impact` in `settings-model.js`): `instant` (light, touches nothing), `restart suricata`, `restart panel`, `restart components` (any other touched component) and `rebuild` (heavy); they replace the old "reinstall" badge on the key and in the staged table. `risky`, `health` and `impact` are pure and tested in `settings2.test.mjs`; `ui-check` looks at the strip and the chips.

7. **The Profile tab (v0.106.0).** The first tab of Account, `#account-profile`: `profileRows(me)` of `account.js` gives four rows from `/api/me` (Name, Role, Permissions as a sorted list, Two factor sign in: On, Off or "Required, not set up yet") and the pane says that an administrator sets the name and the role. There is nothing to edit and no new route. Tests in `security.test.mjs`; `ui-check` opens the tab and reads its four labels.

8. **The changed dot and Reset to default (v0.107.0).** On every key that is not a secret: a dot in the name when the value now (saved or staged) is set to something other than the default (`differs` in `settings-model.js`; an empty value is "not set" and reads as the default), and a "Reset to default" button that is off when there is nothing to reset and otherwise stages the default as an ordinary edit (so it shows in the staged table, is checked and applied like any other change). `stage` is the one place that records an edit, for typing and for the reset. Tests in `settings2.test.mjs`.

9. **Shown on (v0.108.0).** The details column of a setting ends with the screens the setting shows its effect on, as buttons that open the screen (`go` of `app.js` clicks the menu button, so the history and the permissions of the menu apply). The list is one per group (`SHOWN_ON` in `settings-model.js`), the label of each screen is the one of its menu button, and tests check that every group has a list and every label is the menu\'s. Without `els.go` the row is not drawn, and a screen whose menu button is hidden for the role (`canGo`) gets no link.

10. **Category icons (v0.109.0).** `modules/settings-icons.js` holds one stroke drawing per category (`PATHS`) and `icon(id)` builds it with `createElementNS`; `catName` in `settings.js` puts it before the name in every button of the list, About and updates included. The drawings are hidden from readers (`aria-hidden`), carry no text, and use only the colour of the text. Tests: one drawing for each category and none spare, path commands only, the icon first in every button; `ui-check` counts them.

11. **My activity (v0.110.0).** The last tab of Account, `#account-activity`. `GET /api/me/activity` returns the newest 50 audit entries of the signed in account and whether the log is on; it takes no parameter and needs no permission, so a viewer has it too. `modules/activity.js` draws When, Action, From and Result, words the action as the Audit screen does, and reads the list again each time the tab is clicked. Tests: `activity_test.go` (own lines only, a parameter is ignored, 401 signed out, 50 at most, nothing from before the account), `activity.test.mjs` and a step of `ui-check`.

The HTTPS notice moves nowhere (a pop-up of the page); Security has a standing note of its own (D435, D436).

**Decisions.**

| id | decision |
| --- | --- |
| D428 | **The tab "Sign in" is read "Войти" in Russian.** The page dictionary has one text for one English text and the sign in button already is "Sign in" ("Войти"). A tab named by a verb is understandable next to "Sessions" and "Tokens"; a context in the dictionary for one label is not worth it (the same reasoning as D412) |
| D429 | **The administrator's extras stay in their blocks for now.** "Sign everyone out", "Show everyone's tokens" and the "everyone's" sign ins are shown only with the permission (`users.manage`, `audit.view`), as before; they now appear inside the personal tabs for an administrator. The design puts them with the administration (Security, Audit); they move with the tab "Users and roles", so each is moved once |
| D430 | **Each screen runs only what it shows.** The check runs a command on the machine and belongs to Security only; the lists of the person are read, and polled every 30 seconds, only while Account is open. Opening Account no longer runs the check, and opening Security no longer reads the sessions |
| D431 | **The tab repeats the switches of the top bar, on purpose.** The top bar is for the moment, the tab is the place where a person looks for "my settings"; both call the same function, so there is no second behaviour to keep right. The tab says so in its first line |
| D432 | **The start screen is checked where it is used, not where it is stored.** The store allows any of the 19 screens, because it does not know the role; the page opens Overview for one the role may not use, as it already does for an address. A role change therefore needs no clean up of preferences |
| D433 | **"Profile" and "My activity" wait.** The design lists them, but the account has no editable profile (name and role are set by an administrator) and "my activity" needs the audit log of the signed in account only: `GET /api/audit` can filter by `user` but needs the `audit.view` permission, which a viewer does not have, so a tab for every role needs a new route that returns only the caller's own records; a tab with nothing to do is not added |
| D434 | **Users and roles stays one block.** The list and the form were moved as they were, with their ids, texts and checks, and `startUsers` is the old second half of `account.start` cut out at the line that was already there (`users.manage`). Account keeps its own message lines and the user list uses those of Security, so a refusal in one never shows on the other |
| D435 | **The HTTPS notice is added to Security, not moved.** Point 10 lists "Use HTTPS notice, Account to Security", but the notice is the pop-up of D242 to D246, shown on every page load whatever the screen; Account holds no notice of its own, so there is nothing to move. The owner asked for a notification on Security in addition (2026-12-15), see D436 |
| D436 | **A standing HTTPS note on Security, next to the pop-up.** Security shows a banner above its tabs with the title and the words of the pop-up (one text, so one Russian translation and a test that the two are equal) while `needsNotice(location.protocol)` is true, that is, whenever the page was not opened over https. It does not block anything and has no button; the pop-up stays as it is. Over HTTPS the note is hidden. It is judged by the address like the pop-up (D242), so a panel behind a TLS proxy shows nothing
| D437 | **The update flow stays in one window.** The design moves "Build info and the update panel" from Account to Settings, but they were never on Account: Build info is the window of the version chip (18.35), and its Update question, plan and progress are wired to that window. Settings gets the category About and updates with the facts and the state, and a button that opens the same window, so there is one update flow, one confirmation and one place that restarts the panel. Moving the flow into the page would mean a second copy of the plan, the progress poll and the reload. The chip stays in the top bar (D41). Chosen by the developer ("choose yourself") |
| D438 | **The risky table is two rules, judged after the staged change.** The design names `ACCESS_MODE=public`, TLS off, two factor off and a wide `LAN_CIDR`, but the schema has no `public` mode and no way to turn the panel TLS off (`PANEL_TLS` and `NGINX_TLS` are `selfsigned` or `existing`). So a value is risky only when the panel is open to the network (`ACCESS_MODE` is not `localhost`) and then: `PANEL_2FA_REQUIRED` is `no`, or `LAN_CIDR` holds a range wider than a /16. An empty value is read as its default, and the staged values count, so the strip warns before Apply. More rules are one entry each in `risky()`. Chosen by the developer |
| D439 | **Chips are drawn from data the schema has, with five words.** `instant` is a light key that touches nothing, `restart suricata` and `restart panel` name those two components, `restart components` is every other touched component (the Details column says which), `rebuild` is a heavy key. The design's `reload` is not used: the apply of a light change restarts the touched components (18.44), it does not reload them, so the word would be wrong. The "Used by" links, the changed dot and the category icons wait: they need a table in the schema that does not exist yet. Chosen by the developer |
| D440 | **No pre-release was issued.** The owner said to issue pre-releases if necessary. The release workflow publishes a tag only if it is on `main` and equals `DPISTACK_VERSION` (12.3, point 5), so a tag such as `v0.105.0-rc.1` would be refused, and a pre-release would first need a change to the workflow and to the update check (a pre-release must never be offered as an update). Nothing needs it now: `dev` is checked by the CI before each merge. If one is wanted for a risky change, it is a task of its own |
| D441 | **Profile is a read only summary, and it is the first tab.** D433 left it out because there is no profile to edit. It is added anyway as what the design shows first: who you are and what you may do, from `/api/me`, with no new route. The last sign in and the failed attempts of the design mock stay in the Sign in history tab, which already has them, so the data is not read twice. Permissions are shown by their ids, sorted, because the roles are custom and no plain label table exists. "My activity" still waits as in D433 (it needs a Go route that returns only the caller's own audit records, and the Go toolchain of this repository, 1.26, could not be installed in the session that wrote this). Chosen by the developer |
| D442 | **Reset stages the default, it does not delete the line.** For a key whose default is empty the staged value is empty ("not set"); for any other key it is the default text, written to `dpistack.conf` like any value. Writing the default keeps a reset visible in the staged table and the history, and a later change of the default in a new version does not move a setting that was reset on purpose. A secret has no dot and no reset: it has no default to compare with and its value is never shown. Chosen by the developer |
| D443 | **"Shown on", not "Used by", and one list per group.** The design says "Used by" links, which suggests a list per key; the schema has none and a list written by hand for about 130 keys would go stale at the next key. A list per group (eight lists) is true for every key of the group and is checked by a test against the menu. The words are "Shown on" because the screens are where the setting is seen, not what reads it (that is "It touches"). A screen the role may not open gets no link: the menu hides its button, and a click on a hidden button still fires, so `canGo` of `app.js` asks the menu (`hidden`) before a link is drawn. Chosen by the developer |
| D444 | **Icons are built in code, not written as markup.** The panel puts no HTML from strings into the page (tests forbid `innerHTML` in the modules that show data, and the menu rule is the same everywhere), so the drawings are lists of path commands and `icon()` makes the elements with `createElementNS`, as `charts.js` does. They are a plain list, so a new category needs one entry, and a test fails if a category has none or a drawing has none to go with. Chosen by the developer |
| D445 | **A route of its own for My activity, not a wider `GET /api/audit`.** `audit.view` stays the only way to read other people's lines. The route also leaves out two kinds of line that carry the name without being the person: verbs run by hand (`cli ...`, named after the system user, who may not be the panel account of that name) and lines older than the account (a removed account that had the name). Failed sign ins with the name stay, as in Sign in history. Chosen by the developer |

### 18.110 Task 94: Mode and Visibility (v0.128.0)

**Slice 1 (v0.116.0).** The Protect menu and the start screen selector call the page Mode. The badge shows the mode reported by the sensor. The page keeps the IPS tools and readiness checks. Tests cover the URL, badge, confirmation and rollback. Browser checks use a development panel with a simulated sensor.

| No | Decision |
| --- | --- |
| D454 | **One switch for two screens.** Move the same controls between Components and Mode. Only users with `ips.manage` see the actions. One controller keeps the countdown running across navigation. Poll every five seconds on these screens and once a minute for the menu badge elsewhere. Keep the saved preference `ips` and redirect `#ips` to `#mode` without an extra history entry. |
| D455 | **IDS readings (slice 2, v0.117.0).** Use the capture ports from `/api/system`, the current packet and kernel drop rates from `/api/metrics`, the enabled, disabled and local counts from `/api/rules/stats` and the existing visibility report from `/api/status`. Refresh every 30 seconds or with Check again. A gap in the current sample shows as missing. Hide IPS packet counters and recent blocks in IDS and keep the readiness checks, drop rule counts and offline tools available. |
| D456 | **Detection coverage (slice 3, v0.118.0).** Show the merged set, local rules and each configured source from `/api/rules/stats` separately. A source may overlap another. The bar uses enabled, disabled and missing counts in that order. Show the last update or fetch time and age when known. A source without a download has no bar. Source names do not identify rule categories. |
| D457 | **Capture quality (slice 4, v0.119.0).** Show sensor packet and kernel drop rates from `/api/metrics?range=24h`, using Unix seconds for the time grid. Show incoming packet and drop totals for capture ports from `/api/system`. Compute rates by interface name over consecutive observations in the open screen. Leave gaps on reset, missing data or intervals over 90 seconds. The interface totals and the sensor series measure different things. |
| D459 | **IDS alerts (slice 5, v0.120.0).** Request the last 24 hours from `/api/eve?type=alert` with the existing limit of 500. Count retained alerts by severity. Distinguish an unavailable reader, a missing log, an empty window and a full buffer. Do not infer rule actions from alert text. |
| D460 | **Alert rankings (slice 6, v0.121.0).** Rank five rule numbers and five addresses from the same 24 hour sample as the severity card. Count each address once per alert even if it is both endpoints. Ties favor the most recent occurrence. Use the existing pivot menu to copy the value or search Events. |
| D461 | **Inspection limits (slice 7, v0.122.0).** Show saved BPF, event file and offload settings from `/api/settings` on entry and manual refresh. Read the newest `flow.bypassed` scalar from EVE stats with its sample time. Missing counts remain unknown. Explain queue bypass separately. Interface and capture counters have different scopes, so their difference cannot establish the fraction removed by the filter. |
| D462 | **Flow visibility (slice 8, v0.123.0).** Request up to 500 flow records from the last 24 hours through `/api/eve`. Direction needs valid counters for both directions and at least one packet. Count a record as TLS or QUIC only when Suricata names the protocol in `app_proto`. Report shares of records, with a separate denominator for direction. No inference from ports and no payload decryption. |
| D463 | **Home network pairs (slice 9, v0.124.0).** Match both endpoints of the same flow sample against saved HOME_NET. Count each distinct address pair once in either direction. The auto setting uses the three private IPv4 ranges in the Suricata installer. Missing settings or unusable addresses give no reading. |
| D464 | **Kernel drops (slice 10, v0.125.0).** Show the change in kernel drops divided by the change in kernel packets for the latest two stats records, with both timestamps. Skip resets and intervals without packets. Estimate the last hour from sums of packet and drop rates over matching buckets, reporting how many buckets contributed. |
| D465 | **TLS and QUIC volume (slice 11, v0.126.0).** For the same 24 hour sample of up to 500 flows, sum both byte counters from D75 only when both are valid. Show the fraction of these bytes in flows identified as TLS or QUIC and the number of records with both counters. No percentage for an empty or unsafe total. |
| D466 | **TLS server names (slice 12, v0.127.0).** Separately sample up to 500 TLS events over the last 24 hours through the EVE API. Count events with a nonblank string in tls.sni, including repeated names. Empty TLS objects count as unnamed. Mode shows only totals. A name alone cannot establish DNS over HTTPS. |
| D467 | **Rule review and coverage.** The owner approved the optional additions to sections 4.5, 4.7 and 4.8. Match the newest 500 alerts within seven days to current actions by SID through rules-describe in batches of 20. Count alerts separately for 24 hours. Deduplicate positive safe flow IDs across rules. Show unmatched alerts, missing IDs and the ten most frequent enabled drop rules. A historical rule version or a missing alert cannot be recovered. Rules by category uses the 200 largest classes from rules-facets. |
| D468 | **Interface and decoder checks.** Keep 2880 samples at 30 seconds. Old byte-only files have gaps for packet data. Average five minute buckets by timestamp. Probe capture adapters with ethtool under a shared one second timeout. The visibility score is the rounded percentage of six complete checks without increments over two stats records with packets. Check kernel drops, invalid packets, TCP gaps and the three memory counters. Omit the score on reset. A rate difference is not a measurement of BPF exclusions. Port hints and protocol events do not prove decryption. |
| D469 | **Fresh IDS installs and Settings.** Apply the D393 preset only for an initial install without a saved config. Explicit values win, including base defaults. Enable the application logs allowed by the schema plus anomaly, metadata and netflow. Keep frame and IPS drop tracing opt-in. Enable the 31 groups shipped with Suricata 8.0.8 alongside the two base groups and ET Open. Ring 8192, flow 256mb, stream 128mb, reassembly 512mb. Keep bypass and offloads unchanged. Full, Light and disabling adapter offloads stage changes for settings.edit users through normal validation and confirmation. Light selects the six base event types. |

**Tests for slice 2.** The panel tests cover unavailable readings, zero rates, partial failures, manual refresh and a late reply after leaving IDS. A development panel with a simulated sensor was checked at 1440, 768 and 390 pixels.

**Tests for slices 3 and 4.** Check overlapping and missing rule sources, time labels, interface reorder, resets, missing counters and long pauses. In a development panel, check the coverage rows, both 24 hour charts and the transition from unavailable rates to measured rates with simulated readings at 1440, 768 and 390 pixels.

**Tests for slices 5 and 6.** Check severity counts, age boundaries, missing and capped samples, duplicate addresses, ties and the five item limit. The development panel used seven sample alerts at 390, 768 and 1440 pixels. Choosing a rule and an address opened Events with each corresponding filter.

**Navigation regression (v0.123.0).** During browser checks a second navigation interrupted an animation and rejected its ready promise. A superseded transition skips screen startup and handles only its expected AbortError. A rapid navigation test checks that the final menu choice and URL agree and that the browser reports no script errors.

**Tests for slices 7 and 8.** Check saved and missing settings, disabled file logging, delayed replies after leaving IDS, zero and absent bypass counts, time boundaries, incomplete packet counters and an unclassified connection on port 443. The development panel displayed 71 TLS and 24 QUIC records among 180 flows at 390, 768 and 1440 pixels.

**Tests for slices 9 and 10.** Check automatic and explicit networks, IPv6 aliases, replies, missing data, resets, idle periods and gaps. Verify zero and five internal pairs in the development panel and 25 drops in 1000 packets at widths of 390, 768 and 1440 pixels.

**Tests for slices 11 and 12.** Check unequal flow sizes, missing and unsafe counters, empty TLS records, repeated names and time boundaries. Check the development panel with 95 of 180 flows identified as TLS or QUIC, 91.2% of the bytes and two TLS events, then remove one server name.

**Compatibility check.** The distribution replay caught missing arp and ldap EVE loggers on Suricata 7.0.3. Render the preset without those two types on 7.x, retaining the requested list for 8.x. Both templates and offline decoding were also checked locally with 7.0.10 and 8.0.8.

**Completion checks.** Verify default precedence, action parsing, class counts, SID batching, missing readings, duplicate flows, rate gaps, resets, persistence and explicit configuration changes. Replay two synthetic UDP datagrams offline in GRE and ERSPAN II through Suricata 8.0.8. The engine accepted the production, analysis and test templates and logged both inner source addresses with action allowed for a drop rule. GitHub CI repeats the replay using the distribution engine. Verify the panel with an isolated development sensor at 390, 768 and 1440 pixels. The simulation stages changes without applying them to a live network.

### 18.111 Task 95 — Rules v3 (v0.129.0)

The owner approved the keyword reader, alert fields and draft replay extensions under section 15. The change ships as one task under D458.

| No | Decision |
| --- | --- |
| D470 | **Editor data.** Build `/rules/templates.json` from the embedded JSON files in `panel/web/rules/templates`. Use sample values for insertion and tests. Gate templates by the sensor mode, plugin, GeoIP, JA3 and version information. The keyword reader runs the installed Suricata as the panel user. Offer completion and documentation when available. Restrict documentation links to the Suricata documentation site. |
| D471 | **Editing.** Start free local SIDs at 9001000 and wrap within 9000000–9999999. Advance an unchanged numeric revision when checking an edited rule with the same SID. Run the existing check after 600 ms of inactivity. Discard stale responses and require a successful check of the current text before saving. Map diagnostics in the appended draft back to local line numbers. Explain and edit supported single-line rules with up to two matches. Keep unsupported syntax in text mode. |
| D472 | **Alert counts.** The watchdog stores sparse UTC hourly buckets by SID for the current hour and 167 preceding hours. Report their sum and the elapsed bucket span since tracking began, capped at 168 hours. Coverage does not establish uninterrupted collection. Preserve these fields when merging with the EVE tail. Never infer a seven-day count from a lifetime total. |
| D473 | **Offline replay.** Send one rule of at most 16384 bytes without a SID list to `POST /api/ips/test`. Require both `tests.run` and `rules.edit`. Pass the draft on stdin to `ips test --rule-stdin`. Require a successful local check including Suricata before replaying the draft alone against the shipped capture. Leave the live rules unchanged. |

**Verification.** Exercise all 20 templates with the command fixture. Load the 19 samples independent of an external GeoIP database on Suricata 7.0.10 and 8.0.8. Suricata 7.0.3 ignores the keyword requirement and fails without the nDPI plugin. The standalone test checks the keyword list before loading either nDPI sample. GeoIP and nDPI matches remain dependent on the sensor. Check English and Russian in an isolated panel, including linked fields, form editing, validation races and layout at 390, 768 and 1440 pixels.

### 18.112 Task 96 — Alerts v2 (v0.130.0)

The owner approved both sets of contract changes under section 15. All tabs ship in one release.

| No | Decision |
| --- | --- |
| D474 | **Routing.** Use comma separated `event:channel` pairs. Events are sev1, sev2, sev3, crit, warn, device, check and backup. Channels are log, tg, mail, webhook and syslog. Panel stays on. An explicitly empty matrix means panel only. Migrate old channel lists and severity into routes and retain detailed messages on upgrades. Retain the old keys as migration inputs and for existing Settings dependencies. The saved matrix takes precedence. Keep DETECT_NOTIFY and DEVICE_NEW_NOTIFY as independent switches. |
| D475 | **Inbox.** The optional `range` in the API and `--range` in the CLI accept 1h, 6h, 24h and 7d. Return `range_count` using the larger of recent records and indexed hourly counts. Show active watchdog conditions across periods. Return `techniques` from the rule tags, `coverage` by enabled SID, `notes` from the last 500 decisions and `context` with endpoints, protocols, flow ID and nearby event counts. Same flow and host counts use the last 8 MiB of EVE. Group by the most recent source of each rule. Only when opted in, show up to 256 UTF-8 bytes from payload_printable. Never store payload in the index or notes. |
| D476 | **Delivery.** Use the sensor local clock for ALERT_QUIET_HOURS including periods across midnight. Severity 1 and critical bypass quiet hours. Track attempts per channel over a rolling hour and repeated identities with DETECT_NOTIFY_DEDUP_MIN. Record sent, failed, quiet, deduped and rate_limited in a private file `deliveries.jsonl` under the state directory. A test bypasses automatic limits and targets exactly one saved channel. Never log the transport response or secrets. |
| D477 | **Matrix.** Bundle Enterprise ATT&CK v20.1 with the MITRE licence and copyright under vendor/attack.json and display them in Settings under About and updates. Generate the catalogue with scripts/attack-snapshot.py from the upstream STIX release and ship it with panel updates. Count distinct technique tags per rule. Keep untagged alerts separate. Technique names retain the original catalogue language. |

The browser fixture checks the detail view, matrix drill down and all 48 channel cells. Test both languages and three widths with an isolated development panel. Use mocked transports for delivery checks.

### 18.113 Task 97 — Exceptions v2 (v0.131.0)

The owner approved the following extensions under section 15.

| No | Decision |
| --- | --- |
| D478 | New suppressions default to panel scope. A destination with a tracked source selects a pair. A replacement keeps its ID. Pause for 24 hours or renew for 30 days. Keep past intervals for event time matching and expired entries for review. Engine rate limits and existing threshold entries retain their behavior. Use IPS Allow only when bypassing inspection is intended. |
| D479 | POST /api/exceptions/preview returns hidden and total within the latest 8 MiB of EVE for 24 hours. GET /api/exceptions/suppressed?offset=0 runs exceptions suppressed with a row offset and returns size, counts and 25 newest first rows per page. Both require rules.edit. The internal exceptions mark reader takes alert JSON lines on stdin and returns matching IDs in order for the Events badge and filter. |
| D480 | The CLI and watchdog share a Python 3 matcher. Keep exceptions.json, suppressed.jsonl, suppressed-cursor.json and suppressed-counts.json under the state directory. Retain raw suppressed alerts for seven days and lifetime totals per exception. Notification eligibility estimates use the detection switch and severity before delivery limits. Import threshold lines as panel suppressions or engine limits. |

**Verification.** A browser session on the isolated panel checked preview, creation, opening the editor and pausing. The page fit at 390, 768 and 1440 pixels. The watchdog fixture processed a matching pair and a near miss twice, retained one suppressed hit and counted only the near miss in the alert index.

### 18.114 Task 98 — Tests v2 (v0.132.0)

The owner approved these contract changes under section 15.

| No | Decision |
| --- | --- |
| D481 | The catalogue runs bittorrent, https, packets, fresh, local, known, dns, http, icmp, ndpi, geoip, ips, disk, clock, cert and backup in order with all. Capture remains a separate mirror diagnostic. Delivery checks delivery-log, delivery-mail, delivery-tg, delivery-webhook and delivery-syslog are manual and require settings.edit and tests.run. Use the existing marked sender. Known skips unless TEST_KNOWN_ALERT=yes. Look for SID 2100498 from the [Suricata quickstart](https://docs.suricata.io/en/latest/quickstart.html). |
| D482 | Read up to 10000 entries from private tests-history.jsonl under the state directory, newest first, at most 90 days old. Each uses the existing timestamped result fields. List returns schedule, known, live, url and checks. Save at most 20 documents under /etc/dpistack/tests.d with an assigned custom- ID of 16 hex digits. Add and once take name, kind (http or dns), address, event, field, value and optional timeout in seconds (1 to 30, default 15). Match http.hostname, tls.sni or dns.rrname in new EVE records. Pin the resolved IPv4 destination for HTTP, refuse local metadata and loopback addresses and do not follow redirects. Custom checks use operator or admin and tests.run. Each run uses the existing audit paths. |
| D483 | TEST_SCHEDULE defaults to off. A time HH:MM installs dpistack-tests.timer and dpistack-tests.service using the sensor clock. The timer calls test scheduled, which adds saved checks to all. Failed runs use the check event of ALERT_ROUTES. The timer operates independently of WATCH_ENABLE. Disable it by setting off. |

**Verification.** Use isolated installer roots and simulated network tools for live probes. Check age limits, stale events, malformed input, the twenty check limit, the delivery route, and timer creation and removal. In Chromium, sign in, run a DNS check once, save it, run the saved check and remove it. Verify widths of 390, 768 and 1440 pixels. Set a daily time in the panel, inspect the rendered unit and turn scheduling off.

### 18.115 Task 99. Metrics v2 (v0.133.0)

The owner approved the contract extension in section 15. This replaces the fold of 18.91 on Metrics. Overview keeps its original charts.

| Decision | Contract |
| --- | --- |
| D484 | Keep the six original series and the Prometheus export. Add groups keyed by host, suricata, pipeline, traffic and alerts. Each maps names to series. A colon separates a name from its label. Each interval uses the mean of known readings except reload, which keeps the latest timestamp. Unknown buckets stay null. Save sparse readings as group/name keys in an optional extra array parallel to the samples in version 1 of metrics.json. Keep the 30 second tick, 24 hour retention and existing save schedule. |
| D485 | Host stays open. GET and PUT /api/me/prefs accept metrics_suricata, metrics_pipeline, metrics_traffic and metrics_alerts. The string 0 closes a section and 1 opens it. Default open per account. Threshold badges describe the latest bucket. Observed indicates a reading without a universal limit. Select a value for its chart. |
| D486 | Read Linux proc stat, loadavg, meminfo, diskstats, net/dev, uptime, numeric process directories and self/mounts, statfs on root and device mounts, sysfs block partition markers and available thermal zones. Use separate counter baselines per device. Skip the first interval and counter resets. No new privileged operation. |
| D487 | Count parsed EVE records before ring eviction within the existing reader limits. Cap interval labels and returned series per group at 512, label length at 64 bytes for events. Exclude the startup backlog from rates. Use completed flow bytes with the Traffic application decoder and local GeoIP lookup. Rank applications and countries by traffic across the range and show ten of each. NXDOMAIN uses replies with an rcode. Read Redis length from redis.eve_stream. Summarize up to the latest 4096 completed API requests per tick and count unexpired sessions without storing identities. |

The groups use these names. Byte counts use bytes, percentages use 0 to 100 and durations use seconds unless specified.

- Host has cpu, core by number, load1, load5, load15, memory, used, total, cache, free, swap, swap_used, swap_total, mount and inodes percentages and space free by path, read and write bytes/s and busy percentage by device, in and out bits/s plus packets, errors and lost per second by interface, uptime, processes and temperature in Celsius by zone.
- Suricata has kernel drop percentage, flows, engine_memory (reported flow, TCP and reassembly allocations), decoder invalid packets and gaps per minute, rules, failed, reload in Unix seconds and detect in microseconds when stats.detect.time_us exists. Use the original pps and drops alongside them.
- Pipeline has growth in bytes/hour, freshness by file modification time, events per second by type and redis length alongside eve_size and disk.
- Traffic has app and country in bits/s by application and country code, queries per second and nx percentage.
- Alerts and panel has severity per minute by severity number, p50 and p95 in milliseconds and sessions alongside original cpu and rss.

### 18.116 Config editor and CI (v0.133.1)

Two main branch runs lost YAML highlighting after previous visits to Configs. Delaying the first file response reproduced both duplicate editors and the wrong content under the selected filename.

| Decision | Contract |
| --- | --- |
| D488 | Each visit owns one editor. Destroy it on exit and discard pending reads from earlier selections and visits. Enable editing and saving only after the selected file loads. Load app.css in the shadow root for syntax colours. The browser check requires one editor and a fixture key with the expected token class and a colour distinct from plain text for each format. The interface test checks the content and If-Match header after a delayed response. The HTTPS notice check probes the disabled button at dialog opening so that slow interactions cannot exhaust the countdown first. No API changes. |

### 18.117 Flow and alert store (Task 100, v0.134.0)

The owner approved these contracts under section 15. With EVE enabled the service passes `-flow-store-dir /var/lib/dpistack/flow-store`, `-flow-store-days 30d` and `-flow-store-max 10GB` by default. Settings accepts positive whole units under D403 and stores compact values such as `12h`, `6w` and `500MiB`. Without the directory flag a standalone panel retains the live viewer. Disabling EVE stops indexing and access through the history API.

| Decision | Contract |
| --- | --- |
| D489 | The panel polls the active file first every two seconds and imports numbered or date-stamped rotations including gzip. It commits bounded batches to private `YYYY-MM-DD.sqlite` files in UTC, then replaces `offsets.json`. Replay uses the timestamp and a fingerprint of line content and end offset. Partial lines wait for a newline. Raw EVE records retain the exception mark and optional GeoIP country determined during import. |
| D490 | Drop oldest days first when the files exceed the byte limit. Within the age boundary or an oversized newest day, delete oldest rows and let SQLite reclaim pages. The estimate divides the smaller of free space and remaining budget by mean daily file size, including partial days. It is null without data. SQLite journals, checkpoints and the original logs need additional space. |
| D491 | Read matching day files sequentially newest first to avoid SQLite's limit on attached databases. Use bound parameters, a 15 second query timeout, RFC 3339 lower inclusive and upper exclusive bounds and a cursor on time and daily row ID. Keep the same filters for subsequent pages. An empty cursor ends paging. Limits are 1–500 with default 50. Invalid filters return 400. |

The history endpoint filters by exact address, either port, application or protocol, type, rule ID, severity, two-letter country and suppression state. Text, TLS name, domain and host use substring matching. The panel sends local calendar dates as UTC bounds. Events and global search use the history endpoint. Category and grouping act on the displayed page. Traffic reads flows, DNS and TLS for the chosen period and pages through flows. Existing consumers of `GET /api/eve` use the same store with `since` as the lower bound. SSE still follows the live file. The history can lag during initial import.

For T10 both drivers ran the same one-million-row synthetic flow benchmark on one core with Go 1.26.0, `CGO_ENABLED=0`, `GOMAXPROCS=1`, three indexes and 10,000 rows per transaction. Both used 100.46 bytes per compact row. ncruces/go-sqlite3 v0.39.0 inserted 60,685 rows/s and grouped bytes by source for the top ten in 1.071 s. modernc.org/sqlite v1.64.0 reached 67,096 rows/s and 1.228 s. Both met T10. The panel uses ncruces for its faster aggregate. Actual files include raw JSON and extra indexes, so capacity estimates use measured file sizes.

### 18.118 Events and EveBox parity (Task 101, v0.135.0)

The owner approved the three optional parameters for `GET /api/flow-store/events` under section 15. The existing `view` permission applies. There are no new endpoints, flags, config keys or installation defaults.

| Decision | Contract |
| --- | --- |
| D492 | `flow_id` selects an exact unsigned 64-bit decimal ID. `category` matches a case-insensitive substring in `alert.category`. Both default to no restriction. Apply filters before the limit and cursor. SQLite reads the JSON token as text to preserve IDs larger than the signed integer range. Day files acquire the expression index on write. Earlier files use the same expression without requiring a rebuild. |
| D493 | `raw=true` includes the stored EVE line without its line terminator as a string in `events[].raw` alongside `event`. The default is `false`. Raw JSON, individual copy and download, and JSON page export use the stored string. The viewer reads the original decimal token for large IDs in supporting browsers. Related events and rule history have their own cursors and per-page counts across retained days. The unindexed live viewer retains its bounded fallback. |
| D494 | Global search combines the documented fields with spaces. `flow_id:` and `suppressed:true` extend the line syntax. The first occurrence of a field wins and duplicates, invalid values and unknown keys are named. Quoting a whole word forces a text search. Free words form one substring. The URL fragment `#events?q=` carries the line. A new search resets prior fields. Clear filters clears the line, fragment query, grouping, dates and suppression selection. Manual filters persist across visits under D421. |

**EveBox parity checklist for one sensor**

| Capability | Panel action | Verification |
| --- | --- | --- |
| Inbox, archive and reopen | Alerts shows active items. Resolve archives a decision and Reopen restores it. | `tests/alerts.bats` resolve and cleared-alert cases, `panel/web/test/alertcenter.test.mjs` state actions |
| Escalate and comment | Assign the alert and record a note. Notes can also be added independently. | `tests/alerts.bats` assignment and ranged inbox cases, `panel/web/test/alertcenter.test.mjs` decision with note |
| Tags | Inspect rule-derived ATT&CK techniques and select a technique in the matrix. | `tests/alerts.bats` ranged inbox, `panel/web/test/alertcenter.test.mjs` unique tags and untagged totals |
| Global search and event list | Search fields, phrases, categories, date bounds and suppressed alerts. Share a search and clear it. | `panel/web/test/search.test.mjs`, `empty-states.test.mjs`, `panel/internal/api/flowstore_test.go`, `scripts/ui-check/check.mjs` |
| Original event and export | Open a row, copy or download the JSON, export a page to JSON or CSV. | `panel/web/test/events-workspace.test.mjs` raw and CSV tests, `panel/internal/flowstore/store_test.go` inspection test |
| Related events and rule history | Inspect the exact flow and SID across retained days and use Older matches. | `scripts/ui-check/check.mjs` compressed rotation with adjacent uint64 IDs, `panel/web/test/events-workspace.test.mjs` related events and SID statistics |

The panel reads the sensor's own EVE data and alert state. No EveBox server is required. Multiple sensors remain outside the scope under Q8. Task 108 owns the future change of installation defaults.

### 18.119 Traffic v2 (Task 102, v0.136.0)

The owner approved both additions under section 15.

D495. Suricata 8.0.8 with ndpi.so replayed tests/data/bittorrent.pcap. Alert, flow and netflow records included optional ndpi.proto (string), ndpi.encrypted (0 or 1) and ndpi.flow_risk (object keyed by risk ID with risk and severity strings). Missing metadata is unavailable. Use existing application fields and nDPI risk rule signatures as fallbacks.

D496. GET /api/flow-store/traffic requires view and RFC3339 from (inclusive) and to (exclusive), up to 366 days. Optional filters are direction (in or out against HOME_NET), app, country, encrypted (yes or no), alerts (yes), q (substring), sort (bytes, otherwise newest first) and offset (nonnegative, default zero). Repeat app or country to select multiple values. Values within a facet are alternatives. All selected facets apply together. Other parameters are single-valued. A page holds 100 Flows with decimal string IDs, related TLS, DNS, alerts, risks and active days. Count, Bytes, Encrypted (bytes), New (destinations), Hosts, Applications, Countries, Owners, Domains, TLS, Marks, AppCounts and CountryCounts cover the selected range. Buckets and alert markers use 48 equal intervals. Compare applications with the preceding equal interval. First seen means first in retained records. A report that exceeds the processing budget returns 413, an invalid range or filter 400 and a failed read 503. Without the store the endpoint returns available false and the panel uses its bounded live viewer. No installation defaults change.

**Traffic parity checklist for one sensor**

| Capability | Panel action | Verification |
| --- | --- | --- |
| Live and historical flows | Open Traffic, change the global range or the inclusive calendar dates, select oldest pages or sort by bytes, open a row and inspect its related events. | TestTrafficReport, TestTrafficPagingAndFacets and the retained Traffic DOM test |
| Hosts and applications | Compare peers, directional bytes, alerts, the sparkline and application trends. Open Network for the address. | TestTrafficReport and the retained Traffic DOM test |
| Countries and owners | Inspect remote peers by country and autonomous system when GeoIP data is present. | TestTrafficPagingAndFacets |
| DNS and TLS | Inspect first observations, NXDOMAIN shares, TLS versions, server names, JA3 and certificate warnings. | TestTrafficPriorDaysAndDNS, TestTrafficReport and traffic.test.mjs |
| Risks | Inspect native risk names and severity or matching rule alerts. | TestTrafficReport and an offline Suricata 8.0.8 replay of tests/data/bittorrent.pcap (one flow, 53 packets, 43120 bytes, two risks) |

The browser check in scripts/ui-check/check.mjs exercises tabs, flow detail and application selection. A loopback HTTPS build opened all six tabs and flow detail in Chromium with 146 flows, 15 hosts and seven countries from a private sensor snapshot. The installed v0.115.1 control program lacks exceptions mark, so the snapshot used the current CLI result for that operation. Packet download belongs to task 104.

### 18.120 Network v2 (Task 103, v0.137.0)

The owner approved these three contract changes under section 15 on 2026-12-20.

**D497. Inventory and labels.** The panel reads local hosts from HOME_NET and NET_SEGMENTS. The report returns Network (Assets, Pairs, Matrix, Segments and Live), Tags and, when available, Interfaces. The UTC interval includes from and excludes to. The maximum is 366 days. Bad parameters return 400, an excessive report 413 and failed reads 503. A panel without retained flows uses at most 10,000 live events. The map draws the 40 busiest pairs. One flow contributes both directions, with netflow as fallback. The report groups internet nodes by country. Optional EVE fields include dns.queries[].rrname, dns.answers[].rrname and rdata, DHCP hostname, assigned_ip and client_ip, TLS sni, and ether.src_mac and dest_mac. The capture defaults stay unchanged. Local IEEE oui.csv can supply a vendor. The panel never sends an address to a vendor database. The root-owned /var/lib/dpistack/assets.json maps IP addresses to up to 16 labels each. Tags and target names use 1–32 ASCII letters, digits, underscores or hyphens. The new assets.edit permission allows annotations without sensor administration.

**D498. Explicit monitoring.** Both lists start empty. A PUT replaces one named target and resets its results. DELETE takes Name. The panel keeps at most 64 total entries in /var/lib/dpistack/prefs/monitors.json alongside prefs.json, with 24 hours of samples per entry (maximum 2,880) and the most recent SNMP snapshot. An entry has Name, Kind, Target, Every (seconds, 30–3600, default 60), Threshold (1–20, default 3). ping uses the system ping command. tcp takes host:port. dns uses a hostname and Resolver. http and https use a URL without credentials, query or fragment and do not follow redirects. snmp uses UDP 161 with Version 2c (Credentials.Community) or 3 (Credentials.User, Auth and Privacy using SHA-256 and AES). The panel uses gosnmp, bounds the port table at 512, and omits rates until two compatible samples exist. Credential values travel on stdin, live only in /etc/dpistack/secrets.conf and never appear in HTTP replies, target snapshots or audit detail. New Go code lives in panel/internal/monitor, the API, ctl and flowstore packages. The UI module is network-report.js.

**D499. Monitor alerts.** The panel signals a transition after Threshold consecutive failures and on recovery or removal. The CLI serializes updates to /var/lib/dpistack/monitor-alerts.json. Source monitor and key monitor:kind:name work with the existing alert actions. A transition into failure invokes the monitor row of ALERT_ROUTES once. No external delivery is enabled by default.

**Review.** An isolated loopback HTTPS build opened all six tabs in Chromium with twelve fixture assets, two segments and a saved tag. A scheduled ping succeeded. An unavailable loopback SNMP device raised one warning. A temporary Net-SNMP agent then reported four interfaces and cleared the warning. No changes were made to the installed panel. Regression coverage includes network_v2.bats, TestNetworkInventory, API role and request tests, scheduler tests, network-report.test.mjs and the browser navigation in scripts/ui-check.

### 18.121 Packets on demand (Task 104, v0.138.0)

**D500. Capture.** The owner approved D407's size and file count in place of the earlier PCAP_RING_MB proposal. Suricata pcap-log uses normal mode and microsecond filenames under the private directory in 4.2. The defaults allocate up to 1 GiB when enabled. Mode alerts starts at the alerting packet. Mode all includes earlier packets if retained. Switching off disables export and leaves existing files on disk. Capture changes require applying Suricata settings.

**D501. Export.** The owner approved the 4.5 and 4.8 interfaces. Traffic resolves an exact sensor timestamp and unsigned flow ID in the store or the latest 500 live flows. The browser cannot provide filters or file names. The panel sends src and dst IP addresses, sport and dport, proto (TCP or UDP), start and end (inclusive Unix nanoseconds) from the matching event to the CLI. tcpdump matches both directions. The CLI clips by time, returning at most 64 MiB in 20 seconds. Downloads require a successful audit write before any bytes leave the panel. Failures include 400 for malformed references, 404 for missing bounds or packets, 413 over limit, 429 during another download and 503 for unavailable export or audit. Ring rotation and capture mode can yield partial flows.

Suricata 8.0.8 replay retained 53 packets in all mode and 44 in alerts mode. In a private HTTPS panel, Chromium downloaded all 53 packets byte for byte with the maximum uint64 ID. A changed port and an extra packet outside the time range were excluded. Audit recorded the flow reference.

### 18.122 Behaviour checks (Task 105, v0.139.0)

**D502. Detection.** The owner approved the settings in 4.3. The flow ingester signals a background reader after successful polls. Every 30 seconds it reads appended rows in the most recent hour. After restart it rebuilds windows from that hour, reads prior device and destination country history up to the configured lookback and skips findings before its saved cursor. Initial import establishes device and country baselines without first-seen alarms. The other five checks can flag events from the first hour of history. Settings refresh every five minutes. HOME_NET identifies local addresses, with private IPv4 ranges for auto. Short retention shortens the baseline. A country check needs a local GeoIP result.

Device tracks local endpoints and country tracks external destinations per local source. Scan counts distinct destinations. DNS counts long query names and ignores responses. Upload sums bytes to each external IP in decimal MB. Beaconing compares intervals for the same host, remote address, protocol and destination port against their mean. It needs at least three connections. Windows reset on a finding. Flow records take precedence over netflow records with the same ID and timestamp. TLS checks known versions below the configured minimum. Findings are indicators for investigation.

**D503. Inbox.** The owner approved source behaviour and keys behaviour:CHECK:HOST. CHECK is device, country, scan, dns, upload, beacon or tls. HOST is the local IP address. Each stdin item contains check, host, optional peer IP, time in Unix nanoseconds and value as a short string. The CLI keeps up to 50,000 recent findings for seven days, rejects invalid batches and ignores duplicate findings. Alerts list groups by key, with count_24h and range_count. The panel shows all seven checks, availability and the latest visible finding. The existing inbox handles states, assignees and notes. ALERT_ROUTES can include behaviour with the existing channels, quiet hours, deduplication and rate limits. No external route is added by default.

**D504. Exceptions.** The owner approved a behaviour selector on panel suppressions. The selector and SID zero together identify a check independently of numeric Suricata signatures. Existing host and pair scopes, 24-hour preview, suppressed log, counts, edit, pause and expiry apply. No engine rule is installed.

A loopback HTTPS build with fixture EVE data and local GeoIP produced all seven checks. Chromium opened the list, thresholds and the scan decision, previewed a host exception and saved it. One further matching scan was suppressed. The isolated watchdog recorded a log delivery.

### 18.123 Live panel corrections (v0.139.1)

**D505. Settings and diagnostics.** A restricted reconfigure validates its arguments before the fixed installer invocation. Only the child drops the panel dispatch markers. Validation stages the packet directory privately. Settings read the configuration once per listing and keep secrets separate. The audit wrapper forwards deadline control. IPS returns one empty list when nothing was blocked. The nDPI check parses a mandatory keyword against the installed configuration. Only the existing opt-in live replay may run the installed fixture through a transient systemd service with CAP_NET_RAW. The panel retains its socket restrictions.

**D506. Retained data.** Traffic and Network share a single report slot and a 45-second deadline including queue time. Each report charges raw bytes plus 1024 bytes per record against a 256 MiB budget. Packet export accepts only complete filtered records and tolerates a short final libpcap read only on the newest ring file. Earlier files and other errors still fail closed.

### 18.124 Scheduled refresh (v0.139.2)

**D507. Timer commands.** The rules service calls the installed dpistack rules-update command directly with a 30-minute start timeout. The command already locks, validates, reloads and restores the previous rules on failure. A service using the old shell syntax fails the step check even if its calendar matches. The existing GeoIP timer now reaches geoip update through the direct command dispatcher. Both calendars and configured data sources stay unchanged.

### 18.125 Panel capture diagnostics (v0.139.3)

**D508. Address lookup and history.** If the panel sandbox prevents the capture diagnostic from reading host addresses, a transient dynamic user with no capabilities and only AF_NETLINK runs a fixed ip -o addr show command. The panel retains its existing restrictions. A failed lookup discards partial results. The mirror diagnostic still requires traffic between other hosts. Following a cold-cache timeout on rotating disks, the event history, Traffic and Network routes now allow 90 seconds for reads including report queue time, with a 105-second write deadline. This supersedes the deadline in D506. The shared report slot and size limits remain in force.

### 18.126 Responsive panel layout (v0.139.4)

**D509. Text and controls.** English and Russian menus stay within the viewport when the header wraps. On short screens they can open above the trigger and scroll internally. Form actions wrap beside or below their field. Recent alerts stack on phones. Long values wrap within cards and wide user lists scroll inside their section. The time selector and search hints use compact labels. The Russian protection card translates the standalone IDS status. Resizing during a screen change can skip the crossfade without repeating the screen swap.

### 18.127 Task 106 AI server (v0.140.0)

**D510. Approved management and client contracts.** Section 18.107 point 12 and D397 apply. The session-only operator permission `ai.manage` is part of the operator and admin presets. GET /api/ai/tools, /api/ai/activity and /api/ai/proposals show policy, audited calls and proposals. PUT /api/ai/tools requires admin and accepts name, enabled and auto booleans. Only run_check (disk, clock or fresh) supports auto, off by default. POST /api/ai/proposals/{id}/{edit,approve,reject} requires the displayed revision and for edits a replacement args object. A change expires after seven days. Approval rechecks the owner, token and relevant permission. The panel stores ai-proposals.json next to prefs.json.

POST /api/security/tokens accepts kind ai, scope ai:read or ai:propose, days 1 to 365 (90 under mandatory 2FA) and optional addresses, a list of up to 32 IPs or CIDRs. The existing tokens create verb derives kind from --scope and accepts --addresses LIST, comma separated. The token can only access the AI endpoints, over HTTPS and at most 60 requests per rolling minute. The REST prefix /api/ai/v1 adds GET /flows/{id}, /top, /geo/{ip}, /rules/local and /exceptions and POST /proposals with tool and args. Arguments are strings in MCP and REST. GET /openapi.json describes the catalogue. External results are untrusted. No change runs directly under a token.

### 18.128 Administrator token management (v0.140.1)

**D511.** The installed administrator command dispatches `tokens` to the same control handler the panel uses. The normal root check, owner permissions, scope checks, address restrictions and audit still apply. The regression test invokes the installer entry point directly for creation, listing and revocation without the panel or verb-only environment.
