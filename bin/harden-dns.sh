#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# harden-dns.sh — defense-in-depth DNS hardening for NetworkManager + systemd-resolved.
# Idempotent: re-runs do nothing if everything is already in the desired state.
# Targets: Linux Mint, Fedora, Fedora Asahi, Manjaro, EndeavourOS, openSUSE
# (anything using NM + resolved).
#
# Usage:
#   sudo ./harden-dns.sh [--dry-run] [--strict | --opportunistic] [--ai-nta]
#                        [--no-lock] [--skip-nm] [--skip-resolved]
#   ./harden-dns.sh --check [--strict | --opportunistic] [--quiet] [--no-live]
#
# Policy. Strict by default: DNSSEC=yes and DNSOverTLS=yes — every lookup is
# encrypted and validated, or it fails. --opportunistic writes
# DNSSEC=allow-downgrade and DNSOverTLS=opportunistic instead: encrypted and
# validated whenever the network allows it, so a captive portal's sign-in page
# still resolves, at the price of a possible downgrade. The policy is recorded
# in resolved.conf, so a later run (or --check) keeps it until you pass the
# other flag. Environment overrides win over both flags: PRIMARY_DNS,
# FALLBACK_DNS, DOMAINS, DNSSEC_MODE, DOT_MODE.
#
# What it sets up:
#   NetworkManager   DNS through systemd-resolved; ignore-auto-dns on every
#                    connection; a dispatcher hook that does the same for every
#                    network joined later (NetworkManager does not accept
#                    ignore-auto-dns as a conf.d default) and drops what
#                    resolved holds for the link
#   systemd-resolved resolved.conf with the policy, locked with chattr +i
#                    (--no-lock leaves it writable); panoptes-dns-primary.timer,
#                    which moves resolved back to the first DNS= server once it
#                    answers again: resolved moves down the list after one
#                    timed-out query (a resume, a roam) and never moves back
#   --ai-nta         a negative trust anchor for the ai. zone: systemd-resolved
#                    rejects the zone's NSEC3 opt-out proofs, so every .ai name
#                    fails with DNSSEC on. --check tells you when you need it.
#
# --check is read-only and needs no root. It checks the configuration and the
# live resolver: the policy in effect, overrides, /etc/resolv.conf on the stub,
# no per-link DNS, which server is answering, the return-to-first-server timer,
# the dispatcher hook, Cloudflare WARP in tunnel-only mode, and
# — unless --no-live — that a lookup resolves, travels over TLS on port 853,
# and that DNSSEC rejects dnssec-failed.org. Exit 0 = hardened, 1 = a problem,
# 2 = usage. --quiet prints only problems and the summary.
#
# Without --check, the run ends with the same check and exits with its result.

LC_ALL=C
export LC_ALL

# Test hook: prefix for every file path (the test suite runs against a fixture tree).
R="${HARDEN_DNS_ROOT:-}"

# Read the policy environment before any default is applied: an explicit value wins.
ENV_DNSSEC="${DNSSEC_MODE:-}"
ENV_DOT="${DOT_MODE:-}"
PRIMARY_DNS="${PRIMARY_DNS:-94.140.14.14#dns.adguard-dns.com 94.140.15.15#dns.adguard-dns.com 9.9.9.9#dns.quad9.net}"
FALLBACK_DNS="${FALLBACK_DNS:-9.9.9.9#dns.quad9.net 1.1.1.2#security.cloudflare-dns.com}"
DOMAINS="${DOMAINS:-~.}"
CHECK_NAME="${CHECK_NAME:-example.com}"
CHECK_AI_NAME="${CHECK_AI_NAME:-claude.ai}"
CHECK_BOGUS_NAME="${CHECK_BOGUS_NAME:-dnssec-failed.org}"

DO_LOCK=1; DRY_RUN=0; SKIP_RESOLVED=0; SKIP_NM=0; CHECK=0; QUIET=0; LIVE=1; AI_NTA=0; FLAG_POLICY=""
for arg in "$@"; do
  case "$arg" in
    --check)         CHECK=1 ;;
    --quiet|-q)      QUIET=1 ;;
    --no-live)       LIVE=0 ;;
    --strict)        FLAG_POLICY=strict ;;
    --opportunistic) FLAG_POLICY=opportunistic ;;
    --ai-nta)        AI_NTA=1 ;;
    --no-lock)       DO_LOCK=0 ;;
    --dry-run|-n)    DRY_RUN=1 ;;
    --skip-nm)       SKIP_NM=1 ;;
    --skip-resolved) SKIP_RESOLVED=1 ;;
    -h|--help) sed -n '/^# harden-dns\.sh —/,/^$/p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) echo "unknown arg: $arg" >&2; exit 2 ;;
  esac
done

CONF="$R/etc/systemd/resolved.conf"
DROPIN="$R/etc/NetworkManager/conf.d/00-resolved-dns.conf"
DISPATCHER="$R/etc/NetworkManager/dispatcher.d/50-panoptes-dns"
NTA="$R/etc/dnssec-trust-anchors.d/panoptes-ai.negative"
PRIMARY_UNIT=panoptes-dns-primary
PRIMARY_HELPER="$R/usr/local/libexec/panoptes-dns-primary"
PRIMARY_SERVICE="$R/etc/systemd/system/$PRIMARY_UNIT.service"
PRIMARY_TIMER="$R/etc/systemd/system/$PRIMARY_UNIT.timer"
RESOLV="$R/etc/resolv.conf"
RESOLVED_DROPIN_DIRS="$R/etc/systemd/resolved.conf.d $R/run/systemd/resolved.conf.d $R/usr/local/lib/systemd/resolved.conf.d $R/usr/lib/systemd/resolved.conf.d"
NTA_DIRS="$R/etc/dnssec-trust-anchors.d $R/run/dnssec-trust-anchors.d $R/usr/local/lib/dnssec-trust-anchors.d $R/usr/lib/dnssec-trust-anchors.d"
MARKER_PREFIX="# Managed by Panoptes harden-dns.sh — policy:"

