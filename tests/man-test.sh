#!/usr/bin/env bash
#
# Panoptes — the all-seeing network watch
# https://github.com/doug445/Panoptes
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Checks the man pages: one for every tool in bin/, clean in groff, readable by
# whatis, with every long option the tool accepts, and installed by install.sh.
# Installs only into a temporary directory. Needs groff and man-db.
#
# Usage: bash tests/man-test.sh

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

fail=0
bad() { echo "FAIL: $*"; fail=1; }

for c in groff lexgrog; do
    command -v "$c" >/dev/null 2>&1 || { echo "needs $c (groff and man-db)" >&2; exit 1; }
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# ── One page per tool, and no page without a tool ────────────────────────
for t in bin/*; do
    t="${t##*/}"; [ "$t" = __pycache__ ] && continue
    n=0; for p in man/"$t".[0-9]; do [ -f "$p" ] && n=$((n + 1)); done
    [ "$n" -eq 1 ] || bad "bin/$t has $n man pages, expected 1"
done
for p in man/*; do
    t="${p##*/}"; t="${t%.[0-9]}"
    [ -f "bin/$t" ] || bad "$p describes no tool in bin/"
done

# ── The page itself ──────────────────────────────────────────────────────
for p in man/*; do
    name="${p##*/}"; sec="${name##*.}"; t="${name%.[0-9]}"
    out="$(groff -man -ww -Tutf8 -z "$p" 2>&1)" || bad "$p: groff failed"
    [ -z "$out" ] || bad "$p: $out"
    lexgrog "$p" 2>/dev/null | grep -qF "\"$t - " || bad "$p: whatis cannot read the NAME line"
    th="$(sed -n 's/\\-/-/g; s/^\.TH \([^ ]*\) \([^ ]*\) .*/\1 \2/p' "$p")"
    [ "$th" = "${t^^} $sec" ] || bad "$p: .TH says '$th'"

    # References to other pages of ours carry the right section.
    text="$(sed 's/\\f[BIR]//g; s/\\-/-/g' "$p")"
    while IFS= read -r ref; do
        r="${ref%(*}"; s="${ref##*(}"; s="${s%)}"
        [ -f "bin/$r" ] || continue
        [ -f "man/$r.$s" ] || bad "$p refers to $ref, which does not exist"
    done < <(grep -oE '[a-z][a-z0-9.-]*\([0-9]\)' <<<"$text" | sort -u)

    # Long options the tool parses: case labels in bash; argparse arguments and
    # `'--x' in argv` tests in Python. Comment lines do not count.
    code="$(grep -vE '^[[:space:]]*#' "bin/$t")"
    if head -1 "bin/$t" | grep -q python; then
        opts="$(grep -E "add_argument\(|[\"'] (not )?in (sys\.)?argv" <<<"$code" \
                | grep -oE "[\"']--[a-z][a-z-]+[\"']" | tr -d "\"'")"
    else
        opts="$(grep -oE '(^[[:space:]]*| in |;; )-[-a-zA-Z]+(\|[^ )]*)*\)' <<<"$code" \
                | grep -oE -- '--[a-z][a-z-]+')"
    fi
    # shellcheck disable=SC2086  # one line per tool
    [ -n "${SHOW_OPTIONS:-}" ] && echo "$t:" $opts
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        grep -qE -- "(^|[^a-z-])$o([^a-z-]|\$)" <<<"$text" || bad "$p does not mention $o"
    done < <(sort -u <<<"$opts")
done

# ── install.sh puts them in place ────────────────────────────────────────
mkdir "$tmp/home"
if ! env -u SUDO_USER HOME="$tmp/home" ./install.sh --user --no-deps --no-nm-restart >"$tmp/log" 2>&1; then
    cat "$tmp/log"; bad "install.sh --user failed"
fi
for t in "$tmp"/home/.local/bin/*; do
    t="${t##*/}"
    for p in man/"$t".[0-9]; do
        cmp -s "$p" "$tmp/home/.local/share/man/man${p##*.}/${p##*/}" || bad "install.sh --user did not install $p"
    done
done
plan="$(env -u SUDO_USER HOME="$tmp/home" ./install.sh --dry-run --no-deps 2>&1)"
for p in man/*; do
    grep -qF "would install ${p##*/} -> " <<<"$plan" || bad "a full install leaves out $p"
done

[ "$fail" -eq 0 ] && echo "man pages: all checks passed"
exit "$fail"
