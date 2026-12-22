#!/system/bin/sh
# Keep persist.vendor.thermal.perf in sync with ZTE's performance_mode setting.
#
# ZTE's ZteThermalService starts with mCurrentScene="default" after boot and
# skips setCurrentSceneLock() when the requested scene is already "default".
# After a performance-mode enable + reboot, disabling it therefore never clears
# persist.vendor.thermal.perf=1, leaving CPU 4-7 online even though the web UI
# shows performance mode off. Sync the persistent property from the DB value.
# Installed as /data/adb/service.d/zte-perf-sync.sh (Magisk service.d).
DB=/data/user_de/0/com.zte.web/databases/web_settings.db

sync_once() {
  [ -r "$DB" ] || return 0
  m=$(/system/bin/grep -aoE 'performance_mode[01]' "$DB" 2>/dev/null | tail -n 1)
  mode=${m#performance_mode}
  case "$mode" in
    0|1) ;;
    *) return 0 ;;
  esac
  cur=$(getprop persist.vendor.thermal.perf 2>/dev/null)
  [ "$cur" = "$mode" ] || setprop persist.vendor.thermal.perf "$mode"
}

# inotifyd invokes this script as PROG with: <events> <watched-file> [subfile].
if [ "$#" -ge 1 ]; then
  sync_once
  exit 0
fi

(
  trap '' HUP
  # Detach from inherited socket descriptors (e.g. su/adb socketpair) without
  # closing the script's own file descriptor or stdio.
  for f in /proc/self/fd/*; do
    n=${f##*/}
    case "$n" in
      0|1|2|*[!0-9]*) continue ;;
    esac
    case "$(/system/bin/readlink "$f" 2>/dev/null)" in
      socket:*) eval "exec $n>&-" 2>/dev/null ;;
    esac
  done
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 180 ]; do
    sleep 1
    i=$((i + 1))
  done
  sleep 2

  # Reconcile once at boot, then react only to DB writes (IN_MODIFY/close-write).
  # Do not watch open/access events: our own grep read would otherwise re-trigger.
  sync_once
  while true; do
    /data/adb/magisk/busybox inotifyd "$0" "$DB:cw"
    sync_once
    sleep 2
  done
) </dev/null >/dev/null 2>&1 &
