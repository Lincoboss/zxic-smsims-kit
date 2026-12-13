#!/bin/sh
# sysstat.sh - refresh /etc_ro/web/sysstat.json every ~5s (RAM-backed bind mount, no flash wear)
J=/tmp/sysstat.json
P=/etc_ro/web/sysstat.json
echo '{"cpu":0,"mem":0,"memtotal":0,"memavail":0,"uptime":0,"load":"","swap":""}' > "$J"
if [ ! -f "$P" ]; then
  mount -o remount,rw / 2>/dev/null
  [ -f "$P" ] || echo '{"cpu":0,"mem":0,"memtotal":0,"memavail":0,"uptime":0,"load":"","swap":""}' > "$P" 2>/dev/null
  sync
  mount -o remount,ro / 2>/dev/null
fi
mount --bind "$J" "$P" 2>/dev/null
exec /sbin/sysstatd