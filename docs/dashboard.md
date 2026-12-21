# Control panel

English | [Русский](dashboard.ru.md)

The web panel shows the state of the stack and lets you control it without the command line. The default address is `http://127.0.0.1:9800` (see "Access" in [deployment.md](deployment.md)). Signing in with a password is required; the password is stored as an argon2id hash, and you can change it with `dpistack panel-passwd` or in the control menu.

The interface is responsive: on a wide screen the navigation is on the left, on a narrow one it is a floating bar with a menu that opens over the whole screen. The page loads no external fonts, scripts or images (the Geist fonts and the Phosphor icons come from the panel itself) and works on a network without internet access.

## Look

The panel is one console in Material Design 3, in a light and a dark theme. A sidebar in groups (Overview, then Detect, Insights, Protect, Verify, Platform and Admin; it collapses to icons), a top bar (the search box, the time range, the help menu, the account menu, the GitHub link, the version, the language menu and the theme switch), and cards. The top bar and the sidebar are glass: a translucent fill that blurs what scrolls under it. The Overview shows the health banner, four state cards, ring gauges for CPU, memory and disks, the interfaces, traffic charts, alerts by severity and the components. Charts show the values under the pointer, you can drag over a stretch to zoom and double click to reset. Things move only as an answer to what you do (a screen cross fades, a dialog comes in), and nothing moves under `prefers-reduced-motion`.
## Theme

