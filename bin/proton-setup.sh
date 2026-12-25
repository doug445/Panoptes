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
# proton-setup.sh — install the official Proton VPN Linux client from Proton's
# own repository: the desktop app, the official CLI (`protonvpn`) and the
# AppIndicator pieces the app's tray icon needs.
#
# No distribution packages Proton VPN. Proton runs an APT and an RPM
# repository and publishes the app on Flathub. This tool adds the repository
# with Proton's signing key verified — pinned by fingerprint for APT and for
# Fedora 41-44, verified at run time for any later Fedora release (see
# verify_release_key) — on APT it also verifies the signed InRelease, the
# Packages index and the release package hash before anything is installed —
# then installs the packages.
#
# Idempotent: every step checks the current state first and changes nothing
# that is already right. A second run reports "unchanged" for each step and
# exits 0 having touched nothing.
#
# Signing in is the one thing it cannot do for you. Afterwards, either open
# the app and sign in, or run `protonvpn signin <username>`; both share one
# session. proton-fallback and warp-tray then drive the tunnel.
#
# Usage:
#   sudo ./proton-setup.sh              repository + app + CLI + tray dependencies
#        ./proton-setup.sh --check      report what is present, change nothing (exit 1 if short)
#        ./proton-setup.sh --dry-run    print every step, change nothing
#   sudo ./proton-setup.sh --yes        do not ask before running the package manager
#   sudo ./proton-setup.sh --no-tray    skip the AppIndicator packages
#   sudo ./proton-setup.sh --no-cli     skip the official CLI
#   sudo ./proton-setup.sh --flatpak    install the Flathub build (com.protonvpn.www) instead
#   sudo ./proton-setup.sh --trust-new-key  accepted for old scripts; does nothing now
#                                      unattended, once its uid checks out
#   sudo ./proton-setup.sh --uninstall  remove the client, the CLI and the repository
#
# Supported: Debian/Ubuntu family (Mint, Pop!_OS, LMDE included) and Fedora
# natively; the Arch family from Arch's own extra repository with pacman
# (proton-vpn-gtk-app and proton-vpn-cli);
# anything with Flatpak through Flathub (no CLI in that build).

set -uo pipefail
LC_ALL=C

usage() { sed -n '/^# proton-setup\.sh —/,/^[^#]/p' "$0" | sed -e '/^[^#]/d' -e 's/^# \?//'; }

# ------------------------------------------------------------------ constants
# Proton's package-signing keys, pinned. Both were read from
# repo.protonvpn.com on 2026-10-27 and the APT one verified the live InRelease.
DEB_KEY_URL=https://repo.protonvpn.com/debian/public_key.asc
DEB_KEY_FPR=84B0D3492C76C9C6F5873C18EDA3E22630349F1C
DEB_REPO=https://repo.protonvpn.com/debian
DEB_KEYRING=/usr/share/keyrings/protonvpn-stable-archive-keyring.gpg   # what protonvpn-stable-release ships
DEB_SOURCES=/etc/apt/sources.list.d/protonvpn-stable.sources
# Proton signs EACH Fedora release's repository with its own key. These four
# were read from repo.protonvpn.com and verified over a valid TLS chain on
# 2026-10-27, and stay pinned. A later release needs no new entry here:
# verify_release_key checks its key at run time, so a new Fedora works the
# day Proton publishes it.
rpm_key_fpr_for() {
    case "$1" in
        41) echo F20018AD1914638BC3B485F7413E4BA367FCBBBB ;;
        42) echo 55AA81128CFFFF46DF140838BC187A13AD10060B ;;
        43) echo 7BB2808996C47DC9EECDA475F7EB64B08C03490D ;;
        44) echo 6929133BDE1CE1CFA9EDB286D84176F6844830D4 ;;
        *)  echo "" ;;
    esac
}
RPM_KEY_FPR=""
RPM_REPO_FILE=/etc/yum.repos.d/protonvpn-stable.repo
FLATPAK_ID=com.protonvpn.www

# Package names per family. The metapackage pulls the app, the daemon and the
# NetworkManager plug-ins; the CLI is separate; the tray bits are what Proton's
# own instructions tell you to add for the indicator icon.
DEB_APP="proton-vpn-gnome-desktop"
DEB_CLI="proton-vpn-cli"
DEB_TRAY="libayatana-appindicator3-1 gir1.2-ayatanaappindicator3-0.1"
RPM_APP="proton-vpn-gnome-desktop"
RPM_CLI="proton-vpn-cli"
RPM_TRAY="libappindicator-gtk3"
ARCH_APP="proton-vpn-gtk-app"
ARCH_CLI="proton-vpn-cli"
ARCH_TRAY="libappindicator-gtk3"

