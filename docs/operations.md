# Operations

English | [Русский](operations.ru.md)

All commands run as root (`sudo dpistack ...`). `dpistack` without arguments opens the control menu; `dpistack help` prints the commands grouped by task.

## Gateway capture

Use a native IDS sensor with one LAN interface and a separate uplink. IPv4 and IPv6 default routes must use the same uplink when both exist. Keep management access separate from the LAN. Configure the addresses and return routes first. dpistack leaves NAT, routes and existing firewall policies in place. If the uplink uses IPv6 router advertisements, check that it retains its route while forwarding is enabled.

1. In Settings → Traffic capture, set `IFACES` to the LAN interface and `CAPTURE_TOPOLOGY` to `gateway`. Apply both together. The equivalent command for a LAN named `lan0` is `sudo dpistack settings set --apply IFACES=lan0 CAPTURE_TOPOLOGY=gateway`.
2. Verify management access and connectivity from a LAN client that uses the sensor as its router. In Components, press **Confirm gateway** or run `sudo dpistack mode-confirm` within 120 seconds. Check the countdown with `sudo dpistack mode status`.
3. Check Capture visibility on Network after client traffic reaches the sensor. If you skip confirmation or reboot before confirming, forwarding reverts. The selected capture interface stays in place. To stop forwarding later, apply `CAPTURE_TOPOLOGY=local` before changing interfaces or switching to IPS.

## Bridge capture

Use two dedicated Ethernet ports and a separate management connection. Leave both ports without assigned addresses, routes or another master. Keep them unmanaged by the host network manager. Connect the two sides of an inline path. Connecting both ports to the same switched network can create a loop.

1. With native Suricata in IDS mode, set `IFACES` to the two port names and `CAPTURE_TOPOLOGY` to `bridge` together under Settings → Traffic capture. For example, run `sudo dpistack settings set --apply IFACES=lan0,lan1 CAPTURE_TOPOLOGY=bridge`.
2. Check Network for `dpistack-br0` and verify traffic between clients on opposite sides. The saved port names let the boot service rebuild the bridge.
3. For IPS, use a Suricata build with NFQUEUE support and install nftables. Choose NFQUEUE, then enable IPS in Components. Check connectivity and confirm before the timer expires. The bridge queue handles forwarded IPv4 and IPv6 traffic on this bridge and leaves host traffic alone. If Suricata stops, traffic continues through the bridge.
4. To change the pair, return to IDS and apply `CAPTURE_TOPOLOGY=local` first. Removing the bridge breaks the inline path. Arrange an alternate connection before removal.

## Tunnel capture

Use this mode when a switch, router or Linux host can send a copy to the sensor over a trusted network. Keep the transport separate from the monitored port. A tunnel identifier does not authenticate or encrypt a mirror. Restrict incoming tunnel traffic to the approved sender. Allow room for the outer headers in the transport MTU.

1. In native IDS mode open Settings → Traffic capture, choose `tunnel` and enter the receiver and sender IPv4 addresses. For example, on a sensor that owns `192.0.2.1`, apply the following together.

   ```sh
   sudo dpistack settings set --apply CAPTURE_TOPOLOGY=tunnel CAPTURE_TUNNEL_TYPE=gretap CAPTURE_TUNNEL_LOCAL=192.0.2.1 CAPTURE_TUNNEL_REMOTE=192.0.2.2 CAPTURE_TUNNEL_KEY=42
   ```

2. Match the sender to the receiver. GRE carries IP packets. GRETAP and ERSPAN carry Ethernet over IP protocol 47. ERSPAN uses version 1 with sequence numbers and the same session ID and index. VXLAN carries Ethernet over UDP 4789. See the [settings reference](configuration.md) for identifier ranges.
3. For an authorized Linux sender run `sudo dpistack capture remote-script > mirror.sh` on the sensor. Review the script and transfer it to the sender. With full iproute2 and kernel support for the selected tunnel, clsact, matchall and mirred, run `sudo sh mirror.sh lan0` **on the sender**. Replace `lan0` with the port you administer. The script mirrors both directions and refuses a port with an existing clsact qdisc. It makes no persistent changes. Reapply after a sender reboot if needed.
4. Check `dpistack-tun0` on Network and run `sudo dpistack test capture` after traffic passes between other hosts. A tunnel can report link state `unknown` even while receiving. Check the counters and Capture visibility.
5. To stop the mirror run `sudo sh mirror.sh lan0 remove` on the sender. On the sensor apply `CAPTURE_TOPOLOGY=local` before changing the tunnel type, addresses or identifier.

