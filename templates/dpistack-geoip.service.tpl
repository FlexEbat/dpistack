[Unit]
Description=dpistack GeoIP databases update
# Skipped, not failed, until the installer copy exists.
ConditionPathExists=@@LIB_DIR@@/paths.sh
ConditionPathExists=@@CTL_BIN@@

[Service]
Type=oneshot
ExecStart=@@CTL_BIN@@ geoip update
TimeoutStartSec=1800