# ------------------------------------------------------------------ arguments
MODE=full; DRY=0; ASSUME_YES=0; TRAY=1; CLI=1; FLATPAK=0
for a in "$@"; do
    case "$a" in
        --check)     MODE=check ;;
        --uninstall) MODE=uninstall ;;
        --dry-run)   DRY=1 ;;
        -y|--yes)    ASSUME_YES=1 ;;
        --no-tray)   TRAY=0 ;;
        --no-cli)    CLI=0 ;;
        --flatpak)   FLATPAK=1 ;;
        --trust-new-key) ;;   # keys are verified at run time now; kept so old invocations still work
        -h|--help)   usage; exit 0 ;;
        *) echo "proton-setup.sh: unknown option: $a" >&2; exit 2 ;;
    esac
done

if [ -t 1 ]; then B=$'\e[1m'; R=$'\e[0;31m'; G=$'\e[0;32m'; Y=$'\e[0;33m'; D=$'\e[0;90m'; N=$'\e[0m'
else B=; R=; G=; Y=; D=; N=; fi
say()  { printf '%s%s%s\n' "$B" "$*" "$N"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
same() { printf '  %s=%s %s %s(unchanged)%s\n' "$D" "$N" "$*" "$D" "$N"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '  %s✗ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO=sudo
CHANGED=0
# Many steps below run with their output thrown away. In a dry run the "would:"
# lines go to a copy of stdout, so that they show up all the same.
[ "$DRY" -eq 1 ] && exec 3>&1
run() {  # honour --dry-run for anything that changes the system
    if [ "$DRY" -eq 1 ]; then printf '  %swould:%s %s\n' "$Y" "$N" "$*" >&3; return 0; fi
    CHANGED=1
    "$@"
}
CURL="curl -fsSL --proto =https --tlsv1.2 --max-time 60"

TMP=""
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; }
trap cleanup EXIT

# ------------------------------------------------------------------ detection
FAMILY=unknown; PRETTY=unknown; DISTRO_ID=unknown; VER_ID=""
if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    PRETTY="${PRETTY_NAME:-${NAME:-unknown}}"
    DISTRO_ID="${ID:-unknown}"
    VER_ID="${VERSION_ID:-}"
    for c in "${ID:-}" ${ID_LIKE:-}; do
        case "$c" in
            fedora|rhel|centos|rocky|almalinux) FAMILY=fedora; break ;;
            debian|ubuntu|linuxmint|pop|raspbian) FAMILY=debian; break ;;
            arch|archlinux|manjaro|endeavouros) FAMILY=arch; break ;;
            opensuse*|suse|sles) FAMILY=suse; break ;;
            alpine) FAMILY=alpine; break ;;
        esac
    done
fi
# Proton publishes fedora-NN repositories only; RHEL-likes get Flatpak.
case "$FAMILY:$DISTRO_ID" in
    fedora:fedora) ;;
    fedora:*) [ "$FLATPAK" -eq 1 ] || { FLATPAK=1; FLATPAK_REASON="Proton has no RPM repository for $DISTRO_ID"; } ;;
    suse:*|alpine:*|unknown:*) [ "$FLATPAK" -eq 1 ] || { FLATPAK=1; FLATPAK_REASON="Proton packages nothing for $FAMILY"; } ;;
esac
[ "$FAMILY" = fedora ] && RPM_KEY_FPR=$(rpm_key_fpr_for "$VER_ID")
FLATPAK_REASON="${FLATPAK_REASON:-}"

