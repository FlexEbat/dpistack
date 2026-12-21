#!/usr/bin/env bash
# Single source of paths, built from DPISTACK_ROOT (section 4.2, 3).
# No step reads /etc/... or /var/... directly; every path comes from here
# so tests can redirect the whole tree into a temp dir.

: "${DPISTACK_ROOT:=}"

path_etc() { echo "${DPISTACK_ROOT}/etc/dpistack"; }
path_conf() { echo "$(path_etc)/dpistack.conf"; }
path_conf_draft() { echo "$(path_etc)/dpistack.conf.draft"; }
path_secrets() { echo "$(path_etc)/secrets.conf"; }
path_panel_auth() { echo "$(path_etc)/panel.auth"; }
path_users() { echo "$(path_etc)/users.json"; }
path_api_tokens() { echo "$(path_etc)/api-tokens.json"; }
path_metrics_token() { echo "$(path_etc)/metrics.token"; }

path_sys_class_net() { echo "${DPISTACK_ROOT}/sys/class/net"; }
path_proc_net_route() { echo "${DPISTACK_ROOT}/proc/net/route"; }
path_proc_nfqueue() { echo "${DPISTACK_ROOT}/proc/net/netfilter/nfnetlink_queue"; }
path_state_dir() { echo "${DPISTACK_ROOT}/var/lib/dpistack"; }
path_state_file() { echo "$(path_state_dir)/state"; }
path_health_json() { echo "$(path_state_dir)/health.json"; }
path_audit_dir() { echo "$(path_state_dir)/audit"; }
path_audit_jsonl() { echo "$(path_audit_dir)/audit.jsonl"; }
path_flow_store_dir() { echo "$(path_state_dir)/flow-store"; }
path_traffic_dir() { echo "$(path_state_dir)/traffic"; }
path_traffic_json() { echo "$(path_traffic_dir)/traffic.json"; }
path_prefs_dir() { echo "$(path_state_dir)/prefs"; }
path_prefs_json() { echo "$(path_prefs_dir)/prefs.json"; }
path_events_jsonl() { echo "$(path_state_dir)/events.jsonl"; }
path_alerts_state() { echo "$(path_state_dir)/alerts-state.json"; }
path_alerts_index() { echo "$(path_state_dir)/alerts-index.json"; }
path_alerts_cursor() { echo "$(path_state_dir)/alerts-cursor.json"; }
path_history_dir() { echo "$(path_state_dir)/history"; }
path_history_cursor() { echo "$(path_state_dir)/history-cursor.json"; }
path_assets_json() { echo "$(path_state_dir)/assets.json"; }
path_monitor_alerts() { echo "$(path_state_dir)/monitor-alerts.json"; }
path_devices_json() { echo "$(path_state_dir)/devices.json"; }
path_detect_notify_json() { echo "$(path_state_dir)/detect-notify.json"; }
path_profiles_json() { echo "$(path_state_dir)/profiles.json"; }
path_tests_last_json() { echo "$(path_state_dir)/tests-last.json"; }
path_metrics_json() { echo "$(path_state_dir)/metrics.json"; }
path_backups_dir() { echo "$(path_state_dir)/backups"; }
# Archives of `dpistack backup create` (backup and restore); backups/ holds the single
# copies of a file made before it is replaced.
path_backup_archives_dir() { echo "$(path_state_dir)/archives"; }
path_staging_dir() { echo "$(path_state_dir)/staging"; }
path_scrape_yaml() { echo "$(path_state_dir)/scrape.yaml"; }
# Data of the metrics backend lives outside path_state_dir: uninstall
# removes that directory, and without --purge the series must stay (5.7).
path_metrics_data_dir() { echo "${DPISTACK_ROOT}/var/lib/dpistack-metrics"; }
path_vm_bin() { echo "${DPISTACK_ROOT}/usr/local/bin/victoria-metrics-prod"; }
path_prometheus_bin() { echo "${DPISTACK_ROOT}/usr/local/bin/prometheus"; }
path_suricata_nic_dropin() { echo "${DPISTACK_ROOT}/etc/systemd/system/suricata.service.d/dpistack-nic.conf"; }
path_suricata_mode_dropin() { echo "${DPISTACK_ROOT}/etc/systemd/system/suricata.service.d/dpistack-mode.conf"; }
path_fw_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-fw.service"; }
path_mode_pending() { echo "$(path_state_dir)/mode.pending"; }
path_gateway() { echo "$(path_state_dir)/gateway.state"; }
path_tunnel() { echo "$(path_state_dir)/tunnel.state"; }
path_bridge() { echo "$(path_state_dir)/bridge.state"; }
path_nodeexp_bin() { echo "${DPISTACK_ROOT}/usr/local/bin/node_exporter"; }
path_nodeexp_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-node-exporter.service"; }
path_grafana_home() { echo "${DPISTACK_ROOT}/opt/dpistack/grafana"; }
path_grafana_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-grafana.service"; }
path_grafana_ini() { echo "${DPISTACK_ROOT}/etc/dpistack/grafana.ini"; }
path_grafana_data_dir() { echo "${DPISTACK_ROOT}/var/lib/dpistack-grafana"; }
path_grafana_prov_dir() { echo "${DPISTACK_ROOT}/etc/dpistack/grafana-provisioning"; }
path_vm_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-vm.service"; }
path_prometheus_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/prometheus.service"; }