## Getting help

- `dpistack help` the commands grouped by task, with the exit codes; `dpistack help --all` the flat reference with every option; `dpistack help settings` which of `settings set`, `reconfigure` and `config write` to use; `dpistack help ids` the component and config names.
- `dpistack <command> --help` the lines of one command, for example `dpistack rules-find --help`. Nothing runs.
- The two-word spelling works for the commands that have a hyphen: `rules update` is `rules-update`, `config read` is `config-read`, `mode confirm` is `mode-confirm`. The hyphenated names stay.
- Tab completes commands, components and config names once the shell has bash completion (the installer puts the file in `/etc/bash_completion.d/dpistack`; a new shell picks it up).
- A mistyped command prints a "did you mean" line before the usage.

## State and control

| Command | Action |
| --- | --- |
| `dpistack status [--json]` | the state of the components; without `--json` also a comparison of every install step with the config |
| `dpistack start\|stop\|restart <component>` | control a component |
| `dpistack reload suricata` | reload the rules without stopping |
| `dpistack logs <component> [-n N] [--follow]` | the component log, N up to 1000 |
| `dpistack health [--json]` | one watchdog run |
| `dpistack test bittorrent\|https\|dns\|http\|icmp\|all [--json]` | check tests |
| `dpistack test capture [--json]` | Check whether the sensor sees traffic between other hosts over the last 15 minutes. **Network → Capture visibility** shows the watchdog's latest result and check time. A warning means only this host's traffic, broadcast or multicast was seen. No usable events means the result is unknown. |
| `dpistack diag` | a report for troubleshooting: platform, versions, config without secrets, services, logs |
| `dpistack version` | the bundle version |

Components: `suricata`, `evebox`, `ntopng`, `redis`, `victoriametrics`, `prometheus`, `node_exporter`, `grafana`, `panel`, `watch`, `rules`. The storage, `node_exporter` and `grafana` exist only when selected. Components in Docker are controlled with the same commands.

## Settings

| Command | Action |
| --- | --- |
| `dpistack settings list [--json]` | every setting with its current value; secrets are shown as "set" or "not set" |
| `dpistack settings check KEY=VALUE...` | a check without writing: errors, the weight of the change, busy ports (JSON) |
| `dpistack settings set [--apply\|--apply-heavy] [--confirm-access] KEY=VALUE...` | write and apply |
| `dpistack settings secret KEY` | write a secret (the value comes from stdin) |
| `dpistack settings job` | the progress of a heavy apply (JSON) |

`KEY=VALUE` pairs can be passed as arguments or line by line on stdin (the panel does it this way: values such as a BPF filter contain characters that the argument check does not let through; the schema rules check them anyway). Without `--apply` the change is only written. A light change with `--apply` applies at once; a heavy one needs `--apply-heavy` and runs as a separate `dpistack-apply` job that `settings job` follows. Changing `ACCESS_MODE` to a wider access needs `--confirm-access`. A busy port is refused with the process and a free port named.

`dpistack reconfigure --light [--dry-run]` applies the current `dpistack.conf` without questions and for light changes only; heavy ones end with code 3.

## Config files

```
dpistack config-read suricata.yaml
dpistack config-write suricata.yaml --check < new.yaml     # a check only
dpistack config-write suricata.yaml --apply < new.yaml     # check, backup, apply
dpistack config-revert suricata.yaml                        # restore the latest copy
```