# ------------------------------------------------------------------ probes
deb_installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'; }
rpm_installed() { rpm -q "$1" >/dev/null 2>&1; }
arch_installed() { pacman -Q "$1" >/dev/null 2>&1; }
flatpak_installed() { command -v flatpak >/dev/null 2>&1 && flatpak info "$FLATPAK_ID" >/dev/null 2>&1; }
app_installed() { command -v protonvpn-app >/dev/null 2>&1 || flatpak_installed; }
# For messages that stop before the package manager runs: say an existing install is unaffected.
client_untouched() { if app_installed || command -v protonvpn >/dev/null 2>&1; then printf '; the Proton VPN client already installed is untouched'; fi; }
cli_installed() { command -v protonvpn >/dev/null 2>&1 && protonvpn --help 2>/dev/null | grep -q 'Proton VPN command-line'; }
pkg_installed() {  # pkg_installed NAME — per family
    case "$FAMILY" in
        debian) deb_installed "$1" ;; fedora) rpm_installed "$1" ;; arch) arch_installed "$1" ;; *) return 1 ;;
    esac
}
missing_of() {  # missing_of "pkg pkg ..." -> the ones not installed
    local p out=""
    for p in $1; do pkg_installed "$p" || out="$out $p"; done
    printf '%s' "${out# }"
}
key_fpr_of() {  # key_fpr_of FILE (armored or binary keyring) -> primary fingerprint
    gpg --batch --show-keys --with-colons "$1" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}'
}
key_uid_of() {  # key_uid_of FILE -> primary user id
    gpg --batch --show-keys --with-colons "$1" 2>/dev/null | awk -F: '/^uid/{print $10; exit}'
}
key_created_of() {  # key_created_of FILE -> YYYY-MM-DD the primary key was made
    local t
    t=$(gpg --batch --show-keys --with-colons "$1" 2>/dev/null | awk -F: '/^pub/{print $6; exit}')
    [ -n "$t" ] && date -u -d "@$t" +%Y-%m-%d 2>/dev/null || printf '%s' "${t:-unknown}"
}
# rpm >= 4.20 names the gpg-pubkey package after the key's FULL lowercase
# fingerprint (gpg-pubkey-6929133b...844830d4-69b2b795); older rpm used only
# the 8-hex short id. Match either, or the import looks like it never happened.
# Matched without a pipe on purpose: `rpm -qa | grep -q` exits 141 under
# `set -o pipefail`, because grep -q closes the pipe on the first match and
# rpm dies of SIGPIPE. That read as "key not imported" on every box that had
# one.
imported_release_key() {  # the fingerprint of an imported Proton key naming this Fedora release, if any
    rpm -q gpg-pubkey --qf '%{VERSION} %{SUMMARY}\n' 2>/dev/null \
        | awk -v r="(Fedora ${VER_ID})" 'index($0, "Proton Technologies AG " r) {print toupper($1); exit}'
}
rpm_key_imported() {  # rpm_key_imported FINGERPRINT
    local f short have
    f=$(printf '%s' "$1" | tr 'A-F' 'a-f')
    short=$(printf '%s' "$f" | tail -c 8)
    have=$(rpm -qa 'gpg-pubkey*' --qf '%{VERSION}\n' 2>/dev/null)
    case "
$have
" in
        *"
$f
"*|*"
$short
"*) return 0 ;;
    esac
    return 1
}
# No pinned fingerprint for this Fedora release. Proton mints a key per release
# and publishes it only in that release's repository: the keys carry no
# cross-signature, and Proton's WKD and key server hold only the mailbox's keys
# (checked 2026-11-29). That is the trust Proton's own .repo file extends with
# gpgkey=; this is stricter than dnf's import of it:
#   - fetched over HTTPS with a verified chain to repo.protonvpn.com;
#   - exactly one primary key, a valid self-signature, not expired or revoked,
#     RSA of at least 3072 bits or EdDSA;
#   - a uid naming THIS release, or Proton's company uid;
#   - proof of use: it verifies the release's own protonvpn-stable-release
#     package, checked in a scratch rpm database.
# A key this machine's rpm database already holds is accepted on the uid
# check alone. Nothing is asked: a key that fails a check is refused.
# Messages go to stderr; stdout is the fingerprint.
verify_release_key() {   # verify_release_key BASEURL -> fingerprint
    local base=$1 gh db pub fpr uid algo len name
    gh="$TMP/gnupg-verify"; db="$TMP/rpmdb-verify"
    { mkdir -p "$gh" && chmod 700 "$gh" && mkdir -p "$db"; } || die "cannot create a scratch keyring under $TMP"
    $CURL -o "$TMP/newkey.asc" "$base/public_key.asc" \
        || die "no pinned key for Fedora $VER_ID, and $base/public_key.asc did not fetch$(client_untouched)"
    # gpg drops a key whose self-signatures do not verify, so a bad key imports as
    # nothing. Judge by what was imported: gpg's exit status for unusable input
    # differs between releases (Ubuntu's 2.4 exits 0 on garbage).
    local n
    GNUPGHOME="$gh" gpg --batch --quiet --import "$TMP/newkey.asc" >/dev/null 2>&1
    n=$(GNUPGHOME="$gh" gpg --batch --with-colons --list-keys 2>/dev/null | grep -c '^pub:')
    [ "$n" -ge 1 ] || die "$base/public_key.asc is not a valid OpenPGP key — refusing$(client_untouched)"
    [ "$n" -eq 1 ] || die "$base/public_key.asc holds $n keys, expected one — refusing$(client_untouched)"
    pub=$(GNUPGHOME="$gh" gpg --batch --with-colons --list-keys 2>/dev/null | grep -m1 '^pub:')
    case "$(printf '%s' "$pub" | cut -d: -f2)" in
        e|r|i|d) die "the Fedora $VER_ID key is expired, revoked or invalid — refusing$(client_untouched)" ;;
    esac
    algo=$(printf '%s' "$pub" | cut -d: -f4); len=$(printf '%s' "$pub" | cut -d: -f3)
    case "$algo" in
        1) [ "${len:-0}" -ge 3072 ] || die "the Fedora $VER_ID key is RSA-$len, below 3072 bits — refusing$(client_untouched)" ;;
        22) ;;
        *) die "the Fedora $VER_ID key uses public-key algorithm $algo, not RSA or EdDSA — refusing$(client_untouched)" ;;
    esac
    fpr=$(GNUPGHOME="$gh" gpg --batch --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
    uid=$(GNUPGHOME="$gh" gpg --batch --with-colons --list-keys 2>/dev/null | awk -F: '$1=="uid" && $2!="r"{print $10; exit}')
    # Proton is not consistent here: the Fedora 44 and 45 keys name their release
    # in the uid, while 41-43 and the Debian key use the plain company uid. Accept
    # either, but refuse a uid that names some OTHER release -- that means the
    # release directory is serving the wrong key.
    case "$uid" in
        "Proton Technologies AG (Fedora ${VER_ID}) <opensource@proton.me>") ;;
        "Proton Technologies AG <opensource@proton.me>") ;;
        *) die "key at $base/public_key.asc carries uid '$uid', which is neither Proton's company uid nor Fedora ${VER_ID}'s — refusing$(client_untouched)" ;;
    esac
    if rpm_key_imported "$fpr"; then
        printf '  %s✓%s Fedora %s signing key %s — already in this machine'"'"'s rpm database\n' "$G" "$N" "$VER_ID" "$fpr" >&2
        printf '%s' "$fpr"; return 0
    fi
    name=$($CURL "$base/protonvpn-stable-release/" 2>/dev/null | grep -oE 'protonvpn-stable-release-[0-9.]+-[0-9]+\.noarch\.rpm' | sort -uV | tail -1)
    [ -n "$name" ] || die "no release package listed at $base/protonvpn-stable-release/ — cannot prove the key signs Fedora $VER_ID's repository$(client_untouched)"
    $CURL -o "$TMP/proof-$name" "$base/protonvpn-stable-release/$name" || die "could not fetch $name$(client_untouched)"
    rpmkeys --dbpath "$db" --define "_keyringpath $db/pubkeys/" --import "$TMP/newkey.asc" >/dev/null 2>&1 \
        || die "rpm could not read the Fedora $VER_ID key — refusing$(client_untouched)"
    rpmkeys --dbpath "$db" --define "_keyringpath $db/pubkeys/" -K "$TMP/proof-$name" 2>/dev/null | grep -q 'signatures OK' \
        || die "$name is not signed by the key published beside it — refusing$(client_untouched)"
    {
        printf '  %s✓%s Fedora %s signing key verified at run time (no pin needed)\n' "$G" "$N" "$VER_ID"
        printf '      uid         %s\n' "$uid"
        printf '      fingerprint %s\n' "$fpr"
        printf '      created     %s\n' "$(key_created_of "$TMP/newkey.asc")"
        printf '      signs       %s\n' "$name"
    } >&2
    printf '%s' "$fpr"
}
cli_version() {
    case "$FAMILY" in
        debian) dpkg-query -W -f='${Version}' proton-vpn-cli 2>/dev/null ;;
        fedora) rpm -q --qf '%{VERSION}' proton-vpn-cli 2>/dev/null ;;
        arch)   pacman -Q "$ARCH_CLI" 2>/dev/null | awk '{print $2}' ;;
        *)      echo installed ;;
    esac
}
app_version() {
    case "$FAMILY" in
        debian) dpkg-query -W -f='${Version}' proton-vpn-gtk-app 2>/dev/null ;;
        # rpm says "package ... is not installed" on stdout
        fedora) rpm -q proton-vpn-gtk-app >/dev/null 2>&1 && rpm -q --qf '%{VERSION}' proton-vpn-gtk-app ;;
        arch)   pacman -Q "$ARCH_APP" 2>/dev/null | awk '{print $2}' ;;
    esac
    flatpak_installed && flatpak info "$FLATPAK_ID" 2>/dev/null | awk -F': *' '/^ *Version/{print "flatpak " $2; exit}'
}