path_lock_file() { echo "${DPISTACK_ROOT}/var/lock/dpistack.lock"; }

path_log_dir() { echo "${DPISTACK_ROOT}/var/log/dpistack"; }
path_install_log() { echo "$(path_log_dir)/install.log"; }

path_sbin_dir() { echo "${DPISTACK_ROOT}/usr/local/sbin"; }
path_dpistack_bin() { echo "$(path_sbin_dir)/dpistack"; }
# One command: the privileged verbs are verbs of dpistack itself. The old
# name stays as a symlink so units written by an earlier version keep working.
path_ctl_bin() { path_dpistack_bin; }
# path_retired_ctl - the old second command name; removed on install and uninstall.
path_retired_ctl() { echo "$(path_sbin_dir)/dpistack-ctl"; }
path_completion_file() { echo "${DPISTACK_ROOT}/etc/bash_completion.d/dpistack"; }
path_watch_bin() { echo "$(path_sbin_dir)/dpistack-watch"; }
path_watch_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-watch.service"; }
path_watch_timer_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-watch.timer"; }
path_panel_tls_dir() { echo "$(path_etc)/tls"; }
path_panel_tls_cert() { echo "$(path_panel_tls_dir)/panel.crt"; }
path_panel_tls_key() { echo "$(path_panel_tls_dir)/panel.key"; }
path_caddyfile() { echo "$(path_etc)/Caddyfile"; }
path_caddy_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-caddy.service"; }
path_caddy_data_dir() { echo "${DPISTACK_ROOT}/var/lib/dpistack-caddy"; }
path_backup_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-backup.service"; }
path_test_timer_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-tests.timer"; }
path_test_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-tests.service"; }
path_tests_history() { echo "$(path_state_dir)/tests-history.jsonl"; }
path_tests_dir() { echo "${DPISTACK_ROOT}/etc/dpistack/tests.d"; }
path_backup_timer_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-backup.timer"; }
path_evebox_data_dir() { echo "${DPISTACK_ROOT}/var/lib/evebox"; }

path_lib_dir() { echo "${DPISTACK_ROOT}/usr/local/lib/dpistack"; }
path_installer_copy_dir() { echo "$(path_lib_dir)/installer"; }
path_panel_bin() { echo "${DPISTACK_ROOT}/usr/local/bin/dpistack-panel"; }
path_panel_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-panel.service"; }
path_sudoers() { echo "${DPISTACK_ROOT}/etc/sudoers.d/dpistack"; }