bold(){ [ "$QUIET" -eq 1 ] || printf '\033[1m%s\033[0m\n' "$*"; }
ok()  { [ "$QUIET" -eq 1 ] || printf '  ✓ %s\n' "$*"; }
say() { printf '  • %s\n' "$*"; }
warn(){ printf '  ! %s\n' "$*" >&2; }
die() { printf '  ✗ %s\n' "$*" >&2; exit 1; }
do_or_say(){ if [ "$DRY_RUN" -eq 1 ]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi; }

FAILS=0; WARNS=0
c_ok()  { ok "$*"; }
c_warn(){ WARNS=$((WARNS + 1)); printf '  ! %s\n' "$*"; }
c_fail(){ FAILS=$((FAILS + 1)); printf '  ✗ %s\n' "$*"; }

TMPD=$(mktemp -d) || die "mktemp failed"
CONF_LOCKED_BY_US=0
# shellcheck disable=SC2329  # invoked by the EXIT trap below
cleanup(){
  if [ "$CONF_LOCKED_BY_US" -eq 1 ] && [ "$DRY_RUN" -eq 0 ]; then chattr +i "$CONF" 2>/dev/null; fi
  rm -rf "$TMPD"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# --- policy ------------------------------------------------------------------
marker_policy(){  # prints "DNSSEC DOT" from the marker line in resolved.conf, or nothing
  [ -r "$CONF" ] || return 0
  grep -F -- "$MARKER_PREFIX" "$CONF" 2>/dev/null | head -1 \
    | sed -n 's/.*policy: DNSSEC=\([a-z-]*\) DNSOverTLS=\([a-z]*\).*/\1 \2/p'
}
if [ -n "$ENV_DNSSEC$ENV_DOT" ]; then
  DNSSEC_MODE="${ENV_DNSSEC:-yes}"; DOT_MODE="${ENV_DOT:-yes}"; POLICY_FROM="environment"
elif [ "$FLAG_POLICY" = opportunistic ]; then
  DNSSEC_MODE=allow-downgrade; DOT_MODE=opportunistic; POLICY_FROM="--opportunistic"
elif [ "$FLAG_POLICY" = strict ]; then
  DNSSEC_MODE=yes; DOT_MODE=yes; POLICY_FROM="--strict"
else
  mp=$(marker_policy)
  if [ -n "$mp" ]; then
    DNSSEC_MODE=${mp% *}; DOT_MODE=${mp#* }; POLICY_FROM="recorded in resolved.conf"
  else
    DNSSEC_MODE=yes; DOT_MODE=yes; POLICY_FROM="default (strict)"
  fi
fi
case "$DNSSEC_MODE" in yes|allow-downgrade|no) ;; *) echo "invalid DNSSEC_MODE: $DNSSEC_MODE (yes, allow-downgrade, no)" >&2; exit 2 ;; esac
case "$DOT_MODE" in yes|opportunistic|no) ;; *) echo "invalid DOT_MODE: $DOT_MODE (yes, opportunistic, no)" >&2; exit 2 ;; esac
if [ "$DNSSEC_MODE" = yes ] && [ "$DOT_MODE" = yes ]; then POLICY_NAME=strict
elif [ "$DNSSEC_MODE" = allow-downgrade ] && [ "$DOT_MODE" = opportunistic ]; then POLICY_NAME=opportunistic
else POLICY_NAME=custom; fi
POLICY_FLAG=""
case "$POLICY_NAME" in strict) POLICY_FLAG="" ;; opportunistic) POLICY_FLAG=" --opportunistic" ;; esac

# --- the files harden-dns.sh owns ---------------------------------------------
nm_dropin_text(){
  cat <<'EOF'
# Managed by harden-dns.sh: route DNS through systemd-resolved.
# DHCP-pushed DNS is refused per connection (ignore-auto-dns) and, for networks
# joined later, by dispatcher.d/50-panoptes-dns: NetworkManager does not accept
# ipv4/ipv6.ignore-auto-dns as a [connection] default here.
[main]
dns=systemd-resolved
systemd-resolved=true
rc-manager=symlink
EOF
}

dispatcher_text(){
  cat <<'EOF'
#!/bin/sh
# Installed by Panoptes harden-dns.sh — https://github.com/doug445/Panoptes
# SPDX-License-Identifier: MIT
#
# NetworkManager takes ipv4/ipv6.ignore-auto-dns only per connection, not as a
# conf.d default, so a network joined after harden-dns.sh ran would hand its
# router's DNS to systemd-resolved. On every Wi-Fi/Ethernet up and DHCP change
# this sets ignore-auto-dns on the profile and drops what resolved holds for the
# link, so only the global (DNS-over-TLS) servers answer. VPN and tunnel links
# are left alone.
iface=$1
action=$2
[ -n "$iface" ] || exit 0
case "$action" in
  up|dhcp4-change|dhcp6-change|reapply) ;;
  *) exit 0 ;;
esac
case "$(nmcli -g GENERAL.TYPE device show "$iface" 2>/dev/null)" in
  wifi|ethernet) ;;
  *) exit 0 ;;
