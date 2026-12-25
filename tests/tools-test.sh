#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Regression tests for single bugs in the tools: each one here has happened.
# Runs copies of the tools with their system paths pointed into a temporary
# directory and the programs they call stubbed. Needs no root, changes nothing.
#
# Usage: bash tests/tools-test.sh

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
check() {  # $1 = what must hold, then a command
    local what=$1; shift
    if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else echo "FAIL: $what"; fail=$((fail + 1)); fi
}
has()  { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }

mkdir -p "$tmp/stub" "$tmp/home"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/stub/$1"; chmod +x "$tmp/stub/$1"; }
export HOME="$tmp/home" PATH="$tmp/stub:$PATH"
unset XDG_CONFIG_HOME XDG_STATE_HOME "${!PROTON_@}"
# Whatever a test does by mistake must not reach the machine.
for c in systemctl resolvectl nmcli notify-send warp-cli chattr; do stub "$c" "echo \"$c \$*\" >> '$tmp/calls'"; done
stub sudo 'exit 1'

# ── wifi-recover.sh: no secret of any connection type in the log ─────────
sed -n '/^redact() {/,/^}/p' bin/wifi-recover.sh > "$tmp/redact.sh"
cat > "$tmp/keyfile" <<'K'
[wifi-security]
key-mgmt=wpa-psk
psk=S3CRET-psk
psk-flags=0
wep-key0=S3CRET-wep
wep-key-type=1
leap-password=S3CRET-leap
[802-1x]
identity=user-visible
password=S3CRET-pw
password-raw=S3CRET-raw
private-key=S3CRET-blob
private-key-password=S3CRET-pkpw
phase2-private-key-password=S3CRET-p2
[wireguard]
listen-port=51820
private-key=S3CRET-wg
[wireguard-peer.abc]
endpoint=192.0.2.1:51820
preshared-key=S3CRET-psk2
[gsm]
pin=S3CRET-pin
[vpn-secrets]
Xauth thing=S3CRET-vpn
[ipv4]
method=auto
K
bash -c '. "$1"; redact "$2"' _ "$tmp/redact.sh" "$tmp/keyfile" > "$tmp/redacted"
check "wifi-recover.sh shows a secret" lacks "$tmp/redacted" S3CRET
check "wifi-recover.sh drops lines" test "$(wc -l < "$tmp/redacted")" -eq "$(wc -l < "$tmp/keyfile")"
for keep in key-mgmt=wpa-psk psk-flags=0 wep-key-type=1 identity=user-visible listen-port=51820 endpoint=192.0.2.1:51820 method=auto; do
    check "wifi-recover.sh hides $keep" has "$tmp/redacted" "$keep"
done
check "wifi-recover.sh reads connections past redact()" \
    bash -c '! grep -nE "(cat|sed|cp)[^#]*system-connections/" bin/wifi-recover.sh'

# ── ech-browsers.sh --revert: only what it changed itself ────────────────
ls="$HOME/.config/chromium/Local State"
mkdir -p "$HOME/.config/chromium/Default"
own='{"dns_over_https":{"mode":"secure","templates":"https://dns.example/own"}}'
echo "$own" > "$ls"
bash bin/ech-browsers.sh --revert --yes > "$tmp/out" 2>&1
check "--revert changed a browser it never touched" test "$(cat "$ls")" = "$own"
bash bin/ech-browsers.sh --yes > "$tmp/out" 2>&1
check "a normal run did not set secure DNS" has "$ls" chrome.cloudflare-dns.com
bash bin/ech-browsers.sh --revert --yes > "$tmp/out" 2>&1
check "--revert did not bring the earlier setting back" has "$ls" https://dns.example/own
cp "$ls" "$tmp/ls1"
bash bin/ech-browsers.sh --revert --yes > "$tmp/out" 2>&1
check "a second --revert changed something" cmp -s "$ls" "$tmp/ls1"

# ── dns-toggle: an error, not silence, when there is nothing to switch ───
sed "s|/etc/systemd/resolved.conf|$tmp/resolved.conf|g" bin/dns-toggle > "$tmp/dns-toggle"
printf '[Resolve]\n#DNS=\n' > "$tmp/resolved.conf"; cp "$tmp/resolved.conf" "$tmp/resolved.was"; : > "$tmp/calls"
check "dns-toggle succeeds without a DNS= line" bash -c '! bash "$1"' _ "$tmp/dns-toggle"
check "dns-toggle changed a file without a DNS= line" cmp -s "$tmp/resolved.conf" "$tmp/resolved.was"
check "dns-toggle restarted resolved for nothing" lacks "$tmp/calls" restart
printf '[Resolve]\nDNS=94.140.14.14#dns.adguard-dns.com\n' > "$tmp/resolved.conf"
check "dns-toggle fails with a DNS= line" bash "$tmp/dns-toggle"
check "dns-toggle did not switch to Cloudflare" has "$tmp/resolved.conf" DNS=1.1.1.2