path_suricata_yaml() { echo "${DPISTACK_ROOT}/etc/suricata/suricata.yaml"; }
path_suricata_enable_conf() { echo "${DPISTACK_ROOT}/etc/suricata/enable.conf"; }
path_suricata_disable_conf() { echo "${DPISTACK_ROOT}/etc/suricata/disable.conf"; }
path_suricata_modify_conf() { echo "${DPISTACK_ROOT}/etc/suricata/modify.conf"; }
path_suricata_drop_conf() { echo "${DPISTACK_ROOT}/etc/suricata/drop.conf"; }
path_suricata_threshold() { echo "${DPISTACK_ROOT}/etc/suricata/threshold.config"; }
path_suricata_local_rules() { echo "${DPISTACK_ROOT}/etc/suricata/rules/local.rules"; }
path_suricata_ruleset() { echo "${DPISTACK_ROOT}/var/lib/suricata/rules/suricata.rules"; }
path_suricata_test_rules() { echo "${DPISTACK_ROOT}/var/lib/suricata/rules/dpistack-test.rules"; }
path_pcap_ring() { echo "${DPISTACK_ROOT}/var/log/suricata/pcap"; }
path_suricata_eve_json() { echo "${DPISTACK_ROOT}/var/log/suricata/eve.json"; }
path_suricata_logrotate() { echo "${DPISTACK_ROOT}/etc/logrotate.d/suricata"; }
path_ndpi_src_dir() { echo "${DPISTACK_ROOT}/usr/local/src/dpistack-ndpi"; }
path_suricata_ndpi_plugin() { echo "${DPISTACK_ROOT}/usr/lib/suricata/ndpi.so"; }
path_suricata_src_dir() { echo "${DPISTACK_ROOT}/usr/local/src/dpistack-suricata"; }
path_suricata_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/suricata.service"; }
path_rules_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-rules.service"; }
path_rules_timer_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-rules.timer"; }
# Where ntopng and Suricata look for GeoLite2 files on Linux (D366).
path_geoip_share_dir() { echo "${DPISTACK_ROOT}/var/lib/GeoIP"; }
path_geoip_service_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-geoip.service"; }
path_geoip_timer_unit() { echo "${DPISTACK_ROOT}/etc/systemd/system/dpistack-geoip.timer"; }
path_suricata_socket() { echo "${DPISTACK_ROOT}/run/suricata-command.socket"; }

path_evebox_yaml() { echo "${DPISTACK_ROOT}/etc/evebox/evebox.yaml"; }
path_suricata_sysconfig() { echo "${DPISTACK_ROOT}/etc/sysconfig/suricata"; }
path_apt_dir() { echo "${DPISTACK_ROOT}/etc/apt"; }
path_ntop_repo_file() { echo "${DPISTACK_ROOT}/etc/yum.repos.d/ntop.repo"; }
path_evebox_keyring() { echo "${DPISTACK_ROOT}/etc/apt/keyrings/evebox.asc"; }
path_evebox_apt_list() { echo "${DPISTACK_ROOT}/etc/apt/sources.list.d/evebox.list"; }
path_ntopng_conf() { echo "${DPISTACK_ROOT}/etc/ntopng/ntopng.conf"; }
path_ntopng_pidfile() { echo "${DPISTACK_ROOT}/run/ntopng.pid"; }
path_nginx_snippet_dir() { echo "$(path_state_dir)/nginx"; }
path_nginx_snippet() { echo "$(path_nginx_snippet_dir)/dpistack.conf"; }
path_nginx_tls_dir() { echo "$(path_nginx_snippet_dir)/tls"; }
path_nginx_confd() { echo "${DPISTACK_ROOT}/etc/nginx/conf.d/dpistack.conf"; }
path_compose_yaml() { echo "${DPISTACK_ROOT}/opt/dpistack/compose/compose.yaml"; }
path_os_release() { echo "${DPISTACK_ROOT}/etc/os-release"; }
# Present when systemd is the init system of the running system.
path_systemd_marker() { echo "${DPISTACK_ROOT}/run/systemd/system"; }
path_rules_data_dir() { echo "${DPISTACK_ROOT}/var/lib/suricata"; }
path_ndpi_lib_dir() { echo "${DPISTACK_ROOT}/usr/local/lib"; }
