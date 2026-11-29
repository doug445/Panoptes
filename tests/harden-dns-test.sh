#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# tests/harden-dns-test.sh — harden-dns.sh against a fixture tree.
#
# Every file path harden-dns.sh touches is prefixed with HARDEN_DNS_ROOT, and
# nmcli, resolvectl, systemctl, warp-cli, ss, lsattr, chattr and id are stubs
# that read and write a state directory. Nothing on the machine running the
# test is read or changed; no root needed.
#
#   bash tests/harden-dns-test.sh

# A && ok || bad is safe throughout: ok and bad only print, and always succeed.
# shellcheck disable=SC2015

HERE=$(cd "$(dirname "$0")" && pwd)
HD="$HERE/../bin/harden-dns.sh"
[ -x "$HD" ] || { echo "not executable: $HD" >&2; exit 1; }
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
STUBS="$T/stubs"; ST="$T/state"; ROOT="$T/root"
mkdir -p "$STUBS"
PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok    %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$*"; }

# --- stubs ---------------------------------------------------------------------
stub() { printf '#!/usr/bin/env bash\nST=%q\n%s\n' "$ST" "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
stub id 'if [ "$1" = -u ]; then cat "$ST/uid" 2>/dev/null || echo 0; else /usr/bin/id "$@"; fi'
stub systemctl '
case "$1" in
  is-active) u=${!#}; [ -e "$ST/active.$u" ] ;;
  restart) echo "systemctl restart $2" >> "$ST/log" ;;
  *) exit 0 ;;
esac'
stub lsattr 'if [ -e "$ST/immutable" ]; then echo "----i---------e------- $1"; else echo "--------------e------- $1"; fi'
stub chattr '
echo "chattr $1" >> "$ST/log"
case "$1" in +i) touch "$ST/immutable" ;; -i) rm -f "$ST/immutable" ;; esac'
stub ss 'cat "$ST/ss853" 2>/dev/null; exit 0'
stub warp-cli '
[ -e "$ST/warp-running" ] || exit 1
shift   # --accept-tos
case "$1" in
  status) echo "Status update: Connected" ;;
  settings) printf "(user set)\tMode: %s\n(user set)\tExclude mode, with hosts/ips:\n" "$(cat "$ST/warp-mode")" ;;
esac'
stub resolvectl '
case "$1" in
  dnssec) cat "$ST/dnssec" ;;
  dnsovertls) cat "$ST/dot" ;;
  dns)
    if [ $# -eq 1 ]; then cat "$ST/dns"
    elif [ $# -eq 2 ]; then grep "($2):" "$ST/dns"
    else echo "resolvectl dns $2 [$3]" >> "$ST/log"; sed -i "s/^\(Link [0-9]* ($2):\).*/\1/" "$ST/dns"; fi ;;
  domain) echo "resolvectl domain $2 [$3]" >> "$ST/log" ;;
  query)
    n=${!#}
    if [ -e "$ST/q.$n.out" ]; then cat "$ST/q.$n.out"; exit "$(cat "$ST/q.$n.rc")"; fi
    echo "$n: 93.184.215.14"; echo "-- Data from: network" ;;
esac'
# connections file: uuid|type|file|name|ipv4.method|ipv6.method|v4 ignore|v6 ignore
stub nmcli '
C="$ST/conns"
field() { awk -F"|" -v u="$1" -v f="$2" "\$1==u{print \$f}" "$C"; }
if [ "$1" = -t ] && [ "$3" = UUID,TYPE,FILENAME ]; then awk -F"|" "{print \$1\":\"\$2\":\"\$3}" "$C"; exit 0; fi
if [ "$1" = -t ] && [ "$3" = DEVICE,TYPE,STATE ]; then cat "$ST/devices"; exit 0; fi
if [ "$1" = -g ] && [ "$3" = connection ]; then
  case "$2" in connection.id) field "$5" 4 ;; ipv4.method) field "$5" 5 ;; ipv6.method) field "$5" 6 ;;
               ipv4.ignore-auto-dns) field "$5" 7 ;; ipv6.ignore-auto-dns) field "$5" 8 ;; esac; exit 0
