#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# tests/proton-key-test.sh — proton-setup.sh's run-time check of an unpinned
# Fedora release's signing key (verify_release_key), offline.
#
# It makes its own keys — a good one with the release's uid, a weak one, an
# expired one, one naming another release, a two-key file — builds and signs a
# tiny release package with rpmbuild and rpmsign, and serves them through a
# fake curl. Needs gpg, rpmbuild, rpmsign and rpmkeys; skips (exit 0) without
# them unless PROTON_KEY_TEST_REQUIRE=1. No root, no network.
#
#   bash tests/proton-key-test.sh

HERE=$(cd "$(dirname "$0")" && pwd)
PS="$HERE/../bin/proton-setup.sh"
# PROTON_KEY_TEST_REQUIRE=1 (CI) turns a missing tool into a failure instead of a skip.
for c in gpg rpmbuild rpmsign rpmkeys; do
    command -v "$c" >/dev/null 2>&1 && continue
    [ "${PROTON_KEY_TEST_REQUIRE:-0}" = 1 ] && { echo "proton-key-test: $c not installed" >&2; exit 1; }
    echo "proton-key-test: skipped ($c not installed)"; exit 0
done
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok    %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$*"; }
UID45='Proton Technologies AG (Fedora 45) <opensource@proton.me>'

genkey() {  # genkey NAME UID ALGO EXPIRY [faked-time]
    local g="$T/g-$1"; mkdir -m 700 "$g"
    GNUPGHOME="$g" gpg --batch -q ${5:+--faked-system-time "$5"} --pinentry-mode loopback --passphrase '' \
        --quick-gen-key "$2" "$3" sign "$4" 2>/dev/null || { echo "gpg could not make key $1" >&2; exit 1; }
    GNUPGHOME="$g" gpg --batch -q --armor --export > "$T/$1.asc"
}
genkey good  "$UID45" rsa3072 never
genkey other 'Proton Technologies AG (Fedora 44) <opensource@proton.me>' rsa3072 never
genkey weak  "$UID45" rsa2048 never
genkey stale "$UID45" rsa3072 1d 20250101T000000
genkey spare 'Proton Technologies AG <opensource@proton.me>' rsa3072 never
cat "$T/good.asc" "$T/spare.asc" > "$T/two.asc"
head -c 3000 /dev/urandom > "$T/garbage.asc"

# A release package signed by the good key, and the same package signed by the company-uid one.
mkdir -p "$T/rpm/SPECS"
cat > "$T/rpm/SPECS/r.spec" <<'EOF'
Name: protonvpn-stable-release
Version: 1.0.5
Release: 1
Summary: test fixture
License: MIT
BuildArch: noarch
%description
test fixture
%files
EOF
rpmbuild -bb --quiet --define "_topdir $T/rpm" "$T/rpm/SPECS/r.spec" >/dev/null 2>&1 || { echo "rpmbuild failed" >&2; exit 1; }
RPM=$(find "$T/rpm/RPMS" -name '*.rpm' | head -1)
signed() {  # signed KEYNAME -> path of a copy signed with that key
    local out="$T/signed-$1.rpm"; cp "$RPM" "$out"
    rpmsign --addsign --define "_gpg_path $T/g-$1" --define "_gpg_name opensource@proton.me" "$out" >/dev/null 2>&1 \
        || { echo "rpmsign with $1 failed" >&2; exit 1; }
    printf '%s' "$out"
}
GOODPKG=$(signed good); SPAREPKG=$(signed spare)

# The function under test, lifted from proton-setup.sh with its one helper.
H="$T/harness.sh"
{
    cat <<'EOF'
G=""; N=""; Y=""; VER_ID=45
die() { printf "REFUSED: %s\n" "$*" >&2; exit 1; }
client_untouched() { :; }
rpm_key_imported() { [ "${IMPORTED:-}" = "$1" ]; }
EOF
    sed -n '/^key_created_of() {/,/^}/p' "$PS"
    sed -n '/^verify_release_key() {/,/^}/p' "$PS"
    cat <<'EOF'
CURL=fakecurl
fakecurl() {
    local out="" url src
    while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift 2 ;; *) url=$1; shift ;; esac; done
    case "$url" in
        */public_key.asc) src=$KEYFILE ;;
        */protonvpn-stable-release/) printf '<a href="protonvpn-stable-release-1.0.5-1.noarch.rpm">x</a>\n'; return 0 ;;
        */protonvpn-stable-release/*.rpm) src=$PKGFILE ;;
    esac
    [ -f "$src" ] || return 22
    if [ -n "$out" ]; then cp "$src" "$out"; else cat "$src"; fi
}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fpr=$(verify_release_key https://repo.protonvpn.com/fedora-45-stable) && echo "ACCEPTED $fpr"
EOF
} > "$H"
grep -q '^verify_release_key() {' "$H" || { echo "verify_release_key not found in $PS" >&2; exit 1; }

case_() {  # case_ DESCRIPTION KEYFILE PKGFILE EXPECT(ACCEPTED|text of the refusal) [IMPORTED]
    local out
    out=$(KEYFILE=$2 PKGFILE=$3 IMPORTED=${5:-} bash "$H" 2>&1)
    if printf '%s\n' "$out" | grep -qF -- "$4"; then ok "$1"; else bad "$1 — expected '$4', got: $out"; fi
}
GOODFPR=$(gpg --batch --show-keys --with-colons "$T/good.asc" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
case_ "the release key, signing its release package"      "$T/good.asc"    "$GOODPKG"  "ACCEPTED $GOODFPR"
case_ "a key naming another release"                       "$T/other.asc"   "$GOODPKG"  "neither Proton's company uid nor Fedora 45's"
case_ "a key that does not sign the release package"       "$T/spare.asc"   "$GOODPKG"  "is not signed by the key published beside it"
case_ "the right key, but the package signed by another"  "$T/good.asc"    "$SPAREPKG" "is not signed by the key published beside it"
case_ "RSA below 3072 bits"                                "$T/weak.asc"    "$GOODPKG"  "below 3072 bits"
case_ "an expired key"                                     "$T/stale.asc"   "$GOODPKG"  "expired, revoked or invalid"
case_ "two keys in one file"                               "$T/two.asc"     "$GOODPKG"  "does not hold exactly one valid key"
case_ "not a key at all"                                   "$T/garbage.asc" "$GOODPKG"  "is not a valid OpenPGP key"
case_ "the key does not fetch"                             "$T/missing.asc" "$GOODPKG"  "did not fetch"
case_ "the release package does not fetch"                 "$T/good.asc"    "$T/none.rpm" "could not fetch"
case_ "a key the rpm database already holds"               "$T/good.asc"    "$T/none.rpm" "already in this machine's rpm database" "$GOODFPR"

echo
echo "proton-key-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