Names: `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `dpistack.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`. The installer does not overwrite a hand-edited file without `--force`. The rendered `suricata.yaml` is checked with `suricata -T` before it is written, and its `suricata-version` key matches the series of the installed Suricata.

## Rules

In **Rules → Custom rules**, place the cursor where you want a rule and choose **Insert**. Tab visits the fields and Esc ends editing the fields. Hover over a template to preview it. Unavailable templates show which feature is missing. Use Ctrl+/ to comment a line. Keyword hints depend on the Suricata installation available to the panel.

The editor checks the file after a short pause. Check the proposed SID and revision in **Diff**. The form handles common rules with up to two matches. Edit other syntax as text. **Test with a capture** checks the current rule and replays it alone against the bundled capture without saving. This requires both rule editing and test permissions. A rule can be valid even when the capture contains no matching traffic.

Expand the seven-day alert table to see counts by line and SID. The hours column shows the span of indexed history, including any gaps in collection. A dash means the reading is unavailable.

```
dpistack rules-update                         # suricata-update with a rollback if suricata -T rejects the set
dpistack rules-sources list [--enabled]       # enable|disable|add-url|remove <name>
dpistack rules-group enable|disable|drop|alert <group>
dpistack rules-sid enable|disable|drop|alert <sid>
dpistack rules-search <query>                 # up to 50 rules by sid or text
```

**Blocking.** `rules-sid drop <sid>` and `rules-group drop <group>` make a rule or a group drop instead of alert (`alert` takes it back); they edit `drop.conf`. A host or a network is blocked with `dpistack ips block add <address[/prefix]> [--days N] [--note TEXT]` and allowed with `dpistack ips allow add ...`; `list`, `remove <address|sid>` and `prune` work on each list. A drop rule only alerts while Suricata is in IDS mode (`dpistack mode ips`). An allowed address is never blocked, even by a block of the whole network.

The rules update timer is turned on with the `RULES_UPDATE` key, the schedule is `RULES_UPDATE_CALENDAR`.

## Capture interfaces

```
dpistack iface list
dpistack iface add eth1
dpistack iface remove eth1       # the last interface cannot be removed
```

## IPS mode

Open **Mode** under **Protect** to see whether Suricata is watching (IDS) or can block traffic (IPS). The old `#ips` link opens `#mode`. Users with permission to manage IPS can switch here or on Components. Both screens share the confirmation countdown.

In IDS, **Capture** lists monitored interfaces and packet rates. Capture drops mean the sensor missed packets. **Detection** shows rule counts. **Capture visibility** shows the latest watchdog report when available. Choose **Check again** to refresh the readings. Missing samples appear as **No data**.

**Detection coverage** shows the merged rules, local rules and each source. Read the bar from left to right for enabled, disabled and unloaded rules. Sources can overlap, so adding their counts can count the same rule twice. The last column shows when the merged set changed or the source was fetched.

**Alerts in the last 24 hours** counts Suricata alerts by severity. The panel retains up to 500 recent alerts. On busy sensors the counts may cover only part of the day.

The two lists rank up to five rules and five addresses by alert count. Each address counts once per alert, whether it sent or received traffic. Select a rule number or address to copy it or search Events.

**Inspection limits** shows the saved packet filter, event file settings and offload policy. A blank filter admits all packets that reach the capture interface. The latest bypass counter appears with its sample time when available. Choose **Check again** after saving settings.

**What IPS might have blocked** compares up to 500 retained alerts from the last seven days with drop rules enabled now. A rule may have changed since the alert. The table counts distinct usable flow IDs and source addresses. One flow can match several rules, so the total can be smaller than the sum of the rows. Unknown rules and unusable IDs are reported separately. Review the rules before switching. IDS leaves traffic untouched.

**Rules by category** shows enabled and disabled counts for up to 200 categories of the merged rule set. The interface charts use five minute averages from up to 24 hours of samples. Interface drops are counted by the host. Suricata reports kernel drops for the sensor as a whole.

**Visibility score** gives equal weight to six checks over the last two stats events. The checks cover kernel drops, invalid packets, TCP gaps and three memory limits. A score of 100 means none increased. Missing counters, resets and idle intervals give no score. The rate gap compares interface and sensor readings with different sampling times. It cannot tell you exactly how much a BPF filter removed. Check the mirror, gateway, bridge or tunnel if expected traffic is missing. Port 853 is a clue to encrypted DNS. HTTPS traffic alone cannot confirm DNS over HTTPS.

**IDS settings.** Fresh IDS installations with no previous configuration enable the supported application logs and shipped rule groups, use a ring size of 8192 and set flow, stream and reassembly limits to 256, 128 and 512 MB. Suricata 7 skips the unsupported arp and ldap loggers while retaining the saved selection for version 8. Explicit settings take precedence. Existing installations retain their configuration. The example configuration lists the base values, so using it as an input also overrides these presets.