confirm_pm() {  # ask once before the package manager runs
    [ "$ASSUME_YES" -eq 1 ] || [ "$DRY" -eq 1 ] && return 0
    [ "${CONFIRMED:-0}" -eq 1 ] && return 0
    printf 'Run the package manager now? [y/N] '
    local r; read -r r </dev/tty || r=n
    case "$r" in [yY]*) CONFIRMED=1; return 0 ;; *) echo "Nothing installed."; exit 1 ;; esac
}

# ------------------------------------------------------------------ report
report() {
    say "Proton VPN"
    printf '  %-12s %s\n' "system" "$PRETTY ${D}(family=$FAMILY$([ "$FLATPAK" -eq 1 ] && echo ', flatpak path'))${N}"
    local short=0
    case "$FAMILY" in
        debian)
            if [ -f "$DEB_SOURCES" ] && [ -f "$DEB_KEYRING" ]; then
                if [ "$(key_fpr_of "$DEB_KEYRING")" = "$DEB_KEY_FPR" ]; then ok "repository  $DEB_SOURCES (key fingerprint matches)"
                else warn "repository  $DEB_SOURCES — keyring fingerprint does NOT match the pinned key"; fi
            else warn "repository  not configured"; fi ;;
        fedora)
            if [ -f "$RPM_REPO_FILE" ]; then ok "repository  $RPM_REPO_FILE"; else warn "repository  not configured"; fi
            if [ -z "$RPM_KEY_FPR" ]; then
                local rk; rk=$(imported_release_key)
                if [ -n "$rk" ]; then ok "signing key imported (Fedora $VER_ID, $rk; verified at run time, not pinned)"
                else warn "signing key not imported — a run verifies Fedora $VER_ID's key and imports it"; fi
            elif rpm_key_imported "$RPM_KEY_FPR"; then ok "signing key imported"
            else warn "signing key not imported"; fi ;;
    esac
    if app_installed; then ok "app         $(app_version)"; else warn "app         not installed"; short=1; fi
    if [ "$CLI" -eq 1 ]; then
        if cli_installed; then ok "cli         $(cli_version)"
        elif [ "$FLATPAK" -eq 1 ]; then printf '  %-12s %s\n' "cli" "${D}none in the Flathub build${N}"
        else warn "cli         not installed"; short=1; fi
    fi
    if [ "$TRAY" -eq 1 ] && [ "$FLATPAK" -eq 0 ]; then
        local tray=""
        case "$FAMILY" in debian) tray=$DEB_TRAY ;; fedora) tray=$RPM_TRAY ;; arch) tray=$ARCH_TRAY ;; esac
        local m; m=$(missing_of "$tray")
        if [ -z "$m" ]; then ok "tray deps   present"; else warn "tray deps   missing: $m"; short=1; fi
    fi
    local units; units=$(systemctl list-unit-files 'proton*' --no-legend 2>/dev/null | awk '{print $1"="$2}' | tr '\n' ' ')
    [ -n "$units" ] && printf '  %-12s %s\n' "units" "$units"
    local active; active=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active 2>/dev/null | grep -i proton | tr '\n' ' ')
    printf '  %-12s %s\n' "tunnel" "${active:-not connected}"
    if app_installed; then
        echo
        echo "  Sign in once, in the app or with:  protonvpn signin <username>"
        echo "  Then:  proton-fallback on   (parks WARP, connects Proton VPN)"
    fi
    return $short
}