The button with the sun, the moon or the screen in the top bar, and on the sign-in page, opens a small menu of three themes: the system's (the default: the panel follows the light or dark setting of the computer), light and dark. A click on the button only opens the menu; the theme changes when one is chosen. The choice is kept in the browser. Under `prefers-reduced-transparency` the glass becomes solid.
 The theme, the language and whether the system block of Overview is open are kept for the signed-in user on the server (`prefs.json`, beside the audit log's directory), so a second browser or a cleared one opens as the user left it; the browser keeps its own copy too, so the page is painted before the sign-in is known. A server that cannot be reached changes nothing, and an account that is deleted loses them. They are looks, so they are not part of a backup.
## Language

The panel is available in English and Russian. The globe button in the top bar, and on the sign-in page, opens a small menu of languages; a click on a language changes it and closes the menu, and the code beside the globe shows the language that is on. The choice is kept in the browser. On the first visit the language of the browser is used: a Russian browser gets Russian, anything else gets English. Dates and numbers follow the language too.

Everything the panel itself writes is translated: screens, buttons, messages, questions and the errors of the API. Text that comes from a program is shown as that program wrote it: log lines, the output of the checks and of `dpistack` commands, the descriptions of Suricata rules, and the details that the watchdog reports. The command line, the installer and the logs stay in English.

## Finding your way

- **Search box**. Press `/`, type a query and press Enter. Try `src:192.0.2.1 port:443 app:tls`. Events opens with the matching filters. Copy the page address to share the search line. The recipient needs access to the panel and uses their own time range.
- **Time range** (top bar): one period for the chart of the Overview, Events and Metrics: last hour, 6 hours, 24 hours or 7 days. A screen without that period shows the nearest longer one (Metrics keeps 24 hours). "Each screen" lets every screen keep its own.
- **Values you can click:** an address, a domain, a rule number or an application in an open event, and the remote addresses of the Overview, are buttons. One click opens a menu to search the events for that value or to copy it.
- **Help:** the `?` button opens a menu with the guided tour (shown once at the first sign in of an account), the page tooltips on or off, and a link to this documentation. A small `?` beside a heading shows what it means.
- **Preferences** (Account, tab Preferences): language, theme, start screen, time range and tooltips, kept with your account in every browser.

## The HTTPS notice

When the dashboard is opened over plain HTTP (the address starts with `http://`), a pop-up over the page recommends HTTPS: the password and the session would travel unencrypted. The page behind it is slightly blurred. Its button, "I understand", counts three seconds down and works only after that; Escape and a click outside do not close it. It comes back each time the page is loaded again, so a reload shows it again, and it is not shown at all when the page was opened over HTTPS. The panel itself serves HTTPS only, so the notice appears when something in front of it answers over HTTP, such as a proxy; turn TLS on there.

## Screens

| Screen | What is on it |
| --- | --- |
| Overview | the overall status of the stack, the state of the components, key figures; the busiest addresses outside this network with their country, city and the owner of the network (a menu on that block chooses how much is shown, and `GEOIP_SHOW` is the default for those who have not chosen), and the same line under the other end of each latest alert |
| Network | capture chain, map, assets and tags, interfaces, segments, monitors and SNMP devices |
| Traffic | devices, applications, domains and connections from the newest `flow`, `dns` and `tls` events, with a filter, a detail view of one device and a link to ntopng; read only |
| Components | start, stop and restart of every component, **Why?** on a part that does not run (its state and the last lines of its log), the IDS/IPS mode with a confirmation and a countdown, capture interfaces |
| Settings | every `dpistack.conf` setting and the secrets, a strip above them with the counts (settings, changed, staged, risky) chips on each setting that say what a change does (instant, restart, rebuild), an icon on each category, a dot on a setting that differs from its default, a Reset to default button and, in the details, links to the screens that show the setting; the last category, About and updates, shows the build and whether a newer release exists, and opens the Build info window to update |
| Configs | an editor for `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`; check, save with a backup, roll back, and Saved versions: every version that was saved, to compare with the editor (a line with `-` is only in the saved version, `+` only in the editor) or to put in the editor |
| Rules | rule sources, groups, single rules by sid, search, an update with a rollback on error; the counts per rule source (total, enabled, disabled), the history of updates, a search by category, source, state and text (disabled rules included), an editor for `local.rules` with a check (no rule, no sid, a sid used twice or by the rule set, `suricata -T`) and the earlier versions of the file with a comparison A save is refused with 409 when the file changed since it was opened (the editor sends the version it read as `If-Match`); reload and make the change again. |
| Exceptions | New suppressions hide alerts in the panel. Suricata still records them and IPS still drops matching packets. Preview the last 24 hours within the latest 8 MiB of EVE before saving a source, destination, pair or rule. Review entries expiring within seven days, renew for 30 days or pause for 24 hours. The private suppressed log keeps seven days of alerts. Import treats suppressions as panel entries and applies rate limits to the engine. Existing engine entries stay in place. IPS Allow bypasses inspection and leaves no alert log. |
| Logs | component logs with live following |
| Events | events from `eve.json`: filters by address, rule number, category, protocol, severity, domain and time; grouping by rule, address or category; the events of one flow; the history of one rule; export of what is shown as JSON or CSV; Create exception for an alert. The filters other than type, text and time work on the newest events that were loaded (at most 500) |
| Metrics | charts of the Suricata statistics and the state of the host |
| Tests | Browse checks, compare the last ten results, inspect up to 90 days of history and set a daily schedule. Operators and administrators can add custom HTTP and DNS checks. |
| Alerts | watchdog messages and delivery channels; the Alert Center lists the alerts with a state (new, acknowledged, snoozed, resolved) and an assignee: take an alert, give it up or take it over, and filter by mine or unassigned (`dpistack alerts assign`, `unassign`, `list --assignee`) |
| Security | tabs: the security check of the panel and the host (access mode, default ports, rule files, secret files, accounts that do not sign in, TLS and the second factor) and, for a user who may manage users, Users and roles; a note recommends HTTPS while the page is open over plain HTTP |
| Account | tabs: Profile (name, role, permissions and second factor, read only), Sign in (password and second factor), Sessions, Tokens, Sign in history, Preferences and My activity (your own last 50 entries of the audit log, for every role) |

## Searching event history

Open **Events → Event history and disk use** to see the oldest and newest event, daily rows, storage and estimated time to the disk limit. A partial day can make this estimate optimistic. The table uses UTC. Date filters in Events and Traffic include both selected days in your local time.

Try `src:192.0.2.1 port:443` in global search. Use **Older events** to page back. In Traffic choose dates, select **Show period**, then **Older flows**. Each page contains up to 500 records per type. Live following uses the active log. Importing rotations can take time.

In Settings, `FLOW_STORE_DAYS` defaults to `30d` and `FLOW_STORE_MAX` to `10GB`. Enter whole units such as `12h`, `6 weeks` or `500 MiB`. Whichever limit is reached first removes the oldest data. Keep space for the original logs and temporary SQLite files.

### Investigating an event without EveBox

Search accepts `src:`, `dst:`, `ip:`, `port:`, `host:`, `country:` (two letters), `app:`, `sni:`, `domain:`, `flow_id:`, `sid:`, `sev:` (1–3), `category:` and `suppressed:true`. Use each field once. An address, a six- to nine-digit rule number or a domain also works alone. A quoted word like `"bad.com"` searches event text. To search a category use `category:"Possible Leak"`. Free words form one phrase. The panel lists ignored terms.

Open a row to inspect, copy or download its original JSON. **Related events** matches the full flow ID. **History of this rule** shows the time span and most frequent endpoints for one page. Use **Older matches** to continue. JSON and CSV exports cover the displayed page. **Clear filters** resets the search. In Alerts, resolve to archive, assign with a note to escalate, or select a rule’s ATT&CK tag to investigate similar alerts. These views work on one sensor with EveBox switched off.

## Reading Metrics

Host stays open. Expand or collapse Suricata, Pipeline, Traffic, and Alerts and panel independently. The panel saves each choice for your account. Choose a value to see its detailed chart. Use the question mark for help interpreting the reading.

The panel samples every 30 seconds and keeps 24 hours. A dash means a sample is unavailable. Rates need two readings after a restart. Traffic reflects completed flows and country labels require GeoIP. The engine memory tile sums reported flow, TCP and reassembly allocations. Detection time appears only when the engine reports it. For longer history of exported metrics, configure `METRICS_BACKEND` and Grafana.

## The Settings screen

The screen is built from the settings schema that the program itself serves, so it shows exactly the keys the installed version knows: what used to be split between the installer and the control command is now in one place.

- Settings are grouped: traffic capture, components and installation, events and storage, rules, access and ports, metrics, watch and alerts, test checks. Each setting has a short description. The main settings are visible at once, the rest appear with the "Advanced settings" switch.
- The field fits the type of the setting: a list for enumerations, a number with bounds for integers, text for the rest. Obvious errors show at once, the final check is done by the server.
- **Check** writes nothing: it shows the errors by key, the weight of the change and the busy ports. **Apply** checks, writes and applies; **Reset** brings back the entered values.
- The "reinstall" mark on a setting means the change starts an install or a rebuild of a component. The panel asks for a confirmation first, and the progress of applying is shown in a log on the same screen.
- A busy port is shown with the name of the process and a "Use N" button for the nearest free one.
- Widening access (`ACCESS_MODE` other than `localhost`) needs its own confirmation.
- Secrets (`ALERT_TG_TOKEN`, `ALERT_SMTP_URL`, `METRICS_TOKEN`) are never shown: you see only "set" or "not set". A new value goes into a separate field, an empty one removes the secret.

The same actions are available from the command line: `dpistack settings list|check|set|secret|job` (see [operations.md](operations.md)).

## Users and roles

The panel has more than one user. The first one is `admin`, with the password you set at install (`sudo dpistack panel-passwd`). Sign in with a user name and a password; an empty name means `admin`.

| Role | May do |
|---|---|
| viewer | look at every screen except Configs |
| analyst | viewer, run the self-tests, read the audit |
| operator | analyst, control components, edit rules, download packets |
| admin | everything, including settings, configs, IPS mode, updates and users |
| custom | exactly the permissions you tick |

The Account screen changes your own password. The Security screen has a tab "Users and roles" for users who may manage users: it adds users, changes roles, disables and removes them. The same from the command line (the password is read from stdin):

```
printf '%s\n' 'a long password' | sudo dpistack users add anna operator
sudo dpistack users list
sudo dpistack users role anna custom --perms view,rules.edit
sudo dpistack users disable anna
```

The last user who may manage users cannot be removed, disabled or demoted. A change of the role or the password ends that user's sessions; a disabled user is cut off at once.

## Two factor sign-in

An account is locked for 15 minutes after 10 wrong passwords or wrong second-factor codes, counted per account name whatever the address they come from (the sign-in page also limits each address to 5 attempts in 5 minutes). A locked account refuses even the right password until the time ends, a right sign-in clears the count, and a wrong current password in Account counts the same way. A name that does not exist is counted too, so the answer does not tell a real account from a made-up one. A user who may manage users sees the lock in the Users table and unlocks the account with the Unlock button. The same user can end a session of another account: `DELETE /api/security/sessions/{handle}?all=1`.

An account can have a second factor: a code from an authenticator app (TOTP, the six digits that change every 30 seconds) next to the password. Turn it on in Account: enter your password, scan the QR code, enter the first code, and save the ten recovery codes that are then shown once (each works one time). From then on the password alone signs nobody in. If the phone is lost, a recovery code signs in, and a user who may manage users can reset the factor of an account in the Users table (or root: `sudo dpistack users totp-reset NAME`).

To make it compulsory for every account set `PANEL_2FA_REQUIRED=yes` (`dpistack settings set PANEL_2FA_REQUIRED=yes`), or `privileged` to ask only the accounts that may change the system (any permission beyond viewing, acknowledging events, running tests and reading the audit log: the operator and admin presets, and custom accounts with such a permission); viewers and analysts then sign in as before. To give accounts time to set it up, add `PANEL_2FA_GRACE_DAYS=7` (0 to 90, `0` is no grace): an account that has no second factor yet signs in with its password alone until that many days after it was created, and Account tells it the date; after that the rule above applies. The days are counted from the creation date of the account, so an account older than that, or one without a date, has no grace. An account the policy covers and that has no second factor sets it up right after its password, on the sign-in page, and gets a session only when the first code is right; a session of an account without one is not valid. The person cannot turn it off (a manager or root can reset it, and the next sign-in sets it up again). API tokens cannot carry a code, so with the policy on a token stops working while its owner has no second factor (it works again once the owner has set one up) and a new token lives at most 90 days. Keep backups of `users.json` encrypted (`BACKUP_AGE_RECIPIENT`): it holds the secrets.

## The audit log

Every action that can change something is written to `/var/lib/dpistack/audit/audit.jsonl`: who (the user name, or `-` for a call with no sign-in), from which address, what, the result (`ok`, `denied` or `error`) and a short note. That covers signing in (a wrong password is a line with the name that was tried), every change made in the panel, and every `dpistack` command that changes something when it is run by hand with `sudo` (the line says `cli <command>` and names the user who ran `sudo`). Reading screens and commands such as `list` and `status` leave no line.

No password, token or password hash is ever written: a changed password is logged as `password=changed`, and a setting given as `KEY=VALUE` on the command line is logged as `KEY=...`.

The Audit screen shows the log, newest first, with filters (user, part of the action, result, date) and exports the selection as CSV or JSON. It needs the permission `audit.view`; the roles analyst, operator and admin have it. The file is rotated at 10 MB and five files are kept.

## Panel security

- The panel does not run as root; it does privileged things by calling `sudo -n dpistack <command>`, where `dpistack` lets the panel user reach the control commands only and checks the arguments against lists.
- The config editor equals root access to the host: edits of `suricata.yaml` allow running foreign code. Do not open the panel to the network without need; the `lan` and `nginx` modes need a confirmation, and in `lan` the HTTP without TLS is visible on the network, so use `nginx` with TLS or an SSH tunnel.
- Every request that changes something is protected by a CSRF token; the session is a cookie.

## Network

Use **Map** to see the 40 busiest pairs in the selected range. A circle opens the asset. **Assets** searches names, tags and addresses. Export CSV uses the filtered list. A live-only panel sees a limited event window. A missing host may simply be outside the capture. A router can supply the same MAC for multiple addresses. MACs require Ethernet metadata, and vendor names require the local IEEE registry.

Analysts and higher roles can save comma-separated tags. Use up to 16 tags with 1–32 letters A–Z, digits, hyphens or underscores each. Clear the field and save to remove them. Under **Segments**, stage entries such as `Office=10.1.0.0/24,Lab=10.1.1.0/24` and review them in Settings. The longest prefix wins. Rows send bytes to columns. **Interfaces** shows the last hour of rates and current utilisation when the link speed is known.

Administrators can add a named target under **Monitors**. Use a host for ping, a host and port for TCP, a name and resolver for DNS, or a full HTTP or HTTPS URL without secrets or a query. The sensor needs the ping utility for ping checks. Only add destinations you administer or have permission to monitor. Under **Devices (SNMP)** use a read-only community for v2c or a v3 user with SHA-256 and AES and passwords of at least eight characters. Enter credentials again on edits. Select the port count for details. Rates need two samples.

No checks run until you add a target. The default is every minute with an alert after three consecutive failures. Choose channels for **Monitor failed** in Notifications. Success clears the condition. The panel retains up to 24 hours of results. Editing or removing a target clears its history.

## Flow packets

In advanced capture settings, select PCAP_MODE and apply the Suricata changes. Capture starts off. Choose alerts to retain packets starting at the alert, or all to include the opening handshake. Multiply PCAP_RING_SIZE by PCAP_RING_FILES to plan disk space. The defaults allow 16 files of 64 MiB each. Switching off blocks downloads and leaves existing files on disk.

Open a TCP or UDP flow in **Traffic** and select **Download PCAP**. Operators and admins have pcap.download by default. Downloads are audited. Protect the file because it may contain private data. The sensor must have recorded precise flow times. Rotation can remove earlier packets. Each download is limited to 64 MiB.

## Behaviour checks

Open **Alerts → Behaviour** to see each check’s status, latest finding and visible count in the last 24 hours. Select a finding to open the inbox. Assign, acknowledge, snooze or resolve it there. Preview a host exception to see how many findings it would hide over 24 hours. Behaviour exceptions apply only in the panel.

Checks use the flow store and HOME_NET. The first import establishes a baseline for devices and countries. Country detection needs local GeoIP data. The other checks look for many destinations, long DNS queries, large uploads, regular connections and old TLS versions. Legitimate applications can also produce these patterns.

Choose **Thresholds** for the advanced BEHAVIOUR_ settings. Zero disables a check at its primary threshold. For TLS select off. Allow up to five minutes for changes. Choose channels on the Behaviour row in Notifications to enable delivery. External delivery starts off.