fi
if [ "$1" = -g ] && [ "$2" = GENERAL.TYPE ]; then awk -F: -v d="$5" "\$1==d{print \$2}" "$ST/devices"; exit 0; fi
if [ "$1" = -g ] && [ "$2" = IP4.DNS,IP6.DNS ]; then grep "($5):" "$ST/dns" | sed "s/^[^:]*:[[:space:]]*//"; exit 0; fi
if [ "$1" = device ] && [ "$2" = reapply ]; then
  echo "nmcli reapply $3" >> "$ST/log"
  [ -e "$ST/reapply-fails" ] && exit 1
  sed -i "s/^\(Link [0-9]* ($3):\).*/\1/" "$ST/dns"; exit 0
fi
if [ "$1" = connection ] && [ "$2" = modify ]; then
  echo "nmcli modify $3" >> "$ST/log"
  awk -F"|" -v OFS="|" -v u="$3" "\$1==u{\$7=\"yes\";\$8=\"yes\"}1" "$C" > "$C.new" && mv "$C.new" "$C"; exit 0
fi
if [ "$1" = general ] && [ "$2" = reload ]; then echo "nmcli reload $3" >> "$ST/log"; exit 0; fi
exit 0'
export PATH="$STUBS:$PATH" HARDEN_DNS_ROOT="$ROOT"

# --- fixtures ------------------------------------------------------------------
fresh() {   # a machine harden-dns.sh has never touched
  rm -rf "$ST" "$ROOT"; mkdir -p "$ST" "$ROOT/etc/systemd" "$ROOT/run/systemd/resolve" "$ROOT/etc/NetworkManager/conf.d" "$ROOT/etc/NetworkManager/dispatcher.d"
  printf '[Resolve]\n#DNS=\n' > "$ROOT/etc/systemd/resolved.conf"
  ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"
  touch "$ST/active.systemd-resolved" "$ST/active.NetworkManager" "$ST/log"
  cat > "$ST/conns" <<'EOF'
u-wifi|802-11-wireless|/etc/NetworkManager/system-connections/Home.nmconnection|Home|auto|auto|no|no
u-lo|loopback|/etc/NetworkManager/system-connections/lo.nmconnection|lo|manual|ignore||
u-br|bridge|/run/NetworkManager/system-connections/virbr0.nmconnection|virbr0|manual|disabled|no|no
u-wg|wireguard|/etc/NetworkManager/system-connections/wg0.nmconnection|wg0|manual|disabled|no|no
EOF
  printf 'wlp3s0:wifi:connected\nlo:loopback:connected (externally)\nvirbr0:bridge:connected (externally)\n' > "$ST/devices"
  printf 'Global: 94.140.14.14#dns.adguard-dns.com\nLink 2 (wlp3s0): 192.168.1.1\n' > "$ST/dns"
  printf 'Global: yes\nLink 2 (wlp3s0): yes\n' > "$ST/dnssec"
  printf 'Global: yes\nLink 2 (wlp3s0): yes\n' > "$ST/dot"
  printf 'ESTAB 0 0 10.0.0.2:40000 94.140.14.14:853\n' > "$ST/ss853"
  printf 'dnssec-failed.org: resolve call failed: DNSSEC validation failed: missing-key\n' > "$ST/q.dnssec-failed.org.out"; echo 1 > "$ST/q.dnssec-failed.org.rc"
}
run() { OUT=$("$HD" "$@" 2>&1); RC=$?; }
has()  { if printf '%s\n' "$OUT" | grep -qF -- "$1"; then ok "$2"; else bad "$2 — expected: $1"; printf '%s\n' "$OUT" | sed 's/^/        /'; fi; }
lacks(){ if printf '%s\n' "$OUT" | grep -qF -- "$1"; then bad "$2 — unexpected: $1"; else ok "$2"; fi; }
rc_is(){ if [ "$RC" -eq "$1" ]; then ok "$2 (exit $1)"; else bad "$2 — exit $RC, expected $1"; printf '%s\n' "$OUT" | sed 's/^/        /'; fi; }
logged(){ if grep -qF -- "$1" "$ST/log"; then ok "$2"; else bad "$2 — not in log: $1"; fi; }
not_logged(){ if grep -qF -- "$1" "$ST/log"; then bad "$2 — in log: $1"; else ok "$2"; fi; }

