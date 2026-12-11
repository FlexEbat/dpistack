[Unit]
Description=dpistack GeoIP databases update timer

[Timer]
OnCalendar=@@CALENDAR@@
Persistent=true
RandomizedDelaySec=3600

[Install]
WantedBy=timers.target