# ------------------------------------------------------------------ uninstall
do_uninstall() {
    report; echo
    say "This will remove the Proton VPN client, the CLI and Proton's repository."
    if [ "$ASSUME_YES" -eq 0 ] && [ "$DRY" -eq 0 ]; then
        printf 'Continue? [y/N] '; local r; read -r r </dev/tty || r=n
        case "$r" in [yY]*) ;; *) echo "Nothing removed."; exit 1 ;; esac
    fi
    if flatpak_installed; then run $SUDO flatpak uninstall -y "$FLATPAK_ID"; fi
    case "$FAMILY" in
        debian)
            # shellcheck disable=SC2046
            run $SUDO apt-get purge -y proton-vpn-gnome-desktop proton-vpn-gtk-app proton-vpn-cli proton-vpn-daemon \
                $(dpkg-query -W -f='${Package} ' 'python3-proton-*' 2>/dev/null) protonvpn-stable-release
            run $SUDO apt-get autoremove -y
            run $SUDO rm -f "$DEB_SOURCES" "$DEB_KEYRING" /etc/apt/sources.list.d/protonvpn-stable.list ;;
        fedora)
            local dnf=dnf; command -v dnf5 >/dev/null 2>&1 && dnf=dnf5
            run $SUDO "$dnf" remove -y 'proton-vpn-*' 'python3-proton-*' protonvpn-stable-release
            run $SUDO rm -f "$RPM_REPO_FILE" ;;
        arch)
            arch_installed "$ARCH_APP" && run $SUDO pacman -Rns --noconfirm "$ARCH_APP"
            arch_installed "$ARCH_CLI" && run $SUDO pacman -Rns --noconfirm "$ARCH_CLI" ;;
    esac
    [ "$CHANGED" -eq 1 ] && ok "removed" || echo "  nothing to remove"
    echo "  Your Proton account and any NetworkManager profiles you imported were left alone."
}