esac
if [ -n "$CONNECTION_UUID" ]; then
  v4=$(nmcli -g ipv4.ignore-auto-dns connection show "$CONNECTION_UUID" 2>/dev/null)
  v6=$(nmcli -g ipv6.ignore-auto-dns connection show "$CONNECTION_UUID" 2>/dev/null)
  if [ "$v4" != yes ] || [ "$v6" != yes ]; then
    nmcli connection modify "$CONNECTION_UUID" ipv4.ignore-auto-dns yes ipv6.ignore-auto-dns yes 2>/dev/null
  fi
fi
# The running connection keeps the DNS it was handed at connect time, and
# NetworkManager gives it to resolved again whenever resolved restarts: the
# profile change alone does not hold. Reapply makes the running connection drop
# it. Never on the reapply event itself, so a profile with its own static
# servers cannot loop.
if [ "$action" != reapply ] && [ -n "$(nmcli -g IP4.DNS,IP6.DNS device show "$iface" 2>/dev/null | tr -d '[:space:]')" ]; then
  timeout 20 nmcli device reapply "$iface" >/dev/null 2>&1
fi
resolvectl dns "$iface" "" 2>/dev/null
resolvectl domain "$iface" "" 2>/dev/null
exit 0
EOF
}

primary_helper_text(){
  cat <<'EOF'
#!/bin/sh
# Installed by Panoptes harden-dns.sh — https://github.com/doug445/Panoptes
# SPDX-License-Identifier: MIT
#
# systemd-resolved moves to the next DNS= server whenever a query times out —
# after a resume, a Wi-Fi roam or a VPN reconnect — and never moves back, so a
# few seconds offline leave it on the last-resort server until it restarts.
# panoptes-dns-primary.timer runs this every minute. When resolved is on a
# later server and the first one answers again (a TLS handshake with a valid
# certificate under DNS-over-TLS, a TCP connection otherwise), it reloads
# resolved, which starts again from the first server. Otherwise it changes
# nothing and prints nothing.
status=$(resolvectl status 2>/dev/null) || exit 0
# The Global section ends at the first "Link" header.
cur=$(printf '%s\n' "$status" | sed -n '/^Link /q; s/^[[:space:]]*Current DNS Server:[[:space:]]*//p' | head -1)
first=$(resolvectl dns 2>/dev/null | sed -n 's/^Global:[[:space:]]*//p' | head -1 | awk '{print $1}')
[ -n "$cur" ] && [ -n "$first" ] && [ "$cur" != "$first" ] || exit 0

# ADDRESS[:PORT][%IFACE][#NAME], IPv6 in brackets when it carries a port.
addr=$first sni='' port=''
case "$addr" in *'#'*) sni=${addr#*#}; addr=${addr%%#*} ;; esac
case "$addr" in
  \[*\]:*) port=${addr##*]:}; addr=${addr#\[}; addr=${addr%%]*} ;;
  \[*\])   addr=${addr#\[}; addr=${addr%]} ;;
  *:*:*)   ;;
  *:*)     port=${addr##*:}; addr=${addr%:*} ;;
esac
addr=${addr%%\%*}
dot=$(resolvectl dnsovertls 2>/dev/null | sed -n 's/^Global:[[:space:]]*//p' | head -1)
if [ "$dot" = no ]; then port=${port:-53}; else port=${port:-853}; fi
case "$addr" in *:*) hp="[$addr]:$port" ;; *) hp="$addr:$port" ;; esac

answers(){
  if [ "$dot" != no ] && command -v openssl >/dev/null 2>&1; then
    if [ -n "$sni" ]; then
      timeout 8 openssl s_client -connect "$hp" -servername "$sni" -verify_hostname "$sni" -verify_return_error </dev/null >/dev/null 2>&1
    else
      timeout 8 openssl s_client -connect "$hp" -verify_ip "$addr" -verify_return_error </dev/null >/dev/null 2>&1
    fi
  elif command -v bash >/dev/null 2>&1; then
    # shellcheck disable=SC2016  # $1 and $2 are bash's, passed below
    timeout 5 bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$addr" "$port" 2>/dev/null
  else
    return 1
  fi
}
answers || exit 0
echo "resolved is on $cur, but $first answers again: reloading systemd-resolved to return to it"
systemctl reload-or-restart systemd-resolved
EOF
}

primary_service_text(){
  cat <<'EOF'
# Installed by Panoptes harden-dns.sh — https://github.com/doug445/Panoptes
[Unit]
Description=Panoptes: return systemd-resolved to its first DNS server
Documentation=https://github.com/doug445/Panoptes
After=systemd-resolved.service

[Service]
Type=oneshot
ExecStart=/usr/local/libexec/panoptes-dns-primary
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
EOF
}

primary_timer_text(){
  cat <<'EOF'
# Installed by Panoptes harden-dns.sh — https://github.com/doug445/Panoptes
[Unit]
Description=Panoptes: keep systemd-resolved on its first DNS server
Documentation=https://github.com/doug445/Panoptes

[Timer]
OnBootSec=2min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF
}

resolved_text(){
  cat <<EOF
$MARKER_PREFIX DNSSEC=$DNSSEC_MODE DNSOverTLS=$DOT_MODE
# Change it with: sudo harden-dns.sh --strict | --opportunistic
[Resolve]
DNS=$PRIMARY_DNS
FallbackDNS=$FALLBACK_DNS
Domains=$DOMAINS
DNSSEC=$DNSSEC_MODE
DNSOverTLS=$DOT_MODE
MulticastDNS=no
LLMNR=no
EOF
}

nta_text(){
  cat <<'EOF'
; Installed by Panoptes harden-dns.sh --ai-nta.
; systemd-resolved rejects the ai. zone's NSEC3 opt-out proof for unsigned
; delegations, so with DNSSEC on every .ai name fails ("no-signature"). This
; turns off local validation for ai. only; DNS-over-TLS still protects the
; channel, and the upstream resolver still validates.
ai
EOF
}