In Mode, choose **Log and detect everything** to stage the full preset while keeping custom groups, sources, log types and larger buffers. Check disk space, available memory and expected alert volume. **Light profile** reduces file event types to alert, flow, DNS, TLS, HTTP and stats. **Disable packet offloads** stages a separate change on native sensors. It takes effect on service restart. None of these presets changes the capture filter or queue bypass. Review the diff, check and apply in Settings.

**Flow visibility** uses up to 500 recent flow records from the last 24 hours. The direction check needs packet counts in both directions. If expected replies are absent, check the mirror and return route. The TLS and QUIC share uses all sampled flows and counts only protocols identified by Suricata. Each record carries equal weight in the flow share. The byte share counts bytes in both directions for flows with both counters. A large transfer can account for most of the bytes even when few flows use TLS or QUIC. No traffic is decrypted.

A separate sample of up to 500 TLS events over 24 hours shows how often the log includes a server name (SNI). Each event counts once, even if a name repeats. A missing name does not rule out TLS. The panel cannot confirm DNS over HTTPS from a name alone.

Mode counts distinct pairs of addresses inside the saved `HOME_NET` in the same flow sample. Replies count with the original pair. A zero means the sample contains usable addresses but no matching pair. The `auto` setting uses 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16.

**Capture quality** shows packet and drop rates across the sensor for the last 24 hours. The interface table tracks incoming packets separately. Leave Mode open for two readings to see rates. A dash means no rate can be calculated yet. If losses continue, check interface errors and CPU load before increasing capture buffers.

The latest drop percentage uses the difference between the two most recent kernel counters for drops and packets. Check the timestamps before treating it as current. A reset or an interval without packets gives no percentage. The estimate for the last hour uses the sum of drop rates divided by the sum of packet rates for intervals with both readings.

By default Suricata works as IDS: it watches traffic and blocks nothing. `dpistack mode ips` turns it into IPS: through NFQUEUE (`IPS_METHOD=nfq`, rules in a separate `DPISTACK` chain that is restored at boot) or with pairs of interfaces (`afpacket`). The rules use `--queue-bypass`, so stopping Suricata does not cut the network. The switch must be confirmed with `dpistack mode-confirm` within 120 seconds (`--confirm-timeout`, 10 to 3600): otherwise the mode goes back to IDS by itself and the rules are removed. `dpistack mode status [--json]` shows the mode, the method and the countdown. Other people's chains and rules are not touched; traffic is blocked by your rules with the `drop` action (`drop.conf`), none are created for you.

## Watchdog and alerts

The `dpistack-watch` timer checks, every `WATCH_INTERVAL_SEC`, the services, the ports, the freshness of `eve.json`, packet drops, the disk space and the age of the rules (the `WATCH_*` thresholds). A failed component is restarted at most three times an hour (`WATCH_AUTORESTART`).

**Alerts → Inbox** follows the selected period. Open an alert to see its context or add a note. The latest 8 MiB of events supply nearby activity. Counts combine that tail with hourly index data and can be partial. **ATT&CK matrix** counts only explicit technique IDs. Select a cell to see the corresponding alerts. **Rule coverage** counts enabled rules. Set `EVE_ALERT_PAYLOAD=yes` only if the sensor may record private data. The preview shows at most 256 bytes.

**Notifications** always keeps the panel on. Set `ALERT_ROUTES=crit:log,warn:log,sev1:mail` to log watchdog issues and email severity 1 alerts. Choose **Review in Settings**, check the diff and apply it. Set channel credentials separately in Settings. Keep `DETECT_NOTIFY=yes` for detections and `DEVICE_NEW_NOTIFY=yes` for new devices. Upgrade converts the old channel and severity lists automatically.

Set `ALERT_QUIET_HOURS=22:00-07:00` to allow only critical and severity 1 messages overnight in sensor time. Leave it empty to disable quiet hours. `ALERT_MESSAGE` accepts short or detailed. Each channel uses `DETECT_NOTIFY_MAX_PER_HOUR` and `DETECT_NOTIFY_DEDUP_MIN`. Test sends a real message through the selected saved channel. Check the last 50 results here or run `dpistack alerts deliveries --json`.