# ------------------------------------------------------------------ apt
# Bootstrap chain, all verified before dpkg sees anything:
#   pinned fingerprint -> public_key.asc -> signed InRelease -> SHA256 of
#   Packages -> SHA256 of protonvpn-stable-release_*.deb -> dpkg -i.
# After that Proton's own release package owns the sources file and keyring,
# so key rotations arrive the way Proton intends.
apt_bootstrap() {
    if deb_installed protonvpn-stable-release; then same "repository package protonvpn-stable-release"; return 0; fi
    say "Adding Proton's APT repository (signature-pinned bootstrap)"
    if [ "$DRY" -eq 1 ]; then
        printf '  %swould:%s fetch and verify %s against %s\n' "$Y" "$N" "$DEB_KEY_URL" "$DEB_KEY_FPR"
        printf '  %swould:%s verify InRelease, Packages and protonvpn-stable-release_*.deb, then dpkg -i it\n' "$Y" "$N"
        return 0
    fi
    command -v gpg >/dev/null 2>&1 || die "gpg is needed to verify Proton's key (apt-get install gnupg)"
    TMP=$(mktemp -d)
    $CURL -o "$TMP/key.asc" "$DEB_KEY_URL" || die "could not fetch $DEB_KEY_URL"
    local fpr; fpr=$(key_fpr_of "$TMP/key.asc")
    [ "$fpr" = "$DEB_KEY_FPR" ] || die "Proton's key fingerprint is $fpr, expected $DEB_KEY_FPR — refusing"
    ok "signing key matches the pinned fingerprint"
    gpg --batch --quiet --no-default-keyring --keyring "$TMP/k.gpg" --import "$TMP/key.asc" 2>/dev/null \
        || die "could not import the key into a scratch keyring"
    $CURL -o "$TMP/InRelease" "$DEB_REPO/dists/stable/InRelease" || die "could not fetch InRelease"
    gpg --batch --quiet --no-default-keyring --keyring "$TMP/k.gpg" --status-file "$TMP/status" \
        --output "$TMP/Release" --decrypt "$TMP/InRelease" >/dev/null 2>&1
    grep -q "^\[GNUPG:\] VALIDSIG $DEB_KEY_FPR" "$TMP/status" || die "InRelease is not signed by the pinned key — refusing"
    ok "InRelease signature verified"
    local want_sha
    want_sha=$(awk '/^SHA256:/{f=1; next} /^[A-Za-z]/{f=0} f && $3=="main/binary-all/Packages"{print $1; exit}' "$TMP/Release")
    [ -n "$want_sha" ] || die "InRelease lists no main/binary-all/Packages"
    $CURL -o "$TMP/Packages" "$DEB_REPO/dists/stable/main/binary-all/Packages" || die "could not fetch Packages"
    [ "$(sha256sum "$TMP/Packages" | cut -c1-64)" = "$want_sha" ] || die "Packages index hash mismatch — refusing"
    # Newest protonvpn-stable-release stanza: "version filename sha256".
    local line ver file sha
    line=$(awk '/^Package: protonvpn-stable-release$/{f=1; v=""; fn=""; s=""} f&&/^Version:/{v=$2} f&&/^Filename:/{fn=$2} f&&/^SHA256:/{s=$2} f&&/^$/{if(v!="")print v, fn, s; f=0} END{if(f&&v!="")print v, fn, s}' "$TMP/Packages" | sort -V | tail -1)
    read -r ver file sha <<<"$line"
    [ -n "$file" ] && [ -n "$sha" ] || die "no protonvpn-stable-release package in the index"
    $CURL -o "$TMP/release.deb" "$DEB_REPO/$file" || die "could not fetch $file"
    [ "$(sha256sum "$TMP/release.deb" | cut -c1-64)" = "$sha" ] || die "release package hash mismatch — refusing"
    ok "protonvpn-stable-release $ver verified"
    confirm_pm
    run $SUDO dpkg -i "$TMP/release.deb" >/dev/null || die "dpkg -i failed"
    ok "$DEB_SOURCES + $DEB_KEYRING installed by Proton's package"
    [ "$(key_fpr_of "$DEB_KEYRING")" = "$DEB_KEY_FPR" ] || die "the installed keyring does not carry the pinned key — remove $DEB_SOURCES and report this"
    NEED_REFRESH=1
}

