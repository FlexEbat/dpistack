# AGENTS.md


Instructions for AI agents and automation that make changes in this repository. For people: [CONTRIBUTING.md](CONTRIBUTING.md). The full specification and the decisions are in the specification document in the repository root; where they disagree, the specification wins.

## What this is

dpistack: an installer and a panel for the nDPI, Suricata, EveBox and ntopng stack on a single host. One command, `dpistack` (the root `install.sh`), installs, configures and looks after the stack; the web panel, written in Go (`panel/`), calls its control commands through `sudo -n dpistack <command>` (or `nsenter` from a container).

## Repository map

| Path | Purpose |
| --- | --- |
| `install.sh` | entry point: argument parsing, the root check, the command dispatcher |
| `lib/*.sh` | libraries: `schema.sh` (the key schema), `config.sh`, `os.sh` (distribution families), `step_*.sh` (install steps), `ctl.sh` (control commands), `menu.sh`, `runtime_docker.sh`, `ips.sh` |
| `bin/dpistack-watch` | the watchdog (started by a timer) |
| `templates/` | config and unit templates (`@@KEY@@` is filled in by `lib/render.sh`) |
| `panel/` | the panel: Go (`cmd/`, `internal/`) and the static interface (`web/`, no external resources; `app.css`, `fx.js` and `modules/charts.js` carry the look, see section 9.1) |
| `tests/` | bats tests, stubs of external commands in `tests/mocks/`, helpers in `tests/helpers/` |
| `scripts/` | the gate, the single-file build, the security checks, the reference generator |
| `dpistack-install.sh` | the single-file installer; **generated** by `scripts/bundle.sh`, never edited by hand |
| `lib/key_hints.sh` | **generated** by `scripts/gen-key-hints.sh` from the hints of the Settings screen |
| `docs/` | guides; `docs/configuration.md` and `docs/configuration.ru.md` are **generated** by `scripts/gen-config-doc.sh` |
| the specification document | the specification, contracts and decisions |

## Rules of work

1. Use a separate task branch from the latest `main` or work on `dev`. Open a pull request directly to `main` from either branch. Merge only after all tests and checks pass and the changed behavior is verified (section 12.3).
2. Before a commit run `bash scripts/gate.sh`. It runs `shfmt`, `shellcheck`, the security checks, the checks of the single file, the config example and the reference, `bats`, and, if Go is there, `gofmt`, `go vet`, `go test` and the interface tests on node. A green gate is required.
3. If you changed any file of `install.sh`, `lib/`, `templates/`, `bin/`, run `bash scripts/bundle.sh`, otherwise the single-file check fails.
4. If you changed the key schema, update `lib/schema.sh`, `dpistack.conf.example`, the key table of the specification, the hint in `panel/web/modules/settings-model.js` (a test compares it with the schema) and run `bash scripts/gen-config-doc.sh` and `bash scripts/gen-key-hints.sh` (the menu hints in `lib/key_hints.sh` are generated from the same hint).
5. Every decision and contract is recorded in the specification. The program version in `lib/common.sh` and in the specification changes together, and every merge into `main` is a new version followed by a tag and a release (section 12.3).
6. New behavior comes with a test: bats for the shell, `go test` for the panel, `node --test` for the pure logic of the interface.
7. Prefer ready-made solutions (packages, images, tools) to writing your own code when they exist.
8. The program is English: messages, the menu, errors and the logs. The panel interface is in English and Russian (task 84): every text the panel shows goes into `panel/web/i18n/ru.json` in the same change (the English text is the key), and a text is never made with `+` out of pieces: write one template literal. The test `panel/web/test/i18n.test.mjs` fails otherwise. The README and `docs/*.md` come in English and Russian (`*.ru.md`): change both. the specification, `AGENTS.md`, `CONTRIBUTING.md` and `SECURITY.md` are English only.

## Style and traps

- Shell: tabs, `shfmt`, `shellcheck -x -S style` with no remarks, `set -u`. Messages to the user are in English.
- The installer commands and all verbs work as root only. The panel user gets only the control verbs through `sudo` (or `DPISTACK_CALLER=panel`), without `install`, `upgrade`, `uninstall`.
- Secrets live only in `/etc/dpistack/secrets.conf`; they must not appear in command-line arguments, logs or API answers. Secret values travel through stdin.
- Values from the config and from a request are not put into a command line without a check against the schema; the panel sends `KEY=VALUE` pairs on stdin.
- In bats a `! command` that is not the last line of a test is ignored: write `run command; [ "$status" -ne 0 ]` (checked in `tests/ci_config.bats`).
- Tests do not touch the system: external commands are replaced by stubs from `tests/mocks/` through `PATH`, and `DPISTACK_ROOT` sets the root of the file system.
- The panel interface: no external fonts, scripts or images, no inline scripts or styles (the CSP policy). There is one panel and one look; no edition.
- Go modules may be unavailable without a network: the panel tests run in CI.

## What not to do

- Do not edit `dpistack-install.sh` or `docs/configuration*.md` by hand.
- Do not weaken the security checks and do not add a way to turn off the panel sign-in.
- Do not commit tokens, passwords or keys; do not print them in reports.
- Do not write into the documentation or the messages that the project was never run for real: document the behavior, and file what really does not work as an issue.
