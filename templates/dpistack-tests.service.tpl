[Unit]
Description=dpistack scheduled verification
After=network-online.target
ConditionPathExists=@@CTL_BIN@@

[Service]
Type=oneshot
ExecStart=@@CTL_BIN@@ test scheduled
TimeoutStartSec=20min