## Metrics
## GeoIP

The panel and the commands can show the country, the city and the network (autonomous system) of an address. The databases for that are files on this host, so no address is ever sent anywhere to be looked up, and nothing has to be entered: the default source, DB-IP Lite, needs no account and no key.

`dpistack geoip status [--json]` says which databases are on this host, which source each came from, how old they are and what the last update said. `dpistack geoip update` downloads them, checks that each one is a complete MaxMind DB file, and switches to the new set with one rename, so a reader sees the old files or the new ones and a failed download keeps the old ones. The files are in `GEOIP_DIR` (`auto` is `/var/lib/dpistack/geoip`), under `current/country.mmdb`, `city.mmdb` and `asn.mmdb`.

Each of the three databases has a source of its own: `GEOIP_COUNTRY_SOURCE`, `GEOIP_CITY_SOURCE` and `GEOIP_ASN_SOURCE`.

| Source | What it is | Account | Kinds |
| --- | --- | --- | --- |
| `dbip` (default) | DB-IP Lite, monthly, CC BY 4.0 | none | country, city, asn |
| `open` | IPtoASN through the ip-location-db releases, public domain, daily | none | country, asn |
| `maxmind` | GeoLite2 | a licence key: `dpistack settings secret GEOIP_MAXMIND_KEY` | country, city, asn |
| `custom` | an address of your own in `GEOIP_CUSTOM_URLS` | as that server wants | any |
| `off` | this kind is not kept | | |

A database of your own is connected with `GEOIP_CUSTOM_URLS=country=https://example.org/country.mmdb.gz,asn=https://example.org/asn.tar.gz` and the source `custom` for those kinds. The address may be a plain `.mmdb` file, a `.mmdb.gz` file or a `.tar.gz` archive with an `.mmdb` file in it, and it must use https. A licence key is only ever needed for `maxmind`; it goes to the download server over HTTPS and is never in a command line or a message. `GEOIP=off` switches the feature off.

The databases download and renew themselves. The install and every reconfigure fetch them when they are missing or when a source was changed (a host without a network only gets a warning), and a systemd timer, `dpistack-geoip.timer`, renews them (`GEOIP_UPDATE=on`, `GEOIP_UPDATE_CALENDAR=weekly` by default, with a random delay of up to an hour). `GEOIP_UPDATE=off` leaves the renewal to `dpistack geoip update`. The watchdog check `geoip.age` warns when the databases are 45 days old or when the last update failed, and is critical at 90 days.

The panel reads the databases itself (`-geoip-dir`, set by the install when `GEOIP=on`) and answers `GET /api/geoip?ip=a,b,c` with the country (a code, which the screen names in the language of the user), the city and the owner of the network, `private: true` for an address that is not on the internet, and the age and sources of the databases. At most 100 addresses are asked at a time, and nothing is sent anywhere: each lookup is a read of a local file. A set of databases that is replaced while the panel runs is picked up within half a minute. What a screen shows beside an address is a setting: `GEOIP_SHOW` is the default for the whole panel and each user can change it for themselves.

Where the panel shows it: the Overview (the busiest remote addresses and the latest alerts), Events (a line under each event that has an address outside this network), and the connections list of Traffic (a column, "Remote end"). Components has a card, "GeoIP databases": the source of each database, whether it is open, how old the set is, the last error of an update and the notices that the sources ask for; it hides when `GEOIP=off`. The card has an "Update now" button that runs `dpistack geoip update` (the same as the timer; it needs the right to control components). History has a "Countries" section: the busiest addresses of the day or week outside this network, added up by country (the watchdog keeps up to 200 such addresses per day with `HISTORY_ENABLE=yes`; the report names the 50 biggest). The section is shown in the modes that show a country. Where an address is private the screens say so and do not look it up.

