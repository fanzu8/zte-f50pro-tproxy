#!/bin/sh
# Scan Git-tracked / untracked-nonignored files for sensitive data before commit.
# Usage: sh scripts/check-sensitive.sh
set -u

fail=0
count=0

if ! command -v git >/dev/null 2>&1; then
	echo "check-sensitive: git not found" >&2
	exit 2
fi
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	echo "check-sensitive: not inside a git repository" >&2
	exit 2
fi

TMP=${TMPDIR:-/tmp}/ap-relay-sensitive-scan.$$
trap 'rm -f "$TMP"' EXIT INT TERM HUP
git ls-files --cached --others --exclude-standard > "$TMP" 2>/dev/null || exit 2

while IFS= read -r f; do
	[ -n "$f" ] || continue
	count=$((count + 1))

	case "$f" in
		scripts/check-sensitive.sh|.github/workflows/sensitive-scan.yml)
			continue
			;;
		backup/*|verify/*|logs/*|vendor/*|ap-relay-f50pro/vendor/*|ap-relay-f50pro/stage/*|*.local.conf|ap-relay-f50pro/etc/ap-relay.conf|*.img|*.bin|*.pac|*.tar|*.tar.gz|*.zip|*.key|*.pem|*.p12|*.pfx|*.kdbx|.env|*.env)
			echo "FAIL path: $f (sensitive/local path must not be committed)"
			fail=1
			continue
			;;
	esac

	[ -f "$f" ] || continue
	# Skip binary files (screenshots, etc.) and empty files.
	grep -Iq . "$f" 2>/dev/null || continue

	check() {
		label=$1
		pattern=$2
		if grep -nEI -- "$pattern" "$f" >/dev/null 2>&1; then
			lines=$(grep -nEI -- "$pattern" "$f" 2>/dev/null | cut -d: -f1 | tr '\n' ',' | sed 's/,$//')
			echo "FAIL content [$label]: $f (line $lines)"
			fail=1
		fi
	}

	check "private-key" '-----BEGIN ([A-Z ]+ )?PRIVATE KEY-----'
	check "proxy-uri" '(^|[^[:alnum:]_])(vmess|vless|trojan|ssr|ss|hysteria2?)://'
	check "subscription-url" 'SUB_URL(_[23])?[[:space:]]*=[[:space:]]*.?https?://'
	check "secret-assignment" 'SECRET[[:space:]]*=[[:space:]]*.?[A-Za-z0-9_!@#%^&*+=/-]{8,}'
	check "bearer-token" 'Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._~+/-]{16,}'
	check "mac-address" '(^|[^0-9A-Fa-f])([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}([^0-9A-Fa-f]|$)'
	check "possible-imei" '(^|[^0-9])[0-9]{15}([^0-9]|$)'
done < "$TMP"

if [ "$fail" -ne 0 ]; then
	echo "Sensitive data scan FAILED. Remove/rotate the flagged data before committing." >&2
	exit 1
fi
echo "Sensitive data scan OK ($count files checked)."