# --- helpers -------------------------------------------------------------------
conf_get(){  # last value of KEY in resolved.conf (comments ignored)
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$CONF" 2>/dev/null | tail -1
}
is_immutable(){ lsattr "$1" 2>/dev/null | awk '{print $1}' | grep -q i; }
selinux_label_ok(){  # 0 when SELinux is off or the file carries the policy's type
  [ -z "$R" ] || return 0
  command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled || return 0
  command -v matchpathcon >/dev/null 2>&1 || return 0
  local want have
  want=$(matchpathcon -n "$1" 2>/dev/null | cut -d: -f3)
  have=$(stat -c %C "$1" 2>/dev/null | cut -d: -f3)
  [ -z "$want" ] || [ "$want" = "$have" ]
}
fix_label(){ [ -z "$R" ] && command -v restorecon >/dev/null 2>&1 && restorecon -F "$1" 2>/dev/null; return 0; }
put_owned(){  # put_owned TEXT_FUNCTION PATH MODE — install a file harden-dns.sh owns; returns 0 if it changed
  "$1" > "$TMPD/owned" || die "cannot write a temporary file"
  if [ -f "$2" ] && cmp -s "$TMPD/owned" "$2" && [ "$(stat -c %a "$2" 2>/dev/null)" = "${3#0}" ] && selinux_label_ok "$2"; then
    ok "already in place: $2"; return 1
  fi
  say "installing $2"
  if [ -f "$2" ] && ! cmp -s "$TMPD/owned" "$2"; then
    do_or_say cp -a "$2" "$2.bak.$(date -u +%Y%m%dT%H%M%SZ)" || die "cannot back up $2"
  fi
  do_or_say install -D -m "$3" "$TMPD/owned" "$2" || die "cannot write $2"
  [ "$DRY_RUN" -eq 1 ] || fix_label "$2"
  return 0
}
ai_nta_present(){
  local d f
  for d in $NTA_DIRS; do
    for f in "$d"/*.negative; do
      [ -f "$f" ] || continue
      grep -qxE '[[:space:]]*ai\.?[[:space:]]*' "$f" && return 0
    done
  done
  return 1
}
# resolvectl wraps long lines to the terminal (or 80 columns without one) on
# indented continuation lines; join them before parsing. The per-scope
# subcommands (dns, dnssec, dnsovertls) print "Global: …" / "Link N (dev): …".
scope_lines(){  # resolvectl SUBCOMMAND, one "Scope: values" line per scope
  resolvectl "$1" 2>/dev/null | awk '
    /^[[:space:]]/ { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); if ($0 != "") line = line " " $0; next }
    { if (line != "") print line; line = $0; sub(/[[:space:]]+$/, "", line) }
    END { if (line != "") print line }'
}
global_value(){ scope_lines "$1" | sed -n 's/^Global:[[:space:]]*//p' | head -1; }
current_server(){  # the global "Current DNS Server" (empty before the first lookup)
  resolvectl status 2>/dev/null | sed -n '/^Link /q; s/^[[:space:]]*Current DNS Server:[[:space:]]*//p' | head -1
}
wcli(){ timeout 8 warp-cli --accept-tos "$@" 2>/dev/null; }

# --- the check -------------------------------------------------------------------
run_check(){
  FAILS=0; WARNS=0
  local v servers s cur link rest out rc i

  bold "policy: $POLICY_NAME (DNSSEC=$DNSSEC_MODE, DNSOverTLS=$DOT_MODE — $POLICY_FROM)"

  bold "systemd-resolved configuration"
  if ! systemctl is-active --quiet systemd-resolved 2>/dev/null; then
    c_fail "systemd-resolved is not running — nothing below can hold"
  fi
  if [ ! -r "$CONF" ]; then
    c_fail "$CONF missing or unreadable"
  else
    v=$(conf_get DNSSEC)
    if [ "$v" = "$DNSSEC_MODE" ]; then c_ok "DNSSEC=$v"; else c_fail "DNSSEC=${v:-unset} in resolved.conf, policy wants $DNSSEC_MODE"; fi
    v=$(conf_get DNSOverTLS)
    if [ "$v" = "$DOT_MODE" ]; then c_ok "DNSOverTLS=$v"; else c_fail "DNSOverTLS=${v:-unset} in resolved.conf, policy wants $DOT_MODE"; fi
    v=$(conf_get Domains)
    case " $v " in *" ~. "*) c_ok "Domains=~. (every lookup goes to the global servers)" ;;
                   *) c_fail "Domains=${v:-unset} — without ~. a link's own servers can still answer" ;; esac
    v=$(conf_get LLMNR)
    if [ "$v" = no ]; then c_ok "LLMNR=no"; else c_fail "LLMNR=${v:-unset} (names leak to the LAN)"; fi
    v=$(conf_get MulticastDNS)
    if [ "$v" = no ]; then c_ok "MulticastDNS=no"; else c_fail "MulticastDNS=${v:-unset} (names leak to the LAN)"; fi
    servers=$(conf_get DNS)
    if [ -z "$servers" ]; then
      c_fail "DNS= is empty — resolved would use the link's (router's) servers"
    else
      c_ok "DNS=$servers"
      if [ "$DOT_MODE" != no ]; then
        for s in $servers; do
          case "$s" in *#?*) ;; *) c_warn "$s has no #hostname: its TLS certificate is checked against the IP only, without SNI" ;; esac
        done
      fi
    fi
    if is_immutable "$CONF"; then c_ok "resolved.conf locked (chattr +i)"
    else c_warn "resolved.conf is not locked — anything with root can rewrite it (harden-dns.sh locks it unless --no-lock)"; fi
  fi
  for d in $RESOLVED_DROPIN_DIRS; do
    for f in "$d"/*.conf; do
      [ -f "$f" ] || continue
      if grep -qE '^[[:space:]]*(DNS|FallbackDNS|Domains|DNSSEC|DNSOverTLS|LLMNR|MulticastDNS)[[:space:]]*=' "$f"; then
        c_warn "drop-in $f sets resolver policy and overrides resolved.conf: $(grep -hE '^[[:space:]]*(DNS|FallbackDNS|Domains|DNSSEC|DNSOverTLS|LLMNR|MulticastDNS)[[:space:]]*=' "$f" | tr '\n' ' ')"
      fi
    done
  done

  bold "systemd-resolved live state"
  if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
    v=$(global_value dnsovertls)
    if [ "$v" = "$DOT_MODE" ]; then c_ok "running with DNS-over-TLS $v"
    else c_fail "running with DNS-over-TLS '${v:-unknown}', policy wants $DOT_MODE — restart systemd-resolved, or remove the overriding drop-in"; fi
    v=$(global_value dnssec)
    if [ "$v" = "$DNSSEC_MODE" ]; then c_ok "running with DNSSEC $v"
    else c_fail "running with DNSSEC '${v:-unknown}', policy wants $DNSSEC_MODE — restart systemd-resolved, or remove the overriding drop-in"; fi
    v=$(global_value dns)
    if [ -z "$v" ]; then c_fail "no global DNS servers in effect"
    else
      c_ok "global servers: $v"
      case " $v " in *" 127.0.2."*) c_fail "WARP's DNS proxy (127.0.2.x) is a global server — WARP is handling DNS" ;; esac
      s=${v%% *}; cur=$(current_server)
      if [ -z "$cur" ]; then :
      elif [ "$cur" = "$s" ]; then c_ok "answering from the first server, $s"
      else c_warn "answering from $cur, not the first server $s — resolved moves down a server when a query times out; $PRIMARY_UNIT.timer moves it back within a minute of $s answering"; fi
    fi
    while IFS= read -r line; do
      link=$(printf '%s\n' "$line" | sed -n 's/^Link [0-9]* (\(.*\)):.*/\1/p')
      [ -n "$link" ] || continue
      rest=$(printf '%s\n' "$line" | sed 's/^Link [0-9]* ([^)]*)://; s/^[[:space:]]*//')
      if [ -n "$rest" ]; then c_fail "link $link carries its own DNS servers ($rest) — they bypass the policy"; fi
    done < <(scope_lines dns)
  fi
  if [ -L "$RESOLV" ]; then
    v=$(readlink "$RESOLV")
    case "$v" in
      */run/systemd/resolve/stub-resolv.conf|*/usr/lib/systemd/resolv.conf) c_ok "/etc/resolv.conf → resolved's stub" ;;
      *) c_fail "/etc/resolv.conf → $v — programs reading it bypass resolved (and DNS-over-TLS)" ;;
    esac
  elif [ -f "$RESOLV" ]; then
    if grep -E '^[[:space:]]*nameserver' "$RESOLV" | grep -qvE 'nameserver[[:space:]]+127\.0\.0\.53([[:space:]]|$)'; then
      c_fail "/etc/resolv.conf lists servers other than the stub 127.0.0.53 — programs reading it bypass resolved"
    else c_ok "/etc/resolv.conf points at the stub 127.0.0.53"; fi
  else
    c_fail "/etc/resolv.conf is missing"
  fi

  bold "return to the first server"
  if cmp -s <(primary_helper_text) "$PRIMARY_HELPER" && [ -x "$PRIMARY_HELPER" ] \
     && cmp -s <(primary_service_text) "$PRIMARY_SERVICE" && cmp -s <(primary_timer_text) "$PRIMARY_TIMER"; then
    if [ -z "$R" ] && [ "$(stat -c %U "$PRIMARY_HELPER" 2>/dev/null)" != root ]; then
      c_fail "$PRIMARY_HELPER is not owned by root"
    elif ! selinux_label_ok "$PRIMARY_HELPER"; then
      c_fail "$PRIMARY_HELPER has the wrong SELinux label — run: sudo restorecon -F $PRIMARY_HELPER"
    elif ! systemctl is-enabled --quiet "$PRIMARY_UNIT.timer" 2>/dev/null || ! systemctl is-active --quiet "$PRIMARY_UNIT.timer" 2>/dev/null; then
      c_fail "$PRIMARY_UNIT.timer is not enabled and running — after an outage resolved stays on a later server"
    else
      c_ok "$PRIMARY_UNIT.timer moves resolved back to the first server after an outage"
    fi
  else
    c_fail "$PRIMARY_UNIT helper or units missing or changed — after an outage resolved stays on a later server"
  fi

  if [ "$SKIP_NM" -eq 0 ]; then
    bold "NetworkManager"
    if ! command -v nmcli >/dev/null 2>&1 || ! systemctl is-active --quiet NetworkManager 2>/dev/null; then
      c_warn "NetworkManager not active — its checks skipped"
    else
      if cmp -s <(nm_dropin_text) "$DROPIN"; then c_ok "drop-in $DROPIN"
      else c_fail "drop-in $DROPIN missing or not the one harden-dns.sh writes"; fi
      if cmp -s <(dispatcher_text) "$DISPATCHER" && [ -x "$DISPATCHER" ]; then
        if [ -z "$R" ] && [ "$(stat -c %U "$DISPATCHER" 2>/dev/null)" != root ]; then
          c_fail "dispatcher hook $DISPATCHER is not owned by root — NetworkManager will not run it"
        elif ! selinux_label_ok "$DISPATCHER"; then
          c_fail "dispatcher hook $DISPATCHER has the wrong SELinux label — run: sudo restorecon -F $DISPATCHER"
        else c_ok "dispatcher hook $DISPATCHER (networks joined later refuse router DNS)"; fi
      else
        c_fail "dispatcher hook $DISPATCHER missing, changed or not executable — a network joined later takes its router's DNS"
      fi
      local uuid type file name m4 m6 v4 v6 bad n=0
      while IFS=: read -r uuid type file; do
        [ -n "$uuid" ] || continue
        [ "$type" = loopback ] && continue
        name=$(nmcli -g connection.id connection show "$uuid" 2>/dev/null); [ -n "$name" ] || name=$uuid
        case "$file" in /run/*)
          c_ok "connection '$name' is a runtime profile (libvirt, containers, an external tool) — skipped"; continue ;;
        esac
        n=$((n + 1))
        m4=$(nmcli -g ipv4.method connection show "$uuid" 2>/dev/null)
        m6=$(nmcli -g ipv6.method connection show "$uuid" 2>/dev/null)
        v4=$(nmcli -g ipv4.ignore-auto-dns connection show "$uuid" 2>/dev/null | tr '\n' ',' | sed 's/,*$//;s/,,*/,/g')
        v6=$(nmcli -g ipv6.ignore-auto-dns connection show "$uuid" 2>/dev/null | tr '\n' ',' | sed 's/,*$//;s/,,*/,/g')
        bad=""
        if [ "$m4" = auto ] && [ "$v4" != yes ]; then bad="ipv4"; fi
        case "$m6" in auto|dhcp) if [ "$v6" != yes ]; then bad="${bad:+$bad and }ipv6"; fi ;; esac
        if [ -z "$bad" ]; then c_ok "connection '$name' refuses pushed DNS"
        else c_fail "connection '$name' accepts DNS its network pushes over $bad"; fi
      done < <(nmcli -t -f UUID,TYPE,FILENAME connection show 2>/dev/null)
      [ "$n" -gt 0 ] || c_warn "NetworkManager lists no connections"
    fi
  fi

  bold "Cloudflare WARP"
  if ! command -v warp-cli >/dev/null 2>&1; then
    c_ok "not installed — nothing to check"
  elif ! systemctl is-active --quiet warp-svc 2>/dev/null || ! wcli status >/dev/null; then
    c_warn "the WARP daemon is not running — its mode cannot be read"
  else
    v=$(wcli settings | sed -n 's/.*Mode:[[:space:]]*//p' | head -1)
    if [ "$v" = TunnelOnly ]; then c_ok "mode TunnelOnly — WARP carries traffic and never answers DNS"
    else c_fail "WARP mode is '${v:-unknown}', not TunnelOnly — WARP is handling DNS (fix: warp-setup.sh --mode tunnel_only)"; fi
  fi

  if [ "$LIVE" -eq 1 ] && systemctl is-active --quiet systemd-resolved 2>/dev/null; then
    bold "live lookups"
    out=$(timeout 20 resolvectl query --cache=no "$CHECK_NAME" 2>&1); rc=$?
    if [ "$rc" -ne 0 ]; then
      c_fail "$CHECK_NAME does not resolve: $(printf '%s\n' "$out" | tail -1)"
    else
      c_ok "$CHECK_NAME resolves"
      if [ "$DOT_MODE" != no ]; then
        if ! command -v ss >/dev/null 2>&1; then c_warn "ss not installed — DNS-over-TLS not proven"
        else
          i=0; v=""
          while [ "$i" -lt 3 ]; do
            v=$(ss -Htn state established '( dport = :853 )' 2>/dev/null)
            [ -n "$v" ] && break
            i=$((i + 1)); timeout 20 resolvectl query --cache=no "$CHECK_NAME" >/dev/null 2>&1
          done
          if [ -n "$v" ]; then c_ok "lookups travel over TLS (port 853 connection open)"
          elif [ "$DOT_MODE" = yes ]; then c_fail "no TLS connection on port 853 after a lookup — DNS-over-TLS is not in use"
          else c_warn "no TLS connection on port 853 after a lookup — resolved fell back to plain DNS on this network"; fi
        fi
      fi
      if [ "$DNSSEC_MODE" != no ]; then
        out=$(timeout 20 resolvectl query --cache=no "$CHECK_BOGUS_NAME" 2>&1)
        case "$out" in
          *"DNSSEC validation failed"*) c_ok "$CHECK_BOGUS_NAME rejected — DNSSEC is validating" ;;
          *)
            if [ "$DNSSEC_MODE" = yes ]; then c_fail "$CHECK_BOGUS_NAME was not rejected — DNSSEC is not validating ($(printf '%s\n' "$out" | tail -1))"
            else c_warn "$CHECK_BOGUS_NAME was not rejected — resolved downgraded DNSSEC on this network ($(printf '%s\n' "$out" | tail -1))"; fi ;;
        esac
        out=$(timeout 20 resolvectl query --cache=no "$CHECK_AI_NAME" 2>&1); rc=$?
        if [ "$rc" -eq 0 ]; then
          if ai_nta_present; then c_ok "$CHECK_AI_NAME resolves (.ai negative trust anchor in place)"
          else c_ok "$CHECK_AI_NAME resolves (.ai validates without a trust-anchor exception)"; fi
        else
          case "$out" in
            *"DNSSEC validation failed"*) c_fail "$CHECK_AI_NAME fails DNSSEC — systemd-resolved rejects the ai. zone; every .ai name is unreachable (fix: sudo harden-dns.sh$POLICY_FLAG --ai-nta)" ;;
            *) c_warn "$CHECK_AI_NAME does not resolve: $(printf '%s\n' "$out" | tail -1)" ;;
          esac
        fi
      fi
    fi
  fi

  echo
  if [ "$FAILS" -eq 0 ]; then
    printf '  ✓ DNS hardening in place (%s policy)%s\n' "$POLICY_NAME" "$([ "$WARNS" -gt 0 ] && printf ', %d warning(s)' "$WARNS")"
    return 0
  fi
  printf '  ✗ %d problem(s), %d warning(s) — fix: sudo harden-dns.sh%s\n' "$FAILS" "$WARNS" "$POLICY_FLAG"
  if [ "$POLICY_FROM" = "default (strict)" ] && [ "$(conf_get DNSSEC)" = allow-downgrade ] && [ "$(conf_get DNSOverTLS)" = opportunistic ]; then
    printf '    resolved.conf holds the opportunistic policy, unrecorded — to keep it: harden-dns.sh --check --opportunistic, sudo harden-dns.sh --opportunistic\n'
  fi
  return 1
}