echo "== a fresh machine"
fresh
run --check --no-live
rc_is 1 "--check fails before hardening"
has "DNSSEC=unset in resolved.conf, policy wants yes" "reports the missing DNSSEC"
has "dispatcher hook" "reports the missing dispatcher hook"
has "connection 'Home' accepts DNS its network pushes over ipv4 and ipv6" "reports the Wi-Fi profile"
has "link wlp3s0 carries its own DNS servers (192.168.1.1)" "reports the router DNS on the link"
lacks "'lo'" "loopback is not a connection to check"
has "connection 'virbr0' is a runtime profile" "runtime profile skipped"
lacks "'wg0' accepts" "static WireGuard profile has nothing pushed"
[ -s "$ST/log" ] && bad "--check wrote something: $(cat "$ST/log")" || ok "--check changed nothing"

echo "== prerequisites"
rm -f "$ST/active.systemd-resolved"; run --no-live
rc_is 1 "apply refuses while systemd-resolved is not running"; has "Nothing was changed" "says nothing changed"
[ -e "$ROOT/etc/NetworkManager/conf.d/00-resolved-dns.conf" ] && bad "NetworkManager pointed at a resolver that is not running" || ok "NetworkManager left alone"
touch "$ST/active.systemd-resolved"
rm -f "$ROOT/etc/systemd/resolved.conf"; run --no-live
rc_is 0 "a missing resolved.conf is created, and the result verifies"
grep -qx 'DNSSEC=yes' "$ROOT/etc/systemd/resolved.conf" 2>/dev/null && ok "resolved.conf created with the policy" || bad "resolved.conf not created"
fresh

echo "== apply, strict (the default)"
echo 1000 > "$ST/uid"; run; rc_is 1 "apply refuses without root"; has "must run as root" "says why"; rm -f "$ST/uid"
run --dry-run
rc_is 0 "dry run"
if grep -q DNSSEC "$ROOT/etc/systemd/resolved.conf" || [ -e "$ROOT/etc/NetworkManager/dispatcher.d/50-panoptes-dns" ]; then bad "dry run wrote files"; else ok "dry run wrote no files"; fi
not_logged "nmcli modify" "dry run modified no connection"
run
rc_is 0 "apply then verify passes"
CONF="$ROOT/etc/systemd/resolved.conf"
grep -qx 'DNSSEC=yes' "$CONF" && grep -qx 'DNSOverTLS=yes' "$CONF" && ok "strict values written" || bad "strict values missing"
grep -qF '# Managed by Panoptes harden-dns.sh — policy: DNSSEC=yes DNSOverTLS=yes' "$CONF" && ok "policy recorded" || bad "policy marker missing"
grep -qx 'DNS=94.140.14.14#dns.adguard-dns.com 94.140.15.15#dns.adguard-dns.com 9.9.9.9#dns.quad9.net' "$CONF" && ok "Quad9 failover in DNS=" || bad "DNS= line: $(grep '^DNS=' "$CONF")"
ls "$CONF".bak.* >/dev/null 2>&1 && ok "old resolved.conf backed up" || bad "no backup"
[ -e "$ST/immutable" ] && ok "resolved.conf locked" || bad "not locked"
D="$ROOT/etc/NetworkManager/dispatcher.d/50-panoptes-dns"
[ -x "$D" ] && ok "dispatcher hook installed executable" || bad "dispatcher hook missing"
grep -q '^\[connection\]' "$ROOT/etc/NetworkManager/conf.d/00-resolved-dns.conf" && bad "inert [connection] keys still written" || ok "no inert [connection] defaults"
logged "nmcli modify u-wifi" "Wi-Fi profile retrofitted"
not_logged "nmcli modify u-br" "runtime profile not modified"
not_logged "nmcli modify u-lo" "loopback not modified"
logged "nmcli reapply wlp3s0" "the live link reapplied, so NetworkManager stops pushing router DNS"
logged "systemctl restart systemd-resolved" "resolved restarted"
logged "nmcli reload conf,dns-rc" "NetworkManager reloaded"

