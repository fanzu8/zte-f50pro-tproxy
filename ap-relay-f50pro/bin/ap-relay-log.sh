#!/system/bin/sh
# Read stdin and append each line to the unified ap-relay log as logfmt.
# Usage: ap-relay-log.sh <tag>
# Format: time="YYYY-MM-DDTHH:MM:SS.nnnnnnnnnZ" level="info|warn|error" msg="[tag] message"
set -u
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u
TAG=${1:-app}
LOG=${AP_RELAY_LOG:-$AP_RELAY_DIR/logs/ap-relay.log}
"$AP_BUSYBOX" mkdir -p "${LOG%/*}" 2>/dev/null || true
trap '' HUP
exec >> "$LOG" 2>> "$LOG"
while IFS= read -r line || [ -n "$line" ]; do
	ap_log_level_for_line "$line"
	ap_log_emit "$TAG" "$AP_LOG_LEVEL" "$line"
done