Other programs: after each update the files are also put, under the names `GeoLite2-Country.mmdb`, `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb`, in `/var/lib/GeoIP`, where ntopng looks for them (a hard link, so they take no more room; ntopng reads them when it starts, so restart it to pick up a new set). A file of that name that this verb did not write (from the `ntopng-data` package or `geoipupdate`) is never replaced; the verb says so. For Suricata, `geoip-database` in `suricata.yaml` points at the country file when Suricata was built with GeoIP2 (`suricata --build-info`) and runs on the host, and stays a comment otherwise; a source build adds `--enable-geoip` and `libmaxminddb`. `dpistack status` ends with `suricata_geoip`: `active`, `pending` (the file is there, run `dpistack reconfigure` so that `suricata.yaml` takes it), `no-database`, `unsupported` (this Suricata has no GeoIP2), `container`, `absent` or `off`.

DB-IP Lite is licensed CC BY 4.0: IP Geolocation by [DB-IP](https://db-ip.com). `dpistack geoip status` prints the notice that the sources in use ask for.

## The metrics stack

Each part is its own choice, in the quick install, on the Settings screen or with `dpistack settings set`:

| Part | Key | What it does |
| --- | --- | --- |
| storage | `METRICS_BACKEND=victoriametrics\|prometheus` | keeps `METRICS_RETENTION` of data and scrapes the panel's `/metrics` |
| node_exporter | `NODE_EXPORTER_ENABLE=yes` | host metrics on port 9100; a `node` job is added to the storage's `scrape.yaml` |
| Grafana | `GRAFANA_ENABLE=yes` | dashboards on port 3030; with a storage it is provisioned as the default data source; the first login is `admin`/`admin` |

`*_RUNTIME` picks the host or Docker for each part. All of them listen where `BIND_ADDR` and `ACCESS_MODE` say; none is proxied by nginx. Native binaries come from the projects' releases: node_exporter and the storages with a pinned sha256, Grafana with the checksum published by the vendor next to the tarball. Turning a part off stops it and keeps its data.

## Backups

Before every config write through `config-write` and `settings set` a backup is made; `config-revert` restores the latest one. Component data (rules, EveBox, ntopng, metrics) lives in its own directories and is removed only by `uninstall --purge`.

### Backup archives

`sudo dpistack backup create` packs the configuration into one `tar.gz` in `/var/lib/dpistack/archives/` (`--out FILE` writes it elsewhere): `dpistack.conf`, `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf` and `users.json`, whichever exist, with a manifest of the program version and the sha256 of every file. Logs and `secrets.conf` are not included: enter the secrets again on a new host. `uninstall` removes the state directory, so copy an archive off the host with `--out` or the Download button of the Backups screen.

```
sudo dpistack backup list
sudo dpistack backup verify dpistack-backup-20261104T100000Z.tar.gz
sudo dpistack backup restore dpistack-backup-20261104T100000Z.tar.gz --dry-run
sudo dpistack backup restore dpistack-backup-20261104T100000Z.tar.gz
```

`verify` fails when a byte of a file changed or the archive holds anything the manifest does not name. `restore` verifies the archive, checks the restored `dpistack.conf` against the schema and the restored Suricata files with `suricata -T`, and only then replaces the files; if any check fails nothing changes. The replaced files are kept in `/var/lib/dpistack/backups/`. `--dry-run` shows what would change (the accounts in `users.json` are not shown). After a restore run `sudo dpistack reconfigure`. The Backups screen (permission `backup.manage`, admin only by default) does the same, and a restore there always shows the difference first.


## Scheduled and custom checks

Choose a daily sensor time in Tests or set `TEST_SCHEDULE=04:00`. Set it to `off` to remove the timer. Installation still checks only BitTorrent and HTTPS. Running `dpistack test all` also sends DNS, HTTP and ICMP probes. Only `TEST_KNOWN_ALERT=yes` permits a request to `http://testmynids.org/uid/index.html`. Delivery tests are manual. Scheduled runs include saved checks and route failures through the `check` event in Alerts.

An operator or administrator can run once or save up to 20 checks with a timeout of 1 to 30 seconds. For HTTP or HTTPS use a hostname without a port, credentials or query. The check looks for a matching new EVE event. Substitute `once` for `add` to run without saving.

```sh
printf '%s\n' '{"name":"Example","kind":"dns","address":"example.org","event":"dns","field":"rrname","value":"example.org","timeout":15}' | sudo dpistack test add
sudo dpistack test list --json
sudo dpistack test history --json
```