echo "== apply again: idempotent"
: > "$ST/log"; run
rc_is 0 "second run"
not_logged "systemctl restart" "no restart"
not_logged "nmcli modify" "no connection modified"
not_logged "chattr" "lock untouched"
has "resolved.conf already in desired state" "says so"

echo "== reapply refused: fall back to resolvectl"
fresh; touch "$ST/reapply-fails"; run --no-live
logged "resolvectl dns wlp3s0 []" "router DNS dropped from resolved instead"
has "they return at its next reconnect" "says the fallback is temporary"
rm -f "$ST/reapply-fails"; fresh; run --no-live >/dev/null 2>&1

echo "== check: wrapped resolvectl output"
printf 'Global: 94.140.14.14#dns.adguard-dns.com\n        127.0.2.2 2a10:50c0::ad1:ff#dns.adguard-dns.com\nLink 2 (wlp3s0):\n' > "$ST/dns"
run --check --no-live; has "WARP's DNS proxy (127.0.2.x)" "a server on a continuation line is seen"
printf 'Global: 94.140.14.14#dns.adguard-dns.com\nLink 2 (wlp3s0):\n' > "$ST/dns"
printf 'Global: allow-downgrade\n        \nLink 2 (wlp3s0): yes\n' > "$ST/dnssec"
run --check --no-live; has "running with DNSSEC 'allow-downgrade', policy wants yes" "per-scope value read"
printf 'Global: yes\nLink 2 (wlp3s0): yes\n' > "$ST/dnssec"
printf 'Global: 94.140.14.14#dns.adguard-dns.com\n        9.9.9.9#dns.quad9.net\nLink 2 (wlp3s0):\nLink 3 (eth0): 10.0.0.1\n        10.0.0.2\n' > "$ST/dns"
run --check --no-live; has "link eth0 carries its own DNS servers (10.0.0.1 10.0.0.2)" "wrapped link servers joined"
lacks "link wlp3s0 carries" "an empty link is not flagged"
printf 'Global: x\nLink 2 (wlp3s0):\n' > "$ST/dns"

echo "== check: the hardened machine"
run --check
rc_is 0 "--check passes"
has "lookups travel over TLS" "port 853 proof"
has "dnssec-failed.org rejected" "DNSSEC proof"
has "claude.ai resolves" ".ai resolves"
run --check --quiet
rc_is 0 "--quiet passes"
lacks "✓ DNSSEC=yes" "--quiet hides the ok lines"