if [ "$CHECK" -eq 1 ]; then
  run_check
  exit $?
fi

[ "$(id -u)" -eq 0 ] || die "must run as root (use sudo) — or --check, which needs no root"

# Everything below routes DNS through systemd-resolved. Pointing NetworkManager at
# it while it is not running would leave /etc/resolv.conf on a stub nobody answers.
if ! systemctl is-active --quiet systemd-resolved 2>/dev/null; then
  if command -v zypper >/dev/null 2>&1; then hint="sudo zypper install systemd-resolved && sudo systemctl enable --now systemd-resolved"
  elif command -v apt-get >/dev/null 2>&1; then hint="sudo apt-get install systemd-resolved   (it enables itself)"
  elif command -v dnf >/dev/null 2>&1; then hint="sudo dnf install systemd-resolved && sudo systemctl enable --now systemd-resolved"
  else hint="sudo systemctl enable --now systemd-resolved   (install it first if your distribution splits it out)"; fi
  die "systemd-resolved is not running, and this routes DNS through it. Nothing was changed. Start it first:
      $hint"
fi

# 1. NetworkManager hardening -------------------------------------------------
if [ "$SKIP_NM" -eq 0 ]; then
  bold "NetworkManager"
  if command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager 2>/dev/null; then
    nm_dropin_text > "$TMPD/dropin" || die "cannot write a temporary file"
    if [ -f "$DROPIN" ] && cmp -s "$TMPD/dropin" "$DROPIN"; then
      ok "drop-in already in desired state: $DROPIN"
    else
      say "writing $DROPIN"
      if [ -f "$DROPIN" ]; then do_or_say cp -a "$DROPIN" "$DROPIN.bak.$(date -u +%Y%m%dT%H%M%SZ)" || die "cannot back up $DROPIN"; fi
      do_or_say install -D -m 0644 "$TMPD/dropin" "$DROPIN" || die "cannot write $DROPIN"
      [ "$DRY_RUN" -eq 1 ] || fix_label "$DROPIN"
      do_or_say nmcli general reload conf,dns-rc || warn "nmcli could not reload its configuration — restart NetworkManager"
    fi

    dispatcher_text > "$TMPD/dispatcher" || die "cannot write a temporary file"
    if [ -x "$DISPATCHER" ] && cmp -s "$TMPD/dispatcher" "$DISPATCHER" && selinux_label_ok "$DISPATCHER"; then
      ok "dispatcher hook already in place: $DISPATCHER"
    else
      say "installing the dispatcher hook $DISPATCHER (networks joined later refuse router DNS)"
      if [ -f "$DISPATCHER" ] && ! cmp -s "$TMPD/dispatcher" "$DISPATCHER"; then
        do_or_say cp -a "$DISPATCHER" "$DISPATCHER.bak.$(date -u +%Y%m%dT%H%M%SZ)" || die "cannot back up $DISPATCHER"
      fi
      do_or_say install -D -m 0755 "$TMPD/dispatcher" "$DISPATCHER" || die "cannot write $DISPATCHER"
      [ "$DRY_RUN" -eq 1 ] || fix_label "$DISPATCHER"
    fi

    say "retrofitting per-connection ignore-auto-dns:"
    while IFS=: read -r u type file; do
      [ -n "$u" ] || continue
      [ "$type" = loopback ] && continue
      name=$(nmcli -g connection.id connection show "$u" 2>/dev/null)
      [ -n "$name" ] || name="$u"
      # Runtime profiles (libvirt bridges and taps, containers) are not ours to persist.
      case "$file" in /run/*) ok "  $name: runtime profile, left alone"; continue ;; esac
      v4=$(nmcli -g ipv4.ignore-auto-dns connection show "$u" 2>/dev/null | tr '\n' ',' | sed 's/,*$//;s/,,*/,/g')
      v6=$(nmcli -g ipv6.ignore-auto-dns connection show "$u" 2>/dev/null | tr '\n' ',' | sed 's/,*$//;s/,,*/,/g')
      if [ "$v4" = "yes" ] && [ "$v6" = "yes" ]; then
        ok "  $name: already yes/yes"
      elif do_or_say nmcli connection modify "$u" ipv4.ignore-auto-dns yes ipv6.ignore-auto-dns yes; then
        [ "$DRY_RUN" -eq 0 ] && say "  $name: set yes/yes (was v4=$v4 v6=$v6)"
      else
        warn "  $name: nmcli could not modify it"
      fi
    done < <(nmcli -t -f UUID,TYPE,FILENAME connection show)

  else
    warn "NetworkManager not active — skipping NM hardening"
  fi