apt_install() {
    local want="$DEB_APP" m
    [ "$CLI" -eq 1 ] && want="$want $DEB_CLI"
    [ "$TRAY" -eq 1 ] && want="$want $DEB_TRAY"
    command -v gnome-shell >/dev/null 2>&1 && [ "$TRAY" -eq 1 ] && want="$want gnome-shell-extension-appindicator"
    m=$(missing_of "$want")
    if [ -z "$m" ]; then same "packages: $want"; return 0; fi
    say "Installing: $m"
    confirm_pm
    if [ "${NEED_REFRESH:-0}" -eq 1 ] || [ "$DRY" -eq 1 ]; then run $SUDO apt-get update -qq || die "apt-get update failed"; fi
    # shellcheck disable=SC2086
    run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $m || die "package install failed"
    [ "$DRY" -eq 1 ] || ok "installed"
}

# ------------------------------------------------------------------ dnf
rpm_bootstrap() {
    local base="https://repo.protonvpn.com/fedora-${VER_ID}-stable"
    if [ -z "$RPM_KEY_FPR" ]; then
        if [ "$DRY" -eq 1 ]; then
            say "Importing Proton's RPM signing key"
            printf '  %swould:%s fetch %s/public_key.asc and verify it at run time: HTTPS, one valid key, a uid naming Fedora %s, and it signs the release package\n' \
                "$Y" "$N" "$base" "$VER_ID"
            return 0
        fi
        [ -n "$TMP" ] || TMP=$(mktemp -d)
        RPM_KEY_FPR=$(verify_release_key "$base") || exit 1
    fi
    local keyid; keyid=$(printf '%s' "$RPM_KEY_FPR" | tr 'A-F' 'a-f')
    if rpm_key_imported "$RPM_KEY_FPR"; then same "signing key gpg-pubkey-$keyid"
    else
        say "Importing Proton's RPM signing key"
        if [ "$DRY" -eq 1 ]; then printf '  %swould:%s fetch %s/public_key.asc, check %s, rpm --import\n' "$Y" "$N" "$base" "$RPM_KEY_FPR"
        else
            [ -n "$TMP" ] || TMP=$(mktemp -d)
            $CURL -o "$TMP/key.asc" "$base/public_key.asc" || die "could not fetch $base/public_key.asc"
            local fpr; fpr=$(key_fpr_of "$TMP/key.asc")
            [ "$fpr" = "$RPM_KEY_FPR" ] || die "Proton's key fingerprint is $fpr, expected $RPM_KEY_FPR — refusing"
            run $SUDO rpm --import "$TMP/key.asc" || die "rpm --import failed"
            ok "key imported"
        fi
    fi
    if rpm_installed protonvpn-stable-release; then same "repository package protonvpn-stable-release"; return 0; fi
    say "Adding Proton's RPM repository (Fedora $VER_ID)"
    if [ "$DRY" -eq 1 ]; then printf '  %swould:%s fetch the newest protonvpn-stable-release rpm from %s, rpm -K it, dnf install it\n' "$Y" "$N" "$base"; return 0; fi
    [ -n "$TMP" ] || TMP=$(mktemp -d)
    local name
    name=$($CURL "$base/protonvpn-stable-release/" 2>/dev/null | grep -oE 'protonvpn-stable-release-[0-9.]+-[0-9]+\.noarch\.rpm' | sort -uV | tail -1)
    [ -n "$name" ] || die "no release package listed at $base/protonvpn-stable-release/ — Proton may not ship Fedora $VER_ID yet (try --flatpak)"
    $CURL -o "$TMP/$name" "$base/protonvpn-stable-release/$name" || die "could not fetch $name"
    rpm -K "$TMP/$name" 2>/dev/null | grep -qiE 'signatures OK|pgp.*OK' || die "$name is not signed by the imported key — refusing"
    ok "$name signature verified"
    confirm_pm
    local dnf=dnf; command -v dnf5 >/dev/null 2>&1 && dnf=dnf5
    run $SUDO "$dnf" install -y "$TMP/$name" >/dev/null || die "could not install $name"
    ok "$RPM_REPO_FILE installed by Proton's package"
}