echo "== check: drift"
sed -i 's/^DNSSEC=yes/DNSSEC=no/' "$CONF"; run --check --no-live; rc_is 1 "DNSSEC=no in the file"; has "DNSSEC=no in resolved.conf, policy wants yes" "named"
sed -i 's/^DNSSEC=no/DNSSEC=yes/' "$CONF"
printf 'Global: opportunistic\n' > "$ST/dot"; run --check --no-live; rc_is 1 "resolved running another DoT mode"; has "running with DNS-over-TLS 'opportunistic', policy wants yes" "named"
printf 'Global: yes\n' > "$ST/dot"
mkdir -p "$ROOT/etc/systemd/resolved.conf.d"; printf '[Resolve]\nDNSSEC=no\n' > "$ROOT/etc/systemd/resolved.conf.d/99-vendor.conf"
run --check --no-live; has "99-vendor.conf sets resolver policy" "overriding drop-in reported"; rm -rf "$ROOT/etc/systemd/resolved.conf.d"
printf 'Global: 127.0.2.2 127.0.2.3\nLink 2 (wlp3s0):\n' > "$ST/dns"; run --check --no-live; rc_is 1 "WARP proxy in global servers"; has "WARP's DNS proxy (127.0.2.x)" "named"
printf 'Global: 94.140.14.14#dns.adguard-dns.com\nLink 2 (wlp3s0):\n' > "$ST/dns"
printf 'Global: x\nLink 5 (CloudflareWARP): 127.0.2.2\n' > "$ST/dns"; run --check --no-live; rc_is 1 "DNS on the WARP link"; has "link CloudflareWARP carries its own DNS servers" "named"
printf 'Global: x\nLink 2 (wlp3s0):\n' > "$ST/dns"
ln -sfn ../run/systemd/resolve/resolv.conf "$ROOT/etc/resolv.conf"; run --check --no-live; rc_is 1 "resolv.conf on the uplink file"; has "programs reading it bypass resolved" "named"
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"
echo "#" >> "$D"; run --check --no-live; rc_is 1 "dispatcher hook changed"; has "dispatcher hook $D missing, changed" "named"
sed -i '$d' "$D"
chmod -x "$D"; run --check --no-live; rc_is 1 "dispatcher hook not executable"; chmod +x "$D"
echo "u-new|802-3-ethernet|/etc/NetworkManager/system-connections/Office.nmconnection|Office|auto|ignore|no|no" >> "$ST/conns"
run --check --no-live; rc_is 1 "a new profile"; has "connection 'Office' accepts DNS its network pushes over ipv4" "named, ipv6 ignored"
sed -i '/^u-new/d' "$ST/conns"
rm -f "$ST/immutable"; run --check --no-live; rc_is 0 "unlocked is a warning, not a failure"; has "resolved.conf is not locked" "warned"; touch "$ST/immutable"
sed -i 's/^DNS=.*/DNS=94.140.14.14/' "$CONF"; run --check --no-live; has "94.140.14.14 has no #hostname" "hostname-less DoT server warned"
run --no-live >/dev/null 2>&1; run --check --no-live; rc_is 0 "apply repairs the drift"

echo "== check: WARP"
touch "$ST/warp-running" "$ST/active.warp-svc"; echo TunnelOnly > "$ST/warp-mode"
run --check --no-live; rc_is 0 "TunnelOnly passes"; has "mode TunnelOnly" "named"
echo WarpWithDnsOverHttps > "$ST/warp-mode"; run --check --no-live; rc_is 1 "WARP handling DNS fails"; has "WARP mode is 'WarpWithDnsOverHttps', not TunnelOnly" "named"
rm -f "$ST/warp-running"; run --check --no-live; rc_is 0 "daemon down is a warning"; has "the WARP daemon is not running" "warned"
rm -f "$ST/active.warp-svc"

echo "== check: live lookups"
: > "$ST/ss853"; run --check; rc_is 1 "no port 853 under strict"; has "DNS-over-TLS is not in use" "named"
printf 'ESTAB 0 0 10.0.0.2:40000 94.140.14.14:853\n' > "$ST/ss853"
printf 'dnssec-failed.org: 1.2.3.4\n' > "$ST/q.dnssec-failed.org.out"; echo 0 > "$ST/q.dnssec-failed.org.rc"
run --check; rc_is 1 "bogus name accepted under strict"; has "DNSSEC is not validating" "named"
printf 'dnssec-failed.org: resolve call failed: DNSSEC validation failed: missing-key\n' > "$ST/q.dnssec-failed.org.out"; echo 1 > "$ST/q.dnssec-failed.org.rc"
printf 'claude.ai: resolve call failed: DNSSEC validation failed: no-signature\n' > "$ST/q.claude.ai.out"; echo 1 > "$ST/q.claude.ai.rc"
run --check; rc_is 1 ".ai rejected"; has "fix: sudo harden-dns.sh --ai-nta" "points at --ai-nta"
run --ai-nta --no-live; rc_is 0 "--ai-nta applies"
N="$ROOT/etc/dnssec-trust-anchors.d/panoptes-ai.negative"
grep -qx ai "$N" && ok "negative trust anchor written" || bad "no trust anchor"
rm -f "$ST/q.claude.ai.out" "$ST/q.claude.ai.rc"
run --check; has "negative trust anchor in place" "check sees the anchor"
printf 'example.com: resolve call failed: Timeout\n' > "$ST/q.example.com.out"; echo 1 > "$ST/q.example.com.rc"
run --check; rc_is 1 "no resolution"; has "example.com does not resolve" "named"
rm -f "$ST/q.example.com.out" "$ST/q.example.com.rc"