fi

# 2. systemd-resolved + lock --------------------------------------------------
if [ "$SKIP_RESOLVED" -eq 0 ]; then
  bold "systemd-resolved ($POLICY_NAME: DNSSEC=$DNSSEC_MODE, DNSOverTLS=$DOT_MODE — $POLICY_FROM)"
  RESTART=0
  if [ ! -e "$CONF" ]; then
    # Some distributions ship only /usr/lib/systemd/resolved.conf (openSUSE Leap
    # 16 does): the file in /etc is ours to create, and takes precedence.
    say "$CONF does not exist — creating it"
  fi
  resolved_text > "$TMPD/resolved" || die "cannot write a temporary file"
  was_immutable=0
  is_immutable "$CONF" && was_immutable=1

  if cmp -s "$TMPD/resolved" "$CONF"; then
    ok "resolved.conf already in desired state"
  else
    say "updating $CONF"
    if [ "$was_immutable" -eq 1 ]; then
      # From here on every exit path, a failure or Ctrl-C included, relocks it.
      CONF_LOCKED_BY_US=1
      do_or_say chattr -i "$CONF" || die "cannot unlock $CONF"
    fi
    if [ -e "$CONF" ]; then do_or_say cp -a "$CONF" "$CONF.bak.$(date -u +%Y%m%dT%H%M%SZ)" || die "cannot back up $CONF"; fi
    do_or_say install -D -m 0644 "$TMPD/resolved" "$CONF" || die "cannot write $CONF"
    [ "$DRY_RUN" -eq 1 ] || fix_label "$CONF"
    RESTART=1
  fi

  if [ "$AI_NTA" -eq 1 ]; then
    nta_text > "$TMPD/nta" || die "cannot write a temporary file"
    if cmp -s "$TMPD/nta" "$NTA"; then
      ok "ai. negative trust anchor already in place: $NTA"
    else
      say "installing the ai. negative trust anchor $NTA"
      do_or_say install -D -m 0644 "$TMPD/nta" "$NTA" || die "cannot write $NTA"
      [ "$DRY_RUN" -eq 1 ] || fix_label "$NTA"
      RESTART=1
    fi
  fi

  if [ "$RESTART" -eq 1 ]; then
    do_or_say systemctl restart systemd-resolved || die "systemd-resolved did not restart — check: journalctl -u systemd-resolved"
  fi

  if [ "$DO_LOCK" -eq 1 ] || [ "$was_immutable" -eq 1 ]; then
    if is_immutable "$CONF"; then
      ok "immutable bit already set"
    else
      [ "$DO_LOCK" -eq 0 ] && say "re-applying immutable bit (use chattr -i manually to fully unlock)"
      do_or_say chattr +i "$CONF" || warn "could not lock $CONF (chattr +i): the filesystem may not support it"
    fi
    CONF_LOCKED_BY_US=0
  fi

  # resolved moves down DNS= after one timed-out query and never moves back up:
  # without this, a resume or a Wi-Fi roam leaves it on the last-resort server.
  bold "return to the first server ($PRIMARY_UNIT.timer)"
  UNITS_CHANGED=0
  put_owned primary_helper_text "$PRIMARY_HELPER" 0755 || true
  put_owned primary_service_text "$PRIMARY_SERVICE" 0644 && UNITS_CHANGED=1
  put_owned primary_timer_text "$PRIMARY_TIMER" 0644 && UNITS_CHANGED=1
  if [ "$UNITS_CHANGED" -eq 1 ]; then
    do_or_say systemctl daemon-reload || warn "systemctl daemon-reload failed"
  fi
  if [ "$UNITS_CHANGED" -eq 0 ] && systemctl is-enabled --quiet "$PRIMARY_UNIT.timer" 2>/dev/null \
     && systemctl is-active --quiet "$PRIMARY_UNIT.timer" 2>/dev/null; then
    ok "$PRIMARY_UNIT.timer enabled and running"
  else
    do_or_say systemctl enable --now "$PRIMARY_UNIT.timer" || warn "could not enable $PRIMARY_UNIT.timer"
  fi