# rpm runs glibc's ldconfig file trigger after every %posttrans, so a
# %posttrans that starts a service can beat the linker cache: proton-vpn-daemon
# starts me.proton.vpn.split_tunneling, whose bcc import needs libclang-cpp
# from /usr/lib64/llvm21 — not yet in the cache when clang21-libs arrives in
# the same transaction. dnf then calls the whole transaction failed although
# every package is in. Check what landed rather than trust the exit status.
rpm_recover_scriptlet() {  # rpm_recover_scriptlet "pkg pkg ..."
    local unit=me.proton.vpn.split_tunneling.service
    [ -z "$(missing_of "$1")" ] || return 1
    warn "dnf reported a failed scriptlet, but every package is installed — finishing its job"
    $SUDO ldconfig || return 1
    systemctl cat "$unit" >/dev/null 2>&1 || return 0
    $SUDO systemctl reset-failed "$unit" 2>/dev/null
    $SUDO systemctl enable "$unit" >/dev/null 2>&1
    $SUDO systemctl restart "$unit" || return 1
    systemctl is-active --quiet "$unit" || return 1
    ok "$unit running"
}

rpm_install() {
    local want="$RPM_APP" m
    [ "$CLI" -eq 1 ] && want="$want $RPM_CLI"
    [ "$TRAY" -eq 1 ] && want="$want $RPM_TRAY"
    command -v gnome-shell >/dev/null 2>&1 && [ "$TRAY" -eq 1 ] && want="$want gnome-shell-extension-appindicator"
    m=$(missing_of "$want")
    if [ -z "$m" ]; then same "packages: $want"; return 0; fi
    say "Installing: $m"
    confirm_pm
    local dnf=dnf; command -v dnf5 >/dev/null 2>&1 && dnf=dnf5
    # shellcheck disable=SC2086
    run $SUDO "$dnf" install -y $m || rpm_recover_scriptlet "$m" || die "package install failed"
    [ "$DRY" -eq 1 ] || ok "installed"
}

# ------------------------------------------------------------------ arch
# Arch ships the client in its official extra repository, signed by the Arch
# keyring pacman already trusts, so there is no third-party repo or key to pin.
pacman_install() {
    local want m
    want="$ARCH_APP"; [ "$CLI" -eq 1 ] && want="$want $ARCH_CLI"
    [ "$TRAY" -eq 1 ] && want="$want $ARCH_TRAY"
    m=$(missing_of "$want")
    if [ -z "$m" ]; then same "packages: $want"; return 0; fi
    say "Installing: $m"
    confirm_pm
    # shellcheck disable=SC2086
    run $SUDO pacman -S --needed --noconfirm $m || die "pacman failed"
    [ "$DRY" -eq 1 ] || ok "installed"
}

# ------------------------------------------------------------------ flatpak
flatpak_install() {
    command -v flatpak >/dev/null 2>&1 || die "flatpak is not installed and Proton packages nothing native here${FLATPAK_REASON:+ ($FLATPAK_REASON)}"
    if flatpak_installed; then same "flatpak $FLATPAK_ID"; return 0; fi
    say "Installing $FLATPAK_ID from Flathub${FLATPAK_REASON:+ ($FLATPAK_REASON)}"
    confirm_pm
    run $SUDO flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || die "could not add Flathub"
    run $SUDO flatpak install -y flathub "$FLATPAK_ID" || die "flatpak install failed"
    [ "$DRY" -eq 1 ] || ok "installed"
    [ "$CLI" -eq 1 ] && warn "the Flathub build has no CLI; proton-fallback will drive the app window instead"
}

# ------------------------------------------------------------------ main
case "$MODE" in
    check)     report; exit $? ;;
    uninstall) do_uninstall; exit 0 ;;
esac

NEED_REFRESH=0
if [ "$FLATPAK" -eq 1 ]; then
    flatpak_install
else
    case "$FAMILY" in
        debian) apt_bootstrap; apt_install ;;
        fedora) rpm_bootstrap; rpm_install ;;
        arch)   pacman_install ;;
    esac
fi

echo
report || true
echo
if [ "$DRY" -eq 1 ]; then echo "(--dry-run: nothing was changed)"
elif [ "$CHANGED" -eq 0 ]; then printf '%sNothing changed — already in the desired state.%s\n' "$G" "$N"
else printf '%sDone.%s\n' "$G" "$N"; fi