# ── warp-killswitch: a mistyped option stops before the teardown ─────────
# The tool sets its own PATH, which would get past the stubs: on a version that
# lets a wrong option through, this test would take down the real WARP. So its
# PATH is replaced by the stubs' directory first, and nothing is run without that.
sed "s|^export PATH=.*|export PATH='$PATH'|; s|/var/lib/warp-killswitch|$tmp/ks|g; s|/run/warp-killswitch|$tmp/run|g; s|/var/log/warp-killswitch.log|$tmp/ks.log|g; s|/etc/|$tmp/etc/|g" \
    bin/warp-killswitch > "$tmp/warp-killswitch"
if [ "$(grep -c 'PATH=' "$tmp/warp-killswitch")" -ne 1 ] || ! grep -qF "export PATH='$tmp/stub:" "$tmp/warp-killswitch"; then
    echo "cannot isolate warp-killswitch: its PATH line has changed" >&2; exit 1
fi
for cmd in "down --keepdns" "down extra" "park --quick"; do
    : > "$tmp/calls"
    # shellcheck disable=SC2086  # command and option
    bash "$tmp/warp-killswitch" $cmd > "$tmp/out" 2>&1; rc=$?
    check "warp-killswitch $cmd: exit $rc, not 2" test "$rc" -eq 2
    check "warp-killswitch $cmd touched the system" test ! -s "$tmp/calls"
done

# ── persistcheck: the snapshot survives queries by name and typos ────────
sed "s|/etc/osquery/packs|$tmp|g" bin/persistcheck > "$tmp/persistcheck"
echo '{"queries":{"users":{"query":"USERS"},"crontab":{"query":"CRON"}}}' > "$tmp/panoptes-persistence.conf"
# shellcheck disable=SC2016  # for the stub to expand
stub osqueryi 'case "$2" in USERS) echo "[{\"username\":\"alice\"}]" ;; *) [ -e "$HOME/cronfail" ] && exit 1; echo "[{\"command\":\"job\"}]" ;; esac'
snap="$HOME/.local/state/panoptes/persistcheck.json"
pc() { python3 "$tmp/persistcheck" "$@"; }
pc --baseline > "$tmp/out"; cp "$snap" "$tmp/snap"
pc users > "$tmp/out"
check "naming a query lost the others" cmp -s "$snap" "$tmp/snap"
check "a full run after a named query reports changes" pc
rm "$snap"
check "an unknown option is accepted" bash -c '! python3 "$1" --dif' _ "$tmp/persistcheck"
check "--help fails" pc --help
check "an unknown option or --help saved a snapshot" test ! -e "$snap"
pc users > "$tmp/out"
check "queries never saved before count as changes" pc
touch "$HOME/cronfail"; pc > "$tmp/out"; rm "$HOME/cronfail"
check "a failed query was saved as empty" pc

# ── --dry-run: shows the steps, claims no results ────────────────────────
sed "s|/usr/local/bin/warp-killswitch|$tmp/stub/ks|; s|/var/lib/warp-killswitch|$tmp/ks|g; s|/etc/systemd/resolved.conf|$tmp/none|g" \
    bin/proton-fallback > "$tmp/proton-fallback"
stub ks 'echo armed'
stub nmcli 'case "$*" in *"NAME,TYPE connection show"*) echo "proton-ch:wireguard" ;; esac'
: > "$tmp/calls"
PROTON_DRIVER="nm" bash "$tmp/proton-fallback" --dry-run on > "$tmp/out" 2>&1
check "proton-fallback --dry-run on hides the parking step" has "$tmp/out" "ks park"
check "proton-fallback --dry-run on hides the connect step" has "$tmp/out" "connection up"
check "proton-fallback --dry-run on claims a result" lacks "$tmp/out" "WARP parked"
check "proton-fallback --dry-run sends notifications" lacks "$tmp/calls" notify-send

# ── netmaster: no logs below bin/ once installed ─────────────────────────
sed -n '/^LOGDIR=/,/^esac\|esac$/p' bin/netmaster > "$tmp/logdir.sh"
check "an installed netmaster logs beside itself" \
    bash -c 'SCRIPT_DIR=/usr/local/bin; . "$1"; [ "$LOGDIR" = /var/log/netmaster ]' _ "$tmp/logdir.sh"
check "netmaster on a USB stick does not log beside itself" \
    bash -c 'SCRIPT_DIR=/media/stick; . "$1"; [ "$LOGDIR" = /media/stick/logs ]' _ "$tmp/logdir.sh"

echo "tools-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