fi

# 3. links already up ----------------------------------------------------------
# A connection that is up keeps the DNS its network handed it, and NetworkManager
# pushes that to resolved again whenever resolved restarts: the profile change
# alone is not enough. Reapply makes the running connection take ignore-auto-dns.
if [ "$SKIP_NM" -eq 0 ] && command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager 2>/dev/null; then
  while IFS=: read -r dev type state; do
    case "$type" in wifi|ethernet) ;; *) continue ;; esac
    case "$state" in connected*) ;; *) continue ;; esac
    [ -n "$(nmcli -g IP4.DNS,IP6.DNS device show "$dev" 2>/dev/null | tr -d '[:space:]')" ] || continue
    say "$dev still uses the DNS its network handed it — reapplying its connection"
    if ! do_or_say nmcli device reapply "$dev"; then
      warn "nmcli could not reapply $dev — dropping its servers from resolved instead (they return at its next reconnect)"
      do_or_say resolvectl dns "$dev" "" || warn "resolvectl could not clear $dev"
      do_or_say resolvectl domain "$dev" "" || true
    fi
  done < <(nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null)
  [ "$DRY_RUN" -eq 1 ] || sleep 2   # let NetworkManager hand resolved the new link state
fi

if [ "$DRY_RUN" -eq 1 ]; then
  bold "done (dry run — nothing changed)"
  exit 0
fi
echo
bold "verify"
run_check
exit $?
