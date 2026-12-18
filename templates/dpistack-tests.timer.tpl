[Unit]
Description=dpistack daily verification

[Timer]
OnCalendar=*-*-* @@SCHEDULE@@:00
Persistent=true

[Install]
WantedBy=timers.target