echo "== opportunistic policy"
fresh
printf 'Global: allow-downgrade\n' > "$ST/dnssec"; printf 'Global: opportunistic\n' > "$ST/dot"
run --opportunistic --no-live
rc_is 0 "--opportunistic applies and verifies"
grep -qx 'DNSSEC=allow-downgrade' "$CONF" && grep -qx 'DNSOverTLS=opportunistic' "$CONF" && ok "opportunistic values written" || bad "values: $(grep -E '^DNS(SEC|OverTLS)=' "$CONF" | tr '\n' ' ')"
run --check --no-live; rc_is 0 "--check reads the recorded policy"; has "recorded in resolved.conf" "says where the policy came from"
: > "$ST/log"; run --no-live; rc_is 0 "re-run without a flag keeps opportunistic"; not_logged "systemctl restart" "nothing rewritten"
: > "$ST/ss853"; printf 'dnssec-failed.org: 1.2.3.4\n' > "$ST/q.dnssec-failed.org.out"; echo 0 > "$ST/q.dnssec-failed.org.rc"
run --check; rc_is 0 "downgrades are warnings under opportunistic"; has "fell back to plain DNS" "DoT downgrade warned"; has "downgraded DNSSEC" "DNSSEC downgrade warned"
run --check --strict --no-live; rc_is 1 "--strict overrides the recorded policy"
DNSSEC_MODE=yes run --opportunistic --check --no-live; has "DNSSEC=yes, DNSOverTLS=yes — environment" "environment wins over the flag"
DOT_MODE=bogus run --check; rc_is 2 "invalid DOT_MODE refused"
run --frobnicate; rc_is 2 "unknown argument refused"

echo "== the lock survives a failure"
fresh; touch "$ST/immutable"
mkdir -p "$T/failbin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$T/failbin/install"; chmod +x "$T/failbin/install"
PATH="$T/failbin:$PATH" run --skip-nm --no-live
rc_is 1 "install failure is fatal"; has "cannot write" "says what failed"
[ -e "$ST/immutable" ] && ok "resolved.conf relocked after the failure" || bad "left unlocked"

echo "== the dispatcher hook"
fresh; run --no-live >/dev/null 2>&1
D="$ROOT/etc/NetworkManager/dispatcher.d/50-panoptes-dns"
echo "u-cafe|802-11-wireless|/etc/x|Cafe|auto|auto|no|no" >> "$ST/conns"
printf 'wlp3s0:wifi:connected\ntun0:tun:connected\n' > "$ST/devices"
printf 'Global: x\nLink 2 (wlp3s0): 10.0.0.1\n' > "$ST/dns"
: > "$ST/log"; CONNECTION_UUID=u-cafe sh "$D" wlp3s0 up
logged "nmcli modify u-cafe" "a new network's profile refuses router DNS"
logged "nmcli reapply wlp3s0" "the running connection is reapplied, so the router DNS does not come back"
logged "resolvectl dns wlp3s0 []" "its router DNS is dropped"
printf 'Global: x\nLink 2 (wlp3s0): 10.0.0.1\n' > "$ST/dns"
: > "$ST/log"; CONNECTION_UUID=u-cafe sh "$D" wlp3s0 reapply
not_logged "nmcli reapply" "no reapply on the reapply event (no loop with static servers)"
: > "$ST/log"; CONNECTION_UUID=u-cafe sh "$D" wlp3s0 dhcp4-change
not_logged "nmcli modify" "already-fixed profile left alone"
logged "resolvectl dns wlp3s0 []" "DHCP renewal: router DNS dropped again"
not_logged "nmcli reapply" "nothing to reapply once the running connection is clean"
: > "$ST/log"; CONNECTION_UUID=u-x sh "$D" tun0 up
[ -s "$ST/log" ] && bad "tunnel link touched: $(cat "$ST/log")" || ok "tunnel links left alone"
: > "$ST/log"; CONNECTION_UUID=u-cafe sh "$D" wlp3s0 down
[ -s "$ST/log" ] && bad "down event acted" || ok "down events ignored"

echo
echo "harden-dns-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
